import Foundation
import IslandCore

public enum UsagePreferences {
    public static let localInsightsEnabledKey = "devIsland.usage.localInsightsEnabled"
    /// Claude Code's limits, received as its status line command. Its own
    /// opt-in: turning it on changes a setting in Claude Code.
    public static let claudeEnabledKey = "devIsland.usage.claudeStatusLineEnabled"
    public static let alertsEnabledKey = "devIsland.usage.alertsEnabled"
    public static let alertThresholdKey = "devIsland.usage.alertThreshold"
    public static let allowedThresholds = [50, 80, 90]
    public static let defaultThreshold = 80

    public static func normalizedThreshold(_ value: Int) -> Int {
        allowedThresholds.contains(value) ? value : defaultThreshold
    }

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            localInsightsEnabledKey: false,
            claudeEnabledKey: false,
            alertsEnabledKey: false,
            alertThresholdKey: defaultThreshold,
        ])
    }

    /// The switch that turns one provider's usage on.
    public static func enabledKey(for provider: AgentUsageSnapshot.Provider) -> String {
        switch provider {
        case .codex: return localInsightsEnabledKey
        case .claudeCode: return claudeEnabledKey
        }
    }

    /// A provider's alerts need that provider's own switch and the shared
    /// alerts switch. One provider's switch never stands in for another's.
    public static func alertsEnabled(
        for provider: AgentUsageSnapshot.Provider,
        in defaults: UserDefaults = .standard
    ) -> Bool {
        defaults.bool(forKey: enabledKey(for: provider)) && defaults.bool(forKey: alertsEnabledKey)
    }

    /// Whether any usage alert could be delivered, which is when macOS may
    /// be asked for permission to notify.
    public static func anyAlertsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        alertsEnabled(for: .codex, in: defaults) || alertsEnabled(for: .claudeCode, in: defaults)
    }
}
