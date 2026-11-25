import AppKit
import SwiftUI
import IslandCore

/// One product-wide interpretation of macOS Increase Contrast.
///
/// Dev Island deliberately uses black island surfaces and very quiet rules
/// in the standard appearance. Those custom colors do not become stronger just
/// because macOS switches to a high-contrast appearance, so the palette must
/// provide that second state explicitly. Keeping the values here prevents
/// each screen from inventing a different "high contrast" gray.
enum InterfaceContrastPolicy {
    enum Role: CaseIterable {
        case secondaryText
        case tertiaryText
        case hairline
        case islandBorder
        case idleState
    }

    struct Tone: Equatable {
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double

        init(hex: UInt32, alpha: Double = 1) {
            red = Double((hex >> 16) & 0xFF) / 255
            green = Double((hex >> 8) & 0xFF) / 255
            blue = Double(hex & 0xFF) / 255
            self.alpha = alpha
        }

        /// The 8-bit sRGB value an OKLCH token renders as.
        init(_ color: OKLCH, alpha: Double = 1) {
            self.init(hex: color.hex, alpha: alpha)
        }

        var nsColor: NSColor {
            NSColor(
                srgbRed: red,
                green: green,
                blue: blue,
                alpha: alpha
            )
        }
    }

    static func isIncreased(_ contrast: ColorSchemeContrast) -> Bool {
        contrast == .increased
    }

    /// System state for custom palette colors. AppKit normalizes the legacy
    /// high-contrast appearance names back to Aqua on current macOS, so
    /// `NSAppearance.name` is not a trustworthy signal here.
    static var systemPrefersIncreasedContrast: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment[
            "DEV_ISLAND_FORCE_INCREASED_CONTRAST"
        ] == "1" {
            return true
        }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    static func usesIncreasedContrast(_ contrast: ColorSchemeContrast) -> Bool {
        isIncreased(contrast) || systemPrefersIncreasedContrast
    }

    /// Island roles are Apple's neutral grays on black (the Dynamic Island
    /// palette). Quiet text stays at WCAG AA on the raised card or better;
    /// hierarchy comes from the lightness steps between roles, and Increase
    /// Contrast moves every role one step brighter (rules gain alpha
    /// instead).
    static func tone(for role: Role, increased: Bool) -> Tone {
        switch (role, increased) {
        case (.secondaryText, false): return Tone(hex: 0xA1A1A6)
        case (.secondaryText, true):  return Tone(hex: 0xC7C7CC)
        case (.tertiaryText, false):  return Tone(hex: 0x8E8E93)
        case (.tertiaryText, true):   return Tone(hex: 0xAEAEB2)
        case (.hairline, false):      return .white(0.10)
        case (.hairline, true):       return .white(0.24)
        case (.islandBorder, false):  return .white(0.08)
        case (.islandBorder, true):   return .white(0.26)
        // Idle stays quieter than every active state, but it must remain
        // legible as Dev Island's nine-point signature on a black menu bar.
        case (.idleState, false):     return Tone(hex: 0x7C7C80)
        case (.idleState, true):      return Tone(hex: 0x98989D)
        }
    }

    static func systemColor(for role: Role) -> NSColor {
        tone(
            for: role,
            increased: systemPrefersIncreasedContrast
        ).nsColor
    }

    static func borderWidth(increased: Bool, standard: CGFloat) -> CGFloat {
        increased ? max(1, standard) : standard
    }
}

/// The island's opaque primitives. The island is always dark, whatever the
/// window appearance, so these do not resolve per appearance.
enum IslandTone {
    /// Matches the hardware notch exactly; the panel grows out of it.
    static let top: UInt32 = 0x000000
    /// A card raised off the panel (iOS `secondarySystemBackground`, dark).
    static let raised: UInt32 = 0x1C1C1E
    /// The tile behind an Agent's logo, one step above `raised` so it reads
    /// on the panel and inside a request card alike.
    static let tile: UInt32 = 0x2C2C2E
    /// Secondary pill under the pointer and under a press, stepping up the
    /// system gray ramp from `tile`.
    static let controlHover: UInt32 = 0x3A3A3C
    static let controlPressed: UInt32 = 0x48484A
    /// The corner badge of a turn the user stopped: present, asking nothing.
    static let badgeNeutral: UInt32 = 0x636366
    static let textPrimary: UInt32 = 0xF5F5F7
    static let actionHover: UInt32 = 0xFFFFFF
    static let actionPressed: UInt32 = 0xD1D1D6
    static let actionShortcut: UInt32 = 0x6E6E73
    static let waiting: UInt32 = SystemHue.orangeDark
    /// Work in progress: Apple's accessible dark blue, about 7:1 on black,
    /// so the light, the badge and the glow read as "working" while orange
    /// stays the one hue that means "needs you".
    static let running: UInt32 = SystemHue.blueDarkAccessible
    static let failed: UInt32 = SystemHue.redDark
    /// A finished turn: the emerald Vibe Island uses, at the owner's
    /// request (2026-11-25, "用 vibe island 的那个高级绿"). Measured off
    /// its island on this Mac and converted from the display's colour
    /// space to sRGB: about #1EC45E for the main tone and #49DE80 for the
    /// light one, a few units either side. Against Apple's dark-mode green
    /// (#30D158, which it replaces on the island) it leans a little
    /// towards blue, sits a little deeper and is more saturated. About
    /// 9:1 on black. Windows keep Apple's green (`SystemHue`).
    static let completed: UInt32 = 0x22C55E
    /// The light step of the same green: the core of the finished mark.
    static let completedLight: UInt32 = 0x4ADE80
    /// The tool a session is calling, on its card's live line, as Vibe
    /// Island sets it: blue, monospaced.
    static let toolName: UInt32 = SystemHue.blueDarkAccessible
    /// A session compacting its context: Apple's accessible dark purple,
    /// as Vibe Island marks it. Purple means nothing else on the island.
    static let compacting: UInt32 = 0xDA8FFF
}

/// Island color roles. The island is a Dynamic Island on the Mac: black,
/// seamless with the notch, neutral gray type, and Apple's system hues for
/// state. Windows resolve their own roles per appearance (`Palette.Window`).
///
/// State colors encode urgency, not category. A session that needs you is
/// orange, and orange means nothing else: it is the only state that earns a
/// count badge. Running work is blue, whatever tool it is calling; a failure
/// is red; a finished response is green. The user's own stop asks nothing,
/// so it is neutral, not orange.
enum Palette {
    private static func adaptive(_ role: InterfaceContrastPolicy.Role) -> Color {
        Color(nsColor: NSColor(name: nil) { _ in
            InterfaceContrastPolicy.systemColor(for: role)
        })
    }

    // Surfaces
    /// Matches the hardware notch exactly; the silhouette must be seamless.
    static let notchBlack   = Color(hex: IslandTone.top)
    static let islandTop    = Color(hex: IslandTone.top)
    /// A card raised off the panel, edged with `hairline`. Shadows disappear
    /// on black, so the island separates surfaces by tone and ring alone.
    static let islandRaised = Color(hex: IslandTone.raised)
    /// Commands and plan text sunk into a card.
    static let islandWell   = Color(hex: IslandTone.top)
    /// The tile an Agent's logo sits on in panel rows.
    static let islandTile   = Color(hex: IslandTone.tile)
    static let islandBadgeNeutral = Color(hex: IslandTone.badgeNeutral)
    static let islandControlHover = Color(hex: IslandTone.controlHover)
    static let islandControlPressed = Color(hex: IslandTone.controlPressed)
    /// The request card's primary button under the pointer and pressed.
    static let islandActionHover   = Color(hex: IslandTone.actionHover)
    static let islandActionPressed = Color(hex: IslandTone.actionPressed)
    /// A printed shortcut (⌃Y) on the light primary button: 4.7:1.
    static let islandActionShortcut = Color(hex: IslandTone.actionShortcut)
    static let islandToolName = Color(hex: IslandTone.toolName)

    // Type + rules
    static let textPrimary   = Color(hex: IslandTone.textPrimary)
    static let textSecondary = adaptive(.secondaryText)
    static let textTertiary  = adaptive(.tertiaryText)
    static let hairline      = adaptive(.hairline)
    static let islandBorder  = adaptive(.islandBorder)

    // States
    static let stateIdle      = adaptive(.idleState)
    static let stateRunning   = Color(hex: IslandTone.running)
    static let stateWaiting   = Color(hex: IslandTone.waiting)
    static let stateCompleted = Color(hex: IslandTone.completed)
    static let stateFailed    = Color(hex: IslandTone.failed)
    /// Not a state of its own: a session compacts while it works or rests.
    static let stateCompacting = Color(hex: IslandTone.compacting)
}

extension TaskStatus {
    /// Per-state token color.
    var color: Color {
        switch self {
        case .running:   return Palette.stateRunning
        case .waiting:   return Palette.stateWaiting
        case .completed: return Palette.stateCompleted
        case .failed:    return Palette.stateFailed
        }
    }
}

/// Bar/dot state — derived from `TaskStore.tasks` highest priority, plus an
/// `idle` value used when no tasks exist.
///
/// Attention-first presentation priority (`TaskPresentationPolicy`):
/// `Waiting > a fresh Failed > a fresh Completed > Running > older results >
/// Idle`. A failure leads for a minute, a finish for 15 seconds.
enum BarState: Equatable {
    case idle
    case running
    case waiting
    case completed
    case failed

    var color: Color {
        switch self {
        case .idle:      return Palette.stateIdle
        case .running:   return Palette.stateRunning
        case .waiting:   return Palette.stateWaiting
        case .completed: return Palette.stateCompleted
        case .failed:    return Palette.stateFailed
        }
    }

    static func derive(
        from tasks: [AgentTask],
        now: Date = .now
    ) -> BarState {
        let status = TaskPresentationPolicy.primaryTask(
            in: tasks,
            now: now
        )?.presentedStatus
        return derive(fromPrimaryStatus: status)
    }

    /// Map an already selected attention-first session without sorting its
    /// collection again. Root-island rendering uses this after constructing a
    /// single `IslandPresentationSnapshot`; generic callers can keep using
    /// `derive(from:now:)` when their input ordering is unknown.
    static func derive(fromPrimaryStatus status: TaskStatus?) -> BarState {
        switch status {
        case .running?:   return .running
        case .waiting?:   return .waiting
        case .completed?: return .completed
        case .failed?:    return .failed
        case nil:         return .idle
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red:   Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >>  8) & 0xFF) / 255,
            blue:  Double( hex        & 0xFF) / 255,
            opacity: alpha
        )
    }
}
