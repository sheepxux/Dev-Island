import Foundation
import IslandCore

/// One live emission per provider/window/event, with a unique identity for every
/// delivery attempt. Late system callbacks can retire only their own emission.
struct UsageNotificationLedger: Sendable {
    fileprivate struct Slot: Hashable, Sendable {
        let provider: AgentUsageSnapshot.Provider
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
        let slot = Slot(provider: alert.provider, window: alert.window.kind, event: alert.kind.rawValue)
        let emission = Emission(
            identifier: "usage-alert-\(UUID().uuidString)-\(slot.provider.rawValue)-\(slot.window.rawValue)-\(slot.event)",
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

    /// Whose alert a live emission is, so the caller can check that
    /// provider's own opt-in.
    func provider(ofIdentifier identifier: String) -> AgentUsageSnapshot.Provider? {
        emissions.values.first { $0.identifier == identifier }?.alert.provider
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

    /// Retires one provider's emissions, or every emission.
    mutating func clear(provider: AgentUsageSnapshot.Provider? = nil) -> [String] {
        let cleared = emissions.filter { provider == nil || $0.key.provider == provider }
        for slot in cleared.keys { emissions.removeValue(forKey: slot) }
        return cleared.values.map(\.identifier)
    }
}
