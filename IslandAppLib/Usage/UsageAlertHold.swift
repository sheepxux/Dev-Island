import Foundation
import IslandCore

/// Usage alerts that came while the person was away. They wait, and are shown
/// once the person is back, with the newest reading of the same window.
///
/// Waiting does not loosen any rule an alert is shown by: the window it is
/// about must not have ended, and the reading shown must be no older than any
/// usage alert allows. An alert whose reading has gone stale waits for a newer
/// one of the same window, and is dropped when that window ends. Memory only;
/// at most one alert per provider and window.
struct UsageAlertHold: Sendable {
    private struct Slot: Hashable, Sendable {
        let provider: AgentUsageSnapshot.Provider
        let window: AgentUsageWindow.Kind
    }

    private enum Outcome {
        case ready(UsageAlertPolicy.Alert)
        case waiting
        case gone
    }

    private var held: [Slot: UsageAlertPolicy.Alert] = [:]
    private var readings: [AgentUsageSnapshot.Provider: AgentUsageSnapshot] = [:]

    var isEmpty: Bool { held.isEmpty }
    var count: Int { held.count }

    /// A later alert for the same window replaces an earlier one: crossing
    /// the threshold and then running out while away is one alert, the second.
    mutating func hold(_ alert: UsageAlertPolicy.Alert) {
        let slot = Slot(provider: alert.provider, window: alert.window.kind)
        if let earlier = held[slot], earlier.observedAt > alert.observedAt { return }
        held[slot] = alert
    }

    /// The provider's newest reading, or nil when it has none.
    mutating func observe(_ snapshot: AgentUsageSnapshot?, provider: AgentUsageSnapshot.Provider) {
        guard let snapshot else { readings[provider] = nil; return }
        guard snapshot.provider == provider else { return }
        if let known = readings[provider], known.observedAt > snapshot.observedAt { return }
        readings[provider] = snapshot
    }

    /// Takes out the alerts that can be shown now, brought up to date, and
    /// drops the ones whose window is over. The rest keep waiting.
    mutating func release(now: Date) -> [UsageAlertPolicy.Alert] {
        var ready: [UsageAlertPolicy.Alert] = []
        for (slot, alert) in held {
            switch outcome(of: alert, now: now) {
            case .ready(let current):
                ready.append(current)
                held[slot] = nil
            case .gone:
                held[slot] = nil
            case .waiting:
                break
            }
        }
        return ready.sorted {
            ($0.provider.rawValue, $0.window.kind.rawValue) < ($1.provider.rawValue, $1.window.kind.rawValue)
        }
    }

    /// Drops one provider's waiting alerts, or every one.
    mutating func drop(provider: AgentUsageSnapshot.Provider? = nil) {
        held = held.filter { provider != nil && $0.key.provider != provider }
        if let provider { readings[provider] = nil } else { readings.removeAll() }
    }

    private func outcome(of alert: UsageAlertPolicy.Alert, now: Date) -> Outcome {
        guard let reset = alert.window.resetsAt, reset.timeIntervalSince1970.isFinite,
              now.timeIntervalSince1970.isFinite, reset > now else { return .gone }
        var current = alert
        if let reading = readings[alert.provider], reading.observedAt > alert.observedAt {
            // A newer reading without this window says nothing about it.
            guard let window = reading.windows.first(where: { $0.kind == alert.window.kind }) else {
                return Self.presentable(alert, now: now)
            }
            // A different window is a new cycle: what the alert says is over.
            guard window.durationMinutes == alert.window.durationMinutes,
                  window.resetsAt == reset else { return .gone }
            switch alert.kind {
            case .approachingLimit where window.usedPercent < Double(alert.threshold): return .gone
            case .exhausted where window.usedPercent < 100: return .gone
            default: break
            }
            current = UsageAlertPolicy.Alert(provider: alert.provider, kind: alert.kind, window: window,
                                             observedAt: reading.observedAt, threshold: alert.threshold)
        }
        return Self.presentable(current, now: now)
    }

    private static func presentable(_ alert: UsageAlertPolicy.Alert, now: Date) -> Outcome {
        UsageNotificationPresentation.isCurrent(alert, at: now) ? .ready(alert) : .waiting
    }
}
