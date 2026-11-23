import Foundation

/// A brief reveal: the island opens by itself to show something that does
/// not wait on the user (a finished task, a failure), stays for a moment,
/// and folds again. Vibe Island does the same: it opens when a task
/// finishes unless told to keep to a dot, its reveal stays 5 s by default,
/// Esc ends it early, and a click elsewhere leaves it alone unless the
/// owner chooses otherwise.
///
/// A request that waits on the user is never a brief reveal: it stays
/// until it is answered or closed.
enum IslandBriefReveal {
    /// Open the island when a task finishes. On by default.
    static let completionKey = "island.notifications.autoExpandCompletion"
    static let completionDefault = true

    /// How long a brief reveal stays, in seconds.
    static let dwellKey = "island.reveal.dwellSeconds"
    static let dwellChoices: [Int] = [3, 5, 10, 15, 30]
    static let dwellDefault = 5

    /// Whether a click outside the island ends a brief reveal at once. Off
    /// by default: the reveal arrives while the user is working elsewhere,
    /// and their next click there is not about the island.
    static let closeOnOutsideClickKey = "island.reveal.closeOnOutsideClick"
    static let closeOnOutsideClickDefault = false

    static func opensOnCompletion(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: completionKey) as? Bool ?? completionDefault
    }

    /// One of the choices; anything else stored there reads as the default.
    static func dwell(in defaults: UserDefaults = .standard) -> TimeInterval {
        let stored = defaults.object(forKey: dwellKey) as? Int ?? dwellDefault
        return TimeInterval(dwellChoices.contains(stored) ? stored : dwellDefault)
    }

    static func closesOnOutsideClick(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: closeOnOutsideClickKey) as? Bool ?? closeOnOutsideClickDefault
    }
}
