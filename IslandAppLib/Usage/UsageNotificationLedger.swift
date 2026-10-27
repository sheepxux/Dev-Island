import Foundation
import IslandCore

/// One live emission per window/event pair, with a unique identity for every
/// delivery attempt. Late system callbacks can retire only their own emission.
struct UsageNotificationLedger: Sendable {
    fileprivate struct Slot: Hashable, Sendable {
        let window: AgentUsageWindow.Kind
        let event: String
    }

    struct Emission: Sendable {
        let identifier: String
        let alert: UsageAlertPolicy.Alert
        fileprivate let slot: Slot
    }

    private var emissions: [Slot: Emission] = [:]

    var count: Int { emissions.count }

    mutating func begin(_ alert: UsageAlertPolicy.Alert) -> (emission: Emission, replacedIdentifier: String?) {
        let slot = Slot(window: alert.window.kind, event: alert.kind.rawValue)
        let emission = Emission(
            identifier: "usage-alert-\(UUID().uuidString)-\(slot.window.rawValue)-\(slot.event)",
            alert: alert,
            slot: slot
        )
        let previous = emissions.updateValue(emission, forKey: slot)
        return (emission, previous?.identifier)
    }

    func isCurrent(_ emission: Emission) -> Bool {
        emissions[emission.slot]?.identifier == emission.identifier
    }

    func contains(identifier: String) -> Bool {
        emissions.values.contains { $0.identifier == identifier }
    }

    /// The foreground delegate checks live preferences and freshness again
    /// after macOS has accepted the request but before showing its banner.
    func permitsPresentation(identifier: String, enabled: Bool, threshold: Int, at now: Date) -> Bool {
        guard enabled,
              let emission = emissions.values.first(where: { $0.identifier == identifier }),
              emission.alert.threshold == UsagePreferences.normalizedThreshold(threshold) else { return false }
        return UsageNotificationPresentation.isCurrent(emission.alert, at: now)
    }

    @discardableResult
    mutating func retire(_ emission: Emission) -> Bool {
        guard isCurrent(emission) else { return false }
        emissions.removeValue(forKey: emission.slot)
        return true
    }

    mutating func clear() -> [String] {
        let identifiers = emissions.values.map(\.identifier)
        emissions.removeAll()
        return identifiers
    }
}
