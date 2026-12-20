import Foundation
import IslandCore

/// Pure, memory-only transition policy for one provider's own windows. Each
/// provider has its own instance.
/// The first fresh reading establishes a baseline; it never creates a catch-up
/// alert. No clock tick can establish a quota reset or available capacity.
struct UsageAlertPolicy: Sendable {
    static let allowedThresholds = [50, 80, 90]
    static let defaultThreshold = 80
    static let maximumSnapshotAge: TimeInterval = 15 * 60

    struct Alert: Equatable, Sendable {
        enum Kind: String, Equatable, Sendable {
            case approachingLimit
            case exhausted
            case resetConfirmed
        }

        let provider: AgentUsageSnapshot.Provider
        let kind: Kind
        let window: AgentUsageWindow
        let observedAt: Date
        let threshold: Int

        init(provider: AgentUsageSnapshot.Provider = .codex, kind: Kind, window: AgentUsageWindow,
             observedAt: Date, threshold: Int) {
            self.provider = provider
            self.kind = kind
            self.window = window
            self.observedAt = observedAt
            self.threshold = threshold
        }
    }

    private struct Observation: Sendable {
        var window: AgentUsageWindow
        var reachedThreshold: Bool
        var reachedExhaustion: Bool

        init(window: AgentUsageWindow, threshold: Int) {
            self.window = window
            reachedThreshold = window.usedPercent >= Double(threshold)
            reachedExhaustion = window.usedPercent >= 100
        }
    }

    private var configuredThreshold: Int?
    private var latestObservedAt: Date?
    // The model allows exactly primary and secondary, so storage is bounded
    // without discarding a cycle's deduplication history when usage falls.
    private var observations: [AgentUsageWindow.Kind: Observation] = [:]

    static func normalizedThreshold(_ value: Int) -> Int {
        allowedThresholds.contains(value) ? value : defaultThreshold
    }

    /// Call on disable or source changes. A later fresh reading starts a new
    /// baseline, even if it is already above the configured threshold.
    mutating func reset() {
        configuredThreshold = nil
        latestObservedAt = nil
        observations.removeAll()
    }

    /// Returns at most one event per current window, in primary/secondary order.
    /// Repeated or out-of-order observations cannot revise the baseline or emit.
    /// The current model has no account identity: a new-cycle event means only
    /// that fresh local provider data reports a later, lower-used window. It
    /// must not be presented as proof that a particular account fully recovered.
    mutating func reconcile(_ snapshot: AgentUsageSnapshot?, enabled: Bool,
                            threshold: Int = Self.defaultThreshold,
                            now: Date) -> [Alert] {
        guard enabled else { reset(); return [] }
        let threshold = Self.normalizedThreshold(threshold)
        if configuredThreshold != threshold {
            reset()
            configuredThreshold = threshold
        }
        guard let snapshot, Self.isFresh(snapshot, now: now),
              latestObservedAt.map({ snapshot.observedAt > $0 }) ?? true else { return [] }
        latestObservedAt = snapshot.observedAt

        var alerts: [Alert] = []
        for window in snapshot.windows.sorted(by: { $0.kind.rawValue < $1.kind.rawValue }) {
            guard let resetAt = window.resetsAt,
                  resetAt.timeIntervalSince1970.isFinite, resetAt > now else { continue }
            guard var previous = observations[window.kind] else {
                observations[window.kind] = Observation(window: window, threshold: threshold)
                continue
            }
            let sameCycle = Self.isSameCycle(previous.window, window)
            let kind: Alert.Kind?
            if sameCycle {
                if window.usedPercent >= 100, !previous.reachedExhaustion {
                    kind = .exhausted
                    previous.reachedThreshold = true
                    previous.reachedExhaustion = true
                } else if window.usedPercent >= Double(threshold), !previous.reachedThreshold {
                    kind = .approachingLimit
                    previous.reachedThreshold = true
                } else {
                    kind = nil
                }
                previous.window = window
                observations[window.kind] = previous
            } else {
                // A changed timestamp before the previous reset, a different
                // duration or nondecreasing usage is not reset evidence.
                let confirmedNewCycle = previous.window.durationMinutes == window.durationMinutes
                    && previous.reachedThreshold
                    && previous.window.resetsAt.map({
                        snapshot.observedAt >= $0 && resetAt > $0
                    }) == true
                    && window.usedPercent < previous.window.usedPercent
                    && window.usedPercent < 100
                kind = confirmedNewCycle ? .resetConfirmed : nil
                observations[window.kind] = Observation(window: window, threshold: threshold)
            }
            if let kind {
                alerts.append(Alert(provider: snapshot.provider, kind: kind, window: window,
                                    observedAt: snapshot.observedAt, threshold: threshold))
            }
        }
        return alerts
    }

    /// Two readings of one window can name its reset a few seconds apart.
    /// Cycles are hours or days long, so a minute cannot hide a new one.
    static func isSameCycle(_ a: AgentUsageWindow, _ b: AgentUsageWindow) -> Bool {
        guard a.durationMinutes == b.durationMinutes, let first = a.resetsAt, let second = b.resetsAt else { return false }
        return abs(first.timeIntervalSince(second)) <= 60
    }

    private static func isFresh(_ snapshot: AgentUsageSnapshot, now: Date) -> Bool {
        guard now.timeIntervalSince1970.isFinite else { return false }
        let age = now.timeIntervalSince(snapshot.observedAt)
        return age.isFinite && age >= 0 && age <= maximumSnapshotAge
    }
}
