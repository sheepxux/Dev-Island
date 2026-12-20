import Foundation

/// How long the pointer has to rest on the compact island before it opens,
/// or never: then only a click opens it.
///
/// Vibe Island opens on hover, with the wait adjustable from 0 to 0.8 s,
/// and so do the other notch apps people use. With a wait, the pointer only
/// passing over the island on its way to the menu bar does not open it: it
/// has to stop. With none (`immediate`), touching the island opens it.
enum IslandHoverOpen: String, CaseIterable, Identifiable {
    case clickOnly
    case immediate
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
        case .immediate: 0
        case .quick: 0.2
        case .standard: 0.4
        case .relaxed: 0.6
        case .patient: 0.8
        }
    }

    /// Vibe Island's two controls for this: a switch, and under it a delay
    /// that starts at nothing. The stored choice stays one value.
    var opensOnHover: Bool { self != .clickOnly }

    /// The delays the slider stops at, shortest first.
    static let delayStops: [IslandHoverOpen] = allCases.filter(\.opensOnHover)

    /// The stop nearest to a delay in seconds.
    init(delay seconds: TimeInterval) {
        self = Self.delayStops.min { abs(($0.delay ?? 0) - seconds) < abs(($1.delay ?? 0) - seconds) } ?? Self.defaultValue
    }

    /// Where the slider last stood, so switching hover off and on again
    /// brings the same delay back.
    static let lastDelayKey = "island.interaction.hoverOpen.lastDelay"

    /// The Settings label, a localization key.
    var labelKey: String {
        switch self {
        case .clickOnly: "Click only"
        case .immediate: "At once"
        case .quick: "After 0.2 s"
        case .standard: "After 0.4 s"
        case .relaxed: "After 0.6 s"
        case .patient: "After 0.8 s"
        }
    }
}
