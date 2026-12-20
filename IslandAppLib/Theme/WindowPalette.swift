import AppKit
import IslandCore
import SwiftUI

extension Palette {
    /// Settings, Welcome, History and every other conventional window.
    ///
    /// Windows follow the Mac: they resolve for Light and Dark appearance and
    /// for Increase Contrast the way `NSColor`'s semantic colors do, take the
    /// user's accent color for the primary action and selection, and keep
    /// hue for state alone. Ink is neutral black or white at an alpha, like
    /// `labelColor`, so one role reads on the window, a group and the
    /// sidebar. Alphas are tuned so quiet text still clears 4.5:1 on every
    /// window ground (`WindowPaletteTests`); the system's own secondary and
    /// tertiary labels do not.
    enum Window {
        /// The roles below as unresolved tones, so tests can pin contrast in
        /// every appearance.
        enum Tones {
            // Ground
            static let canvas = AppearanceTone(light: .init(hex: 0xF3F3F5), dark: .init(hex: 0x1E1E20))
            static let canvasDeep = AppearanceTone(light: .init(hex: 0xE7E7EA), dark: .init(hex: 0x29292C))
            static let surface = AppearanceTone(light: .init(hex: 0xFFFFFF), dark: .init(hex: 0x2B2B2E))
            static let field = AppearanceTone(light: .init(hex: 0xFFFFFF), dark: .init(hex: 0x232326))

            // Ink
            static let ink = AppearanceTone(
                light: .black(0.86), dark: .white(0.88),
                lightIncreased: .black(0.95), darkIncreased: .white(0.97)
            )
            static let inkSoft = AppearanceTone(
                light: .black(0.78), dark: .white(0.80),
                lightIncreased: .black(0.90), darkIncreased: .white(0.92)
            )
            static let textSecondary = AppearanceTone(
                light: .black(0.66), dark: .white(0.62),
                lightIncreased: .black(0.78), darkIncreased: .white(0.76)
            )
            static let textTertiary = AppearanceTone(
                light: .black(0.57), dark: .white(0.50),
                lightIncreased: .black(0.70), darkIncreased: .white(0.64)
            )
            static let textPlaceholder = AppearanceTone(light: .black(0.30), dark: .white(0.28))

            // Rules and interaction washes
            static let hairline = AppearanceTone(
                light: .black(0.09), dark: .white(0.10),
                lightIncreased: .black(0.22), darkIncreased: .white(0.24)
            )
            static let hairlineStrong = AppearanceTone(
                light: .black(0.15), dark: .white(0.16),
                lightIncreased: .black(0.32), darkIncreased: .white(0.34)
            )
            static let divider = AppearanceTone(
                light: .black(0.12), dark: .white(0.12),
                lightIncreased: .black(0.28), darkIncreased: .white(0.28)
            )
            static let ring = AppearanceTone(
                light: .black(0.06), dark: .white(0.07),
                lightIncreased: .black(0.22), darkIncreased: .white(0.22)
            )
            static let hover = AppearanceTone(light: .black(0.045), dark: .white(0.06))
            static let pressed = AppearanceTone(light: .black(0.08), dark: .white(0.10))

            // State
            static let attention = AppearanceTone(
                light: .init(hex: SystemHue.orangeLight), dark: .init(hex: SystemHue.orangeDark)
            )
            /// Orange is light in both appearances, so marks on it stay dark.
            static let onAttention = AppearanceTone(.black(0.86))
            static let attentionText = AppearanceTone(
                light: .init(hex: SystemHue.orangeTextLight), dark: .init(hex: SystemHue.orangeDark),
                lightIncreased: .init(hex: SystemHue.orangeTextLightIncreased),
                darkIncreased: .init(hex: SystemHue.orangeTextDarkIncreased)
            )
            static let attentionWash = AppearanceTone(
                light: .init(hex: SystemHue.orangeLight, alpha: 0.10),
                dark: .init(hex: SystemHue.orangeDark, alpha: 0.14)
            )
            static let attentionHair = AppearanceTone(
                light: .init(hex: SystemHue.orangeLight, alpha: 0.35),
                dark: .init(hex: SystemHue.orangeDark, alpha: 0.40),
                lightIncreased: .init(hex: SystemHue.orangeTextLight, alpha: 0.70),
                darkIncreased: .init(hex: SystemHue.orangeDark, alpha: 0.75)
            )
            static let failed = AppearanceTone(
                light: .init(hex: SystemHue.redLight), dark: .init(hex: SystemHue.redDark),
                lightIncreased: .init(hex: SystemHue.redLightIncreased),
                darkIncreased: .init(hex: SystemHue.redDarkIncreased)
            )
            static let completed = AppearanceTone(
                light: .init(hex: SystemHue.greenTextLight), dark: .init(hex: SystemHue.greenDark),
                lightIncreased: .init(hex: SystemHue.greenTextLightIncreased),
                darkIncreased: .init(hex: SystemHue.greenDarkIncreased)
            )
            static let running = AppearanceTone(
                light: .init(hex: SystemHue.blueTextLight), dark: .init(hex: SystemHue.blueDarkAccessible),
                lightIncreased: .init(hex: SystemHue.blueTextLightIncreased),
                darkIncreased: .init(hex: SystemHue.blueTextDarkIncreased)
            )
        }

        // Ground
        /// The window itself.
        static let canvas = Tones.canvas.color
        /// Sidebars and sunken wells, one step off the canvas.
        static let canvasDeep = Tones.canvasDeep.color
        /// Grouped content.
        static let surface = Tones.surface.color
        /// Text fields and other editable wells.
        static let field = Tones.field.color

        // Ink
        static let ink = Tones.ink.color
        /// Unselected sidebar labels.
        static let inkSoft = Tones.inkSoft.color
        static let textSecondary = Tones.textSecondary.color
        static let textTertiary = Tones.textTertiary.color
        /// Placeholders and disabled labels only — never information.
        static let textPlaceholder = Tones.textPlaceholder.color

        // Accent
        /// The user's accent color (System Settings → Appearance): the one
        /// primary action per view, sidebar selection, switches.
        static let accent = Color(nsColor: .controlAccentColor)
        /// Labels and glyphs drawn on `accent`.
        static let onAccent = Color.white

        // Rules and interaction washes
        static let hairline = Tones.hairline.color
        static let hairlineStrong = Tones.hairlineStrong.color
        /// Row separators, drawn one physical pixel tall by `WindowDivider`.
        static let divider = Tones.divider.color
        /// The first layer of a raised group's shadow stack: the edge.
        static let ring = Tones.ring.color
        static let hover = Tones.hover.color
        static let pressed = Tones.pressed.color
        /// Shadow ink for objects lifted off the ground; callers set the
        /// opacity per layer.
        static let shadow = Color.black

        /// The Welcome stage (`WelcomeTutorialCanvas`): a light, see-through
        /// wash from the menu bar's lower edge to the bottom of the screen, so
        /// the user's desktop ghosts through. Opaque under Reduce
        /// Transparency. No text ever sits on it; every string lives on the
        /// card's opaque `canvas`. The tour is always shown in Light
        /// appearance (`OnboardingWindow`).
        static let stage = translucent(standard: Sand.s50, alpha: 0.70)
        static let stageDeep = translucent(standard: Sand.s100, alpha: 0.78)
        /// The dark ground behind whatever the tour points at
        /// (`WelcomeTutorialCanvas` plate and stem), lighter than the island
        /// so the black island sits on it rather than melting into it.
        /// Nearly opaque so the pulse's contrast never depends on the
        /// desktop; opaque under Reduce Transparency; one step darker under
        /// Increase Contrast. Never text.
        static let stagePlate = translucent(
            standard: Sand.s800,
            increased: Sand.s850,
            alpha: 0.97,
            increasedAlpha: 1.0
        )
        /// The light pulse travelling the stem toward the card. A mark,
        /// never text: over 7:1 on `stagePlate`.
        static let stageSignal = Sand.s50.color

        // Signals
        /// The tile behind an Agent that needs action.
        static let attention = Tones.attention.color
        /// The vendor mark and dots drawn on `attention`.
        static let onAttention = Tones.onAttention.color
        static let attentionText = Tones.attentionText.color
        static let attentionWash = Tones.attentionWash.color
        static let attentionHair = Tones.attentionHair.color
        static let destructive = Tones.failed.color
        /// A session at work: blue, as on the island.
        static let stateRunning = Tones.running.color
        /// A check or a service that asks nothing and reports nothing wrong
        /// (checking, a retry, listening): quiet, not a session's blue.
        static let stateNeutral = Tones.textSecondary.color
        static let stateCompleted = Tones.completed.color
        static let stateWaiting = Tones.attentionText.color
        static let stateFailed = Tones.failed.color

        /// Radii are chosen per layer and derived where layers nest
        /// (inner = outer − padding): pane 18 around a 10pt inset, groups 12
        /// (System Settings), inset wells 8, tiles 8, controls are capsules.
        enum Radius {
            static let pane: CGFloat = 18
            static let group: CGFloat = 12
            static let inset: CGFloat = 8
            static let tile: CGFloat = 8
        }

        /// See-through stage surfaces. Reduce Transparency is the system
        /// switch that governs translucent surfaces, so it makes them opaque;
        /// Increase Contrast moves lightness one step.
        private static func translucent(
            standard: OKLCH,
            increased: OKLCH? = nil,
            alpha: Double,
            increasedAlpha: Double? = nil
        ) -> Color {
            Color(nsColor: NSColor(name: nil) { _ in
                let increasedContrast = InterfaceContrastPolicy.systemPrefersIncreasedContrast
                let base = increasedContrast ? (increased ?? standard) : standard
                let resolvedAlpha: Double
                if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                    resolvedAlpha = 1
                } else {
                    resolvedAlpha = increasedContrast ? (increasedAlpha ?? alpha) : alpha
                }
                return base.opacity(resolvedAlpha).nsColor
            })
        }
    }
}

/// Relative luminance and contrast helpers for the window palette, exposed so
/// tests can pin the ink/ground ratios the design relies on. Ratios are read
/// from the same tones the palette renders, so the test and the palette
/// cannot drift apart.
enum WindowPaletteContrast {
    typealias Tone = InterfaceContrastPolicy.Tone

    static func relativeLuminance(hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(hex >> 16) + 0.7152 * channel(hex >> 8) + 0.0722 * channel(hex)
    }

    static func ratio(_ foreground: UInt32, on background: UInt32) -> Double {
        let lighter = max(relativeLuminance(hex: foreground), relativeLuminance(hex: background))
        let darker = min(relativeLuminance(hex: foreground), relativeLuminance(hex: background))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// The opaque sRGB color a translucent tone renders over `ground`.
    static func composite(_ tone: Tone, over ground: UInt32) -> UInt32 {
        func channel(_ top: Double, _ shift: UInt32) -> UInt32 {
            let bottom = Double((ground >> shift) & 0xFF) / 255
            let mixed = top * tone.alpha + bottom * (1 - tone.alpha)
            return UInt32((mixed * 255).rounded()) << shift
        }
        return channel(tone.red, 16) | channel(tone.green, 8) | channel(tone.blue, 0)
    }

    static func hex(_ tone: AppearanceTone, dark: Bool, increased: Bool = false) -> UInt32 {
        composite(tone.resolved(dark: dark, increased: increased), over: 0x000000)
    }

    /// Contrast of `foreground` drawn on the opaque `ground` role.
    static func ratio(
        _ foreground: AppearanceTone,
        on ground: AppearanceTone,
        dark: Bool,
        increased: Bool = false
    ) -> Double {
        let groundHex = hex(ground, dark: dark, increased: increased)
        let foregroundHex = composite(foreground.resolved(dark: dark, increased: increased), over: groundHex)
        return ratio(foregroundHex, on: groundHex)
    }

    /// The Welcome stage's opaque stops: the wash is see-through, so these
    /// are the grounds it becomes under Reduce Transparency.
    static let stage = Sand.s50.hex
    static let stageDeep = Sand.s100.hex
    /// The plate the tour's pulse travels on, and the island that sits on it.
    static let stagePlate = Sand.s800.hex
    static let stagePlateIncreased = Sand.s850.hex
    static let stageSignal = Sand.s50.hex
    static let islandOnStage = IslandTone.top
}

extension TaskStatus {
    /// Status marks drawn on a window ground (History). The island's own
    /// colors are tuned for black; these are the same hues tuned for a
    /// window in each appearance.
    var windowColor: Color {
        switch self {
        case .running:   return Palette.Window.stateRunning
        case .waiting:   return Palette.Window.stateWaiting
        case .completed: return Palette.Window.stateCompleted
        case .failed:    return Palette.Window.stateFailed
        }
    }
}

extension BarState {
    /// The same five states as `color`, drawn as marks on a window ground.
    /// Waiting uses the text orange, not the tile fill, so the dots keep
    /// 3:1 against a light window.
    var windowColor: Color {
        switch self {
        case .idle:      return Palette.Window.textTertiary
        case .running:   return Palette.Window.stateRunning
        case .waiting:   return Palette.Window.stateWaiting
        case .completed: return Palette.Window.stateCompleted
        case .failed:    return Palette.Window.stateFailed
        }
    }
}
