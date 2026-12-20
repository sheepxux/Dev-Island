import Foundation
import IslandCore

/// This policy schedules source-owned candidates; Core alone remembers which
/// turns were consumed. A timer never creates unread or completion evidence.
enum CodexCompletionReminderSchedule {
    static let allowedMinutes = TaskNotificationPreferences.codexCompletionReminderAllowedMinutes
    static let defaultMinutes = TaskNotificationPreferences.codexCompletionReminderDefaultMinutes
    static let retention: TimeInterval = 15 * 60

    static func normalizedMinutes(_ value: Int) -> Int {
        allowedMinutes.contains(value) ? value : defaultMinutes
    }

    static func deadline(_ candidate: CodexUnreadCompletionCandidate, minutes: Int) -> TimeInterval {
        candidate.firstEligibleUptime + Double(normalizedMinutes(minutes) * 60)
    }

    static func expires(_ candidate: CodexUnreadCompletionCandidate) -> TimeInterval {
        candidate.firstEligibleUptime + retention
    }
}

/// Each notification retains its original claims. An old daemon completion
/// can remove only this exact ID, never a newer turn's notification.
struct CodexCompletionReminderEmission: Equatable, Sendable {
    let notificationID: String
    let configuration: UUID
    let claims: [CodexCompletionEmissionClaim]
}

struct CodexCompletionReminderConfiguration: Equatable {
    let enabled: Bool
    let minutes: Int
}

@MainActor
struct CodexCompletionReminderDependencies {
    let now: () -> TimeInterval
    let currentConfiguration: () -> CodexCompletionReminderConfiguration?
    let synchronizeTracking: (Bool) -> Void
    let sleep: (TimeInterval) async throws -> Void
    let candidates: () -> [CodexUnreadCompletionCandidate]
    let isEligible: (CodexUnreadCompletionCandidate) -> Bool
    let retire: (CodexUnreadCompletionCandidate) -> Void
    let confirm: (CodexUnreadCompletionCandidate) async -> CodexUnreadCompletionCandidate?
    let claim: (CodexUnreadCompletionCandidate) -> CodexCompletionEmissionClaim?
    let isClaimCurrent: (CodexCompletionEmissionClaim) -> Bool
    let post: (CodexCompletionReminderEmission, @escaping @Sendable (Bool) -> Void) -> Void
    let remove: ([String]) -> Void
}

/// One deadline and one serial verification batch, with no native polling.
/// All effects are injected so sleep, read changes and late daemon callbacks
/// can be verified without native notifications or real sessions.
@MainActor
final class CodexCompletionReminderDelivery {
    private let dependencies: CodexCompletionReminderDependencies
    private var enabled = false
    private var minutes = CodexCompletionReminderSchedule.defaultMinutes
    private var configuration = UUID()
    private var timer: Task<Void, Never>?
    private var timerID = UUID()
    private var deadline: TimeInterval?
    private var verification: Task<Void, Never>?
    private var verificationID: UUID?
    private var verifyingCandidates: [CodexUnreadCompletionCandidate] = []
    private var emissions: [String: CodexCompletionReminderEmission] = [:]
    private var reconciling = false
    private var needsReconcile = false

    init(dependencies: CodexCompletionReminderDependencies) { self.dependencies = dependencies }

    func refresh(enabled: Bool, minutes: Int) {
        let minutes = CodexCompletionReminderSchedule.normalizedMinutes(minutes)
        if self.enabled != enabled || self.minutes != minutes {
            self.enabled = enabled
            self.minutes = minutes
            configuration = UUID()
            verification?.cancel()
            verification = nil
            verificationID = nil
            let interrupted = verifyingCandidates
            verifyingCandidates = []
            schedule(nil)
            // A changed interval or feature generation never retries a due
            // source confirmation that may already have been requested.
            interrupted.forEach(dependencies.retire)
        }
        guard !reconciling else { needsReconcile = true; return }
        reconciling = true
        repeat {
            needsReconcile = false
            reconcile()
        } while needsReconcile
        reconciling = false
    }

    private func reconcile() {
        let now = dependencies.now()
        let obsolete = emissions.values.filter { !isCurrent($0, now: now) }.map(\.notificationID)
        for id in obsolete { emissions.removeValue(forKey: id) }
        if !obsolete.isEmpty { dependencies.remove(obsolete) }
        guard enabled else { schedule(nil); return }

        let candidates = dependencies.candidates()
        var ready: [CodexUnreadCompletionCandidate] = []
        for candidate in candidates {
            if now >= CodexCompletionReminderSchedule.expires(candidate) {
                dependencies.retire(candidate)
            } else {
                // The owner completion can precede the local log publication.
                // Require the merged completed/no-request gate at the due
                // confirmation, not during that harmless publication lag.
                ready.append(candidate)
            }
        }
        // Owner refresh publishes a snapshot while this batch is suspended.
        // That publication may reconcile cleanup, but must not start a second
        // confirmation or cancel the batch that requested it.
        guard verification == nil else { return }
        let due = ready.filter { CodexCompletionReminderSchedule.deadline($0, minutes: minutes) <= now }
        if !due.isEmpty {
            schedule(nil)
            verify(due)
            return
        }
        let candidateDeadlines = ready.map { CodexCompletionReminderSchedule.deadline($0, minutes: minutes) }
        let cleanupDeadlines = emissions.values.flatMap(\.claims).map {
            CodexCompletionReminderSchedule.expires($0.candidate)
        }.filter { $0 > now }
        schedule((candidateDeadlines + cleanupDeadlines).min())
    }

    private func verify(_ candidates: [CodexUnreadCompletionCandidate]) {
        let token = UUID()
        let configuration = configuration
        verificationID = token
        verifyingCandidates = candidates
        verification = Task { @MainActor [weak self] in
            guard let self else { return }
            var claims: [CodexCompletionEmissionClaim] = []
            for candidate in candidates {
                guard self.isVerifying(token, configuration: configuration) else { break }
                guard self.dependencies.isEligible(candidate) else {
                    self.dependencies.retire(candidate)
                    continue
                }
                let confirmed = await self.dependencies.confirm(candidate)
                guard self.isVerifying(token, configuration: configuration) else { break }
                guard let confirmed, confirmed.id == candidate.id,
                      self.dependencies.now() < CodexCompletionReminderSchedule.expires(confirmed),
                      self.dependencies.isEligible(confirmed) else {
                    self.dependencies.retire(candidate)
                    continue
                }
                if let claim = self.dependencies.claim(confirmed) { claims.append(claim) }
                else { self.dependencies.retire(confirmed) }
            }
            guard self.isVerifying(token, configuration: configuration) else { return }
            claims = claims.filter { self.dependencies.isClaimCurrent($0)
                && self.dependencies.isEligible($0.candidate)
                && self.dependencies.now() < CodexCompletionReminderSchedule.expires($0.candidate) }
            if !claims.isEmpty { self.post(claims, configuration: configuration) }
            self.verification = nil
            self.verificationID = nil
            self.verifyingCandidates = []
            self.refresh(enabled: self.enabled, minutes: self.minutes)
        }
    }

    private func isVerifying(_ token: UUID, configuration: UUID) -> Bool {
        if let current = readCurrentConfiguration(),
           current.enabled != enabled || CodexCompletionReminderSchedule.normalizedMinutes(current.minutes) != minutes {
            refresh(enabled: current.enabled, minutes: current.minutes)
            return false
        }
        return enabled && self.configuration == configuration && verificationID == token && !Task.isCancelled
    }

    private func post(_ claims: [CodexCompletionEmissionClaim], configuration: UUID) {
        // Unique emission ID plus immutable Core claim generations fence both
        // batch members and feature/awake generations across daemon callbacks.
        let id = "completion-reminder-" + configuration.uuidString + "-" + UUID().uuidString
        let emission = CodexCompletionReminderEmission(notificationID: id,
            configuration: configuration, claims: claims)
        guard isCurrent(emission, now: dependencies.now()) else { return }
        emissions[id] = emission
        dependencies.post(emission) { [weak self] succeeded in
            Task { @MainActor in
                guard let self else { return }
                if !succeeded || self.emissions[id] != emission
                    || !self.isCurrent(emission, now: self.dependencies.now()) {
                    self.emissions.removeValue(forKey: id)
                    // Best effort even when an earlier read/sleep callback
                    // already removed it before the daemon finished adding.
                    self.dependencies.remove([id])
                    self.refreshCurrentConfiguration()
                }
            }
        }
    }

    private func isCurrent(_ emission: CodexCompletionReminderEmission, now: TimeInterval) -> Bool {
        let current = readCurrentConfiguration()
        let matchesConfiguration = current.map {
            $0.enabled && CodexCompletionReminderSchedule.normalizedMinutes($0.minutes) == minutes
        } ?? enabled
        return matchesConfiguration && enabled && emission.configuration == configuration && emission.claims.contains {
            dependencies.isClaimCurrent($0) && dependencies.isEligible($0.candidate)
                && now < CodexCompletionReminderSchedule.expires($0.candidate)
        }
    }

    private func refreshCurrentConfiguration() {
        let current = readCurrentConfiguration()
        refresh(enabled: current?.enabled ?? enabled, minutes: current?.minutes ?? minutes)
    }

    private func readCurrentConfiguration() -> CodexCompletionReminderConfiguration? {
        let current = dependencies.currentConfiguration()
        if let current {
            // A timer can observe an opt-out before SwiftUI runs onChange.
            // Clear Core's live evidence at that same boundary, preserving
            // its terminal ledger across a later opt-in.
            dependencies.synchronizeTracking(current.enabled)
        }
        return current
    }

    private func schedule(_ next: TimeInterval?) {
        guard deadline != next else { return }
        timer?.cancel()
        timer = nil
        timerID = UUID()
        deadline = next
        guard let next else { return }
        let token = timerID
        timer = Task { @MainActor [weak self] in
            guard let self else { return }
            do { try await self.dependencies.sleep(max(0, next - self.dependencies.now())) }
            catch { return }
            guard !Task.isCancelled, self.timerID == token else { return }
            self.timer = nil
            self.deadline = nil
            self.refreshCurrentConfiguration()
        }
    }

    #if DEBUG
    var hasScheduledWorkForTesting: Bool { timer != nil || verification != nil }
    #endif
}
