import Foundation

public enum UsagePreferences {
    public static let localInsightsEnabledKey = "devIsland.usage.localInsightsEnabled"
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
            alertsEnabledKey: false,
            alertThresholdKey: defaultThreshold,
        ])
    }
}
