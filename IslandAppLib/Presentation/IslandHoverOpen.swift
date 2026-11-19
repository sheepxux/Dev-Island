import Foundation

/// How long the pointer has to rest on the compact island before it opens,
/// or never: then only a click opens it.
///
/// Vibe Island opens on hover, with the wait adjustable up to 0.8 s, and so
/// do the other notch apps people use. The pointer only passing over the
/// island on its way to the menu bar does not open it: it has to stop.
enum IslandHoverOpen: String, CaseIterable, Identifiable {
    case clickOnly
    case quick
    case standard
    case relaxed
    case patient

    static let preferenceKey = "island.interaction.hoverOpen"
    static let defaultValue = IslandHoverOpen.standard

    init(storedValue: String) { self = Self(rawValue: storedValue) ?? Self.defaultValue }

    var id: String { rawValue }

    /// The rest before opening; nil when only a click opens the island.
    var delay: TimeInterval? {
        switch self {
        case .clickOnly: nil
        case .quick: 0.2
        case .standard: 0.4
        case .relaxed: 0.6
        case .patient: 0.8
        }
    }

    /// The Settings label, a localization key.
    var labelKey: String {
        switch self {
        case .clickOnly: "Click only"
        case .quick: "After 0.2 s"
        case .standard: "After 0.4 s"
        case .relaxed: "After 0.6 s"
        case .patient: "After 0.8 s"
        }
    }
}
