import Foundation

/// Whether the open panel folds once the pointer has left it. On by
/// default, as Vibe Island's own switch is.
///
/// Off, a panel the pointer opened stays until Esc or a click outside it.
/// The switch only ever removes a fold: a panel that would not have folded
/// (a request waits, the island opened by itself, the Welcome tour) is
/// unchanged either way.
enum IslandCollapseOnLeave {
    static let preferenceKey = "island.interaction.collapseOnLeave"
    static let defaultValue = true

    static func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool ?? defaultValue
    }
}
