import Foundation
import IslandCore

/// The notification daemon may never call back. Only a matching generation
/// completed before its monotonic deadline may clean up notifications or open
/// the reminder gate. Failure never schedules its own retry.
struct PendingRequestReminderStartupGate {
    enum State: Equatable {
        case idle, checking(UUID), ready, unavailable
    }

    static let timeout: TimeInterval = 5
    private(set) var state: State = .idle
    private var deadline: TimeInterval?

    var isReady: Bool { state == .ready }

    mutating func begin(now: TimeInterval, retry: Bool = false) -> UUID? {
        guard state == .idle || (state == .unavailable && retry) else { return nil }
        let generation = UUID()
        state = .checking(generation)
        deadline = now + Self.timeout
        return generation
    }

    func isChecking(_ generation: UUID) -> Bool { state == .checking(generation) }

    mutating func complete(_ generation: UUID, now: TimeInterval) -> Bool {
        guard isChecking(generation), let deadline else { return false }
        guard now < deadline else {
            state = .unavailable
            self.deadline = nil
            return false
        }
        state = .ready
        self.deadline = nil
        return true
    }

    @discardableResult
    mutating func timeOut(_ generation: UUID, now: TimeInterval) -> Bool {
        guard isChecking(generation), let deadline, now >= deadline else { return false }
        state = .unavailable
        self.deadline = nil
        return true
    }
}

/// Memory-only, content-free identities. A reminder never retains a command,
/// question, answer draft, token, or native write capability.
struct PendingRequestReminder: Equatable, Hashable {
    enum ID: Hashable {
        case hook(UUID)
        case codex(group: String, question: String)
        case codexApproval(String)
        case hermes(String)
        case openClaw(kind: String, nativeID: String)
        case openClawQuestion(request: String, question: String)
    }

    let id: ID
    let taskIdentity: TaskIdentity?
    let expiresAt: Date?
}

struct PendingRequestReminderSnapshot: Equatable {
    var requests: [PendingRequestReminder] = []

    init(requests: [AgentActionRequest], nativeEntries: [CodexQuestionEntry],
         codexConnected: Bool, hermesEntries: [HermesNativeApprovalEntry], hermesReady: Bool,
         openClawEntries: [OpenClawApprovalEntry], openClawReady: Bool, now: Date,
         codexApprovals: [CodexNativeApproval] = [],
         openClawQuestionEntries: [CodexQuestionEntry] = [],
         openClawQuestionsConnected: Bool = false,
         openClawQuestionExpirations: [String: Date] = [:]) {
        self.requests = requests.filter { $0.expiresAt > now }.map {
            PendingRequestReminder(id: .hook($0.id), taskIdentity: $0.taskIdentity, expiresAt: $0.expiresAt)
        }
        if codexConnected {
            self.requests += codexApprovals.filter(\.isCurrent).map {
                .init(id: .codexApproval($0.requestFingerprint), taskIdentity: $0.taskIdentity, expiresAt: nil)
            }
            for entry in nativeEntries where NativeQuestionListPresentation.isVisible(entry)
                && (entry.availability == .ready || entry.availability == .writeNotVerified) {
                for question in entry.group.questions where entry.states[question.id] == .editing {
                    self.requests.append(.init(id: .codex(group: entry.id, question: question.id),
                        taskIdentity: .init(source: "codex", id: entry.group.conversationID), expiresAt: nil))
                }
            }
        }
        if hermesReady {
            self.requests += hermesEntries.filter {
                HermesApprovalPresentation.canRespond($0, choice: .once)
                    || HermesApprovalPresentation.canRespond($0, choice: .deny)
            }.map { .init(id: .hermes($0.id), taskIdentity: $0.taskIdentity, expiresAt: nil) }
        }
        if openClawQuestionsConnected {
            for entry in openClawQuestionEntries where entry.group.islandSource == "openclaw"
                && NativeQuestionListPresentation.isVisible(entry) && entry.availability == .ready {
                guard let expiresAt = openClawQuestionExpirations[entry.id], expiresAt > now else { continue }
                for question in entry.group.questions where entry.states[question.id] == .editing {
                    self.requests.append(.init(
                        id: .openClawQuestion(request: entry.group.sourceItemID, question: question.id),
                        taskIdentity: entry.group.islandTaskIdentity, expiresAt: expiresAt))
                }
            }
        }
        if openClawReady {
            self.requests += openClawEntries.filter {
                let entry = OpenClawApprovalPresentationEntry($0)
                return OpenClawApprovalPresentation.canRespond(entry, choice: .once, at: now)
                    || OpenClawApprovalPresentation.canRespond(entry, choice: .deny, at: now)
            }.map { .init(id: .openClaw(kind: $0.kind.rawValue, nativeID: $0.nativeID),
                         taskIdentity: $0.taskIdentity, expiresAt: $0.expiresAt) }
        }
    }

    @MainActor
    static func current(now: Date = .now) -> Self {
        let store = TaskStore.shared
        let isReal = IslandCoordinator.shared.tutorialDemo == nil
        return Self(requests: isReal ? store.pendingActionRequests : [],
            nativeEntries: isReal ? store.codexQuestions.entries : [],
            codexConnected: store.codexQuestions.desktopConnectionState == .connected,
            hermesEntries: isReal && store.hermesApprovals.isEnabled ? store.hermesApprovals.entries : [],
            hermesReady: store.hermesApprovals.connectionState == .ready,
            openClawEntries: isReal && store.openClawApprovals.isEnabled ? store.openClawApprovals.entries : [],
            openClawReady: store.openClawApprovals.connectionState == .ready, now: now,
            codexApprovals: isReal ? store.codexQuestions.nativeApprovals : [],
            openClawQuestionEntries: isReal ? store.openClawQuestions.entries : [],
            openClawQuestionsConnected: store.openClawQuestions.desktopConnectionState == .connected,
            openClawQuestionExpirations: isReal ? Dictionary(uniqueKeysWithValues:
                store.openClawQuestions.entries.compactMap { entry in
                    store.openClawQuestionService.expiresAt(groupID: entry.id).map { (entry.id, $0) }
                }) : [:])
    }
}

/// One deadline per currently pending request, with one emission per identity
/// for this App run. Losing readiness discards the clock; reconnection gets a
/// full interval instead of a catch-up burst. The anti-repeat set is bounded:
/// at capacity reminders pause for new identities until the next App launch.
struct PendingRequestReminderPolicy {
    static let allowedMinutes = [1, 2, 3, 5]
    static let defaultMinutes = 1
    static let maximumRememberedRequests = 4_096

    private struct Waiting {
        let request: PendingRequestReminder
        let firstObservedAt: Date
    }

    private var waiting: [PendingRequestReminder.ID: Waiting] = [:]
    private var reminded: Set<PendingRequestReminder.ID> = []
    private(set) var nextDeadline: Date?

    static func normalizedMinutes(_ value: Int) -> Int {
        allowedMinutes.contains(value) ? value : defaultMinutes
    }

    mutating func cancel() {
        waiting.removeAll()
        nextDeadline = nil
    }

    /// The caller supplies a fresh live snapshot at every deadline. Expiry,
    /// sending, answer and native withdrawal cannot be inferred from a timer.
    mutating func reconcile(_ current: [PendingRequestReminder], enabled: Bool,
                            minutes: Int, now: Date) -> [PendingRequestReminder] {
        guard enabled else { cancel(); return [] }
        let interval = TimeInterval(Self.normalizedMinutes(minutes) * 60)
        let live = Dictionary(current.filter { $0.expiresAt.map { $0 > now } ?? true }
            .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        waiting = waiting.filter { live[$0.key] != nil }
        for request in live.values where !reminded.contains(request.id) {
            if let existing = waiting[request.id] {
                waiting[request.id] = Waiting(request: request, firstObservedAt: existing.firstObservedAt)
            } else if waiting.count + reminded.count < Self.maximumRememberedRequests {
                waiting[request.id] = Waiting(request: request, firstObservedAt: now)
            }
        }
        var due: [PendingRequestReminder] = []
        for entry in waiting.values where entry.firstObservedAt.addingTimeInterval(interval) <= now {
            due.append(entry.request)
        }
        for request in due {
            waiting.removeValue(forKey: request.id)
            reminded.insert(request.id)
        }
        nextDeadline = waiting.values.map { entry in
            let deadline = entry.firstObservedAt.addingTimeInterval(interval)
            return min(deadline, entry.request.expiresAt ?? deadline)
        }.min()
        return due
    }
}
