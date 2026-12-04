import Foundation

/// How the open panel looks. Black is the default: seamless with the notch,
/// as Apple's Dynamic Island is. Liquid Glass, on macOS 26 and later, lets
/// the desktop show through the open panel, as Vibe Island 1.0.56 offers.
/// Fading Glass is the owner's own: the panel stays black at the top and
/// turns to smoked glass in a short stretch at its bottom edge, with the
/// system's clear glass under it while the island holds the keyboard.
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

    /// How much of the desktop the fading glass lets through at its bottom
    /// edge. Balanced is what was measured on Vibe Island 1.0.57's panel at
    /// its middle setting; the steps either side are this project's own.
    var fadeThrough: Double {
        switch self {
        case .subtle: 0.30
        case .balanced: 0.42
        case .clear: 0.60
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
    /// so the panel stays black but for a short stretch of smoked glass.
    /// Measured on Vibe Island 1.0.57's Liquid Glass panel (contract
    /// v7.2.103); until then it was 100.
    static let fadeReach: Double = 41
    /// Nor further than this share of the panel's height.
    static let fadeShareOfHeight = 0.45
    /// The black thins evenly from where the fade starts to this far along
    /// it, and holds from there to the bottom edge.
    static let fadeHoldsFrom = 0.9
    /// The bottom edge never loses more black than this.
    static let fadeThroughLimit = 0.7
    /// How much of the light on the glass's edge is kept. The owner picked
    /// the smoked glass with the light at four tenths.
    static let edgeLightStrength = 0.4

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
        let through = min(Self.fadeThroughLimit, level.fadeThrough * readability.fadeShare)
        return [(0, 1), (Self.fadeHoldsFrom, 1 - through), (1, 1 - through)]
    }
}
