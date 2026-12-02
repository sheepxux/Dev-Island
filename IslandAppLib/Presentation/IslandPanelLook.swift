import Foundation

/// How the open panel looks. Black is the default: seamless with the notch,
/// as Apple's Dynamic Island is. Liquid Glass, on macOS 26 and later, lets
/// the desktop show through the open panel, as Vibe Island 1.0.56 offers.
/// Fading Glass is the owner's own: the panel stays black at the top and
/// turns see-through towards its bottom edge, with the system's clear glass
/// under it while the island holds the keyboard.
/// The compact bar stays black either way: it is part of the menu bar.
enum IslandPanelLook: String, CaseIterable, Identifiable {
    case black
    case liquidGlass
    case fadingGlass

    static let preferenceKey = "island.appearance.panelLook"
    static let defaultValue = IslandPanelLook.black

    init(storedValue: String) { self = Self(rawValue: storedValue) ?? Self.defaultValue }

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .black: "Black"
        case .liquidGlass: "Liquid Glass"
        case .fadingGlass: "Fading Glass"
        }
    }

    /// Whether the desktop shows through the open panel.
    var isGlass: Bool { self != .black }

    /// Liquid Glass exists from macOS 26.
    static var isGlassAvailable: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// The glass to draw, or nil for black: when black is chosen, when this
    /// Mac has no Liquid Glass, and when Reduce Transparency is on.
    static func glass(storedLook: String, storedLevel: String, storedReadability: String,
                      reduceTransparency: Bool, glassAvailable: Bool = isGlassAvailable) -> IslandGlassStyle? {
        let look = IslandPanelLook(storedValue: storedLook)
        guard look.isGlass, glassAvailable, !reduceTransparency else { return nil }
        return IslandGlassStyle(level: IslandGlassLevel(storedValue: storedLevel),
                                readability: IslandGlassReadability(storedValue: storedReadability),
                                fades: look == .fadingGlass)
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

    /// How much stronger than the measured reference the fading glass
    /// lets the desktop through.
    var fadeStrength: Double {
        switch self {
        case .subtle: 1
        case .balanced: 1.3
        case .clear: 1.6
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

    /// How much of the fading glass's see-through is kept.
    var fadeShare: Double { self == .high ? 0.75 : 1 }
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
    /// Fading Glass: black at the top, thinning into clear glass towards
    /// the bottom edge, instead of one even black over dark glass.
    var fades = false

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

    // MARK: Fading Glass

    /// The fade never reaches further up from the bottom edge than this,
    /// so a tall panel keeps its rows on black.
    static let fadeReach: Double = 100
    /// Nor further than this share of the panel's height.
    static let fadeShareOfHeight = 0.45
    /// How much of the desktop comes through along the fade, from where it
    /// starts (0) to the bottom edge (1). Measured on the owner's reference
    /// picture of Apple's dark glass panel.
    static let fadeCurve: [(position: Double, through: Double)] = [
        (0, 0), (0.16, 0.07), (0.38, 0.19), (0.60, 0.32), (0.78, 0.43), (0.89, 0.54), (1, 0.70),
    ]
    /// The bottom edge never loses more black than this.
    static let fadeThroughLimit = 0.9

    /// The black over the whole outline `tone` of the way from the bar to
    /// the open panel. A fading panel drops it altogether once open: the
    /// fade's own layer is then all the black there is.
    func solidBlackOpacity(tone: Double) -> Double {
        guard fades else { return blackOpacity(tone: tone) }
        return 1 - min(1, max(0, tone.isFinite ? tone : 0))
    }

    /// How tall the fade is on a panel of this height.
    func fadeHeight(panelHeight: Double) -> Double {
        guard panelHeight.isFinite else { return 0 }
        return max(0, min(Self.fadeReach, panelHeight * Self.fadeShareOfHeight))
    }

    /// The black left along the fade, top to bottom.
    var fadeBlack: [(position: Double, opacity: Double)] {
        let strength = level.fadeStrength * readability.fadeShare
        return Self.fadeCurve.map { stop in
            (stop.position, 1 - min(Self.fadeThroughLimit, stop.through * strength))
        }
    }
}
