import Foundation

/// A recovered runtime row has no Hook-owned terminal boundary. Recheck only
/// the identities this recovery cycle admitted, and withdraw unobservable
/// activity without converting absence or elapsed time into completion.
struct HermesRecoveryRefreshPolicy {
    static let activeInterval: TimeInterval = 15
    static let unavailableRetryIntervals: [TimeInterval] = [5, 15, 30]
    static let maximumSupersededSamples = 3

    private var candidates: [AgentTask] = []
    private var unavailableRetries = 0
    private var supersededSamples = 0
    private(set) var visibleTasks: [AgentTask] = []
    private(set) var nextDelay: TimeInterval?

    var hasCandidates: Bool { !candidates.isEmpty }

    mutating func seed(_ tasks: [AgentTask]) {
        var seen: Set<TaskIdentity> = []
        candidates = tasks.filter {
            $0.source == "hermes" && $0.status == .running && seen.insert($0.identity).inserted
        }.prefix(LocalAgentConnector.maximumSessions).map { $0 }
        visibleTasks = candidates
        unavailableRetries = 0
        supersededSamples = 0
        nextDelay = candidates.isEmpty ? nil : Self.activeInterval
    }

    mutating func reset() { self = Self() }

    mutating func retire(_ sessionIDs: Set<String>) {
        candidates.removeAll { sessionIDs.contains($0.id) }
        visibleTasks.removeAll { sessionIDs.contains($0.id) }
        if candidates.isEmpty { reset() }
    }

    /// Busy unrelated Hooks can repeatedly invalidate a whole-source sample.
    /// They cannot keep an unconfirmed recovered Running row alive forever.
    /// This is its own observation budget, never an idle/success inference or
    /// a charge against transport-unavailable retries.
    mutating func superseded() {
        guard !candidates.isEmpty else { reset(); return }
        supersededSamples += 1
        guard supersededSamples < Self.maximumSupersededSamples else { reset(); return }
        nextDelay = Self.activeInterval
    }

    mutating func apply(_ observations: [HermesDesktopRuntimeSession]?, now: Date) {
        guard !candidates.isEmpty else { reset(); return }
        guard let observations else {
            visibleTasks = []
            guard unavailableRetries < Self.unavailableRetryIntervals.count else { reset(); return }
            nextDelay = Self.unavailableRetryIntervals[unavailableRetries]
            unavailableRetries += 1
            return
        }

        // A follow-up cannot discover another session or restore an identity
        // retired by a prior successful observation. The native probe already
        // bounds and validates the complete response before returning it.
        let active = Set(observations.filter {
            $0.status == .working || $0.status == .starting
        }.map(\.sessionId))
        candidates = candidates.compactMap { task in
            guard active.contains(task.id) else { return nil }
            var refreshed = task
            refreshed.updatedAt = now
            return refreshed
        }
        visibleTasks = candidates
        unavailableRetries = 0
        supersededSamples = 0
        nextDelay = candidates.isEmpty ? nil : Self.activeInterval
    }
}

/// Only the inert DEBUG lifecycle fixture can replace these dependencies.
/// Production keeps the existing bounded, read-only runtime probe. Task.sleep
/// uses a monotonic duration, so wall-clock changes cannot accelerate retries.
struct HermesRecoveryRefreshDependencies: Sendable {
    let probe: @Sendable () async -> [HermesDesktopRuntimeSession]?
    let read: @Sendable () async -> HermesSamplerResult
    let sleep: @Sendable (TimeInterval) async throws -> Void
    let now: @Sendable () -> Date
    let continuousNow: @Sendable () -> ContinuousClock.Instant

    init(probe: @escaping @Sendable () async -> [HermesDesktopRuntimeSession]?,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void,
         now: @escaping @Sendable () -> Date,
         continuousNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.probe = probe
        self.read = { HermesSamplerResult(recovery: await probe(), hook: nil) }
        self.sleep = sleep
        self.now = now
        self.continuousNow = continuousNow
    }

    init(sample: @escaping @Sendable () async -> HermesRuntimeSample?,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void,
         now: @escaping @Sendable () -> Date,
         continuousNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.probe = { await sample()?.recoverySessions }
        self.read = {
            let result = await sample()
            return HermesSamplerResult(recovery: result?.recoverySessions, hook: result)
        }
        self.sleep = sleep
        self.now = now
        self.continuousNow = continuousNow
    }

    static let live = Self(
        sample: { await HermesDesktopRuntimeProbe().sample() },
        sleep: { try await Task.sleep(for: .seconds($0)) },
        now: { .now }
    )
}

struct HermesSamplerResult: Sendable {
    let recovery: [HermesDesktopRuntimeSession]?
    let hook: HermesRuntimeSample?
}
