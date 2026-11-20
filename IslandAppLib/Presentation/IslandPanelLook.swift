import Foundation

/// How the open panel looks. Black is the default: seamless with the notch,
/// as Apple's Dynamic Island is. Liquid Glass, on macOS 26 and later, lets
/// the desktop show through the open panel, as Vibe Island 1.0.56 offers.
/// The compact bar stays black either way: it is part of the menu bar.
enum IslandPanelLook: String, CaseIterable, Identifiable {
    case black
    case liquidGlass

    static let preferenceKey = "island.appearance.panelLook"
    static let defaultValue = IslandPanelLook.black

    init(storedValue: String) { self = Self(rawValue: storedValue) ?? Self.defaultValue }

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .black: "Black"
        case .liquidGlass: "Liquid Glass"
        }
    }

    /// Liquid Glass exists from macOS 26.
    static var isGlassAvailable: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// The glass to draw, or nil for black: when black is chosen, when this
    /// Mac has no Liquid Glass, and when Reduce Transparency is on.
    static func glass(storedLook: String, storedLevel: String, storedReadability: String,
                      reduceTransparency: Bool, glassAvailable: Bool = isGlassAvailable) -> IslandGlassStyle? {
        guard IslandPanelLook(storedValue: storedLook) == .liquidGlass,
              glassAvailable, !reduceTransparency else { return nil }
        return IslandGlassStyle(level: IslandGlassLevel(storedValue: storedLevel),
                                readability: IslandGlassReadability(storedValue: storedReadability))
    }
}

/// How much of the desktop shows through the glass.
enum IslandGlassLevel: String, CaseIterable, Identifiable {
    case subtle
    case balanced
    case clear

    static let preferenceKey = "island.appearance.glassLevel"
    static let defaultValue = IslandGlassLevel.balanced

    init(storedValue: String) { self = Self(rawValue: storedValue) ?? Self.defaultValue }

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .subtle: "Subtle"
        case .balanced: "Balanced"
        case .clear: "See-through"
        }
    }

    /// The black left over the glass when the panel is open.
    var blackOpacity: Double {
        switch self {
        case .subtle: 0.65
        case .balanced: 0.5
        case .clear: 0.35
        }
    }
}

/// How dark the glass is kept behind the island's light text.
enum IslandGlassReadability: String, CaseIterable, Identifiable {
    case standard
    case high

    static let preferenceKey = "island.appearance.glassReadability"
    static let defaultValue = IslandGlassReadability.standard

    init(storedValue: String) { self = Self(rawValue: storedValue) ?? Self.defaultValue }

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .standard: "Standard"
        case .high: "High"
        }
    }

    /// Black added on top of what the glass level leaves.
    var additionalBlack: Double { self == .high ? 0.2 : 0 }
}

/// What the open panel's glass is made of.
struct IslandGlassStyle: Equatable {
    /// Never darker than this, so the island stays glass; never lighter
    /// than the clearest level, so its light text stays legible.
    static let blackRange: ClosedRange<Double> = 0.35...0.85
    /// The glass's own dark tint, under the black.
    static let tintOpacity = 0.2

    var level: IslandGlassLevel
    var readability: IslandGlassReadability

    /// The black over the glass at the open panel.
    var blackOpacity: Double {
        min(Self.blackRange.upperBound,
            max(Self.blackRange.lowerBound, level.blackOpacity + readability.additionalBlack))
    }

    /// The black over the glass `tone` of the way from the bar (0, fully
    /// black like the notch) to the open panel (1).
    func blackOpacity(tone: Double) -> Double {
        let tone = min(1, max(0, tone.isFinite ? tone : 0))
        return 1 - (1 - blackOpacity) * tone
    }
}
