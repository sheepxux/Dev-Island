import Foundation

/// Whether a click on a session's row goes to its terminal or app. On by
/// default; Vibe Island has the same choice as "disable click-to-jump".
/// Off, a click on a row does nothing, and the session switcher (⌃G) still
/// goes there.
enum IslandClickJump {
    static let preferenceKey = "island.interaction.clickToJump"
    static let defaultValue = true

    static func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool ?? defaultValue
    }
}
