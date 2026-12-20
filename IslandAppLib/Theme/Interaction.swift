import SwiftUI
import AppKit

// Shared interaction affordances for elements inside the island window.

/// Which panel controls the pointer is over right now. As a non-active
/// app our `NSCursor.set()` is clobbered whenever the active app or the
/// system touches the cursor, with no notification; `IslandWindow`'s mouse
/// poll re-asserts the hand while this is non-empty (2026-09-24: hovering a
/// session row showed the hand for a second, then an arrow).
@MainActor
enum IslandCursorAffordance {
    private(set) static var hoveredControls: Set<UUID> = []

    static var wantsPointingHand: Bool { !hoveredControls.isEmpty }

    static func setHovering(_ hovering: Bool, control: UUID) {
        if hovering {
            hoveredControls.insert(control)
        } else {
            hoveredControls.remove(control)
        }
    }
}

/// Hover-driven pointing-hand cursor for interactive panel elements.
///
/// Uses `NSCursor.set()` rather than the push/pop stack: our borderless,
/// non-key window doesn't participate in AppKit's cursor-rect machinery,
/// so a push whose matching pop is skipped (click morphs the hierarchy
/// before un-hover fires) permanently corrupts the stack. `set()` is
/// idempotent and self-healing — the window's mouse-tracking poll resets
/// the cursor at every silhouette boundary crossing anyway, and keeps
/// re-asserting the hand while any control reports hover
/// (`IslandCursorAffordance`).
struct PointingHandCursor: ViewModifier {
    var isEnabled = true

    @State private var control = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                let wantsHand = hovering && isEnabled
                IslandCursorAffordance.setHovering(wantsHand, control: control)
                if wantsHand {
                    NSCursor.pointingHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            .onDisappear {
                IslandCursorAffordance.setHovering(false, control: control)
            }
    }
}

extension View {
    func pointingHandCursor(enabled: Bool = true) -> some View {
        modifier(PointingHandCursor(isEnabled: enabled))
    }
}

/// Press feedback for panel buttons: a quick, subtle scale-down while the
/// mouse button is held. `.plain` (used before) gives zero visual response
/// to a press, which reads as "did that register?".
struct PressableButtonStyle: ButtonStyle {
    /// Full-size surfaces barely move; icon buttons can opt into a slightly
    /// stronger response without making rows visibly "bounce".
    var pressedScale: CGFloat = 0.997

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                InteractionFeedbackPolicy.pressScale(
                    isPressed: configuration.isPressed,
                    pressedScale: pressedScale,
                    reduceMotion: reduceMotion
                )
            )
            .opacity(configuration.isPressed ? 0.90 : 1)
            .animation(
                Motion.respectingReducedMotion(
                    reduceMotion,
                    preferred: Motion.press
                ),
                value: configuration.isPressed
            )
    }
}

/// The one decision button shape on the island, shared by every request
/// card. Primary is the white pill; secondary is a filled gray pill, the
/// macOS button over a dark material. Pairs of decisions pass
/// `fillsWidth` so they split the row into two equal targets.
struct IslandPillButtonStyle: ButtonStyle {
    enum Role { case primary, secondary }

    var role: Role = .secondary
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        IslandPillButtonBody(configuration: configuration, role: role, fillsWidth: fillsWidth)
    }
}

/// What a pill button tells its label: whether the pointer is over it, and
/// whether it spans its row, so a label can place a key hint at its far end.
private struct IslandPillHoveredKey: EnvironmentKey { static let defaultValue = false }
private struct IslandPillFillsWidthKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var islandPillHovered: Bool {
        get { self[IslandPillHoveredKey.self] }
        set { self[IslandPillHoveredKey.self] = newValue }
    }
    var islandPillFillsWidth: Bool {
        get { self[IslandPillFillsWidthKey.self] }
        set { self[IslandPillFillsWidthKey.self] = newValue }
    }
}

enum IslandPillMetrics {
    static let height: CGFloat = 30
    static let horizontalPadding: CGFloat = 14
    static let pairSpacing: CGFloat = 8
}

private struct IslandPillButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let role: IslandPillButtonStyle.Role
    let fillsWidth: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @State private var isHovering = false

    var body: some View {
        let capsule = Capsule(style: .continuous)
        configuration.label
            .environment(\.islandPillHovered, isHovering)
            .environment(\.islandPillFillsWidth, fillsWidth)
            .font(Typo.islandControl)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, IslandPillMetrics.horizontalPadding)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: IslandPillMetrics.height)
            .background { capsule.fill(background) }
            .overlay {
                if increasedContrast, role == .secondary {
                    capsule.strokeBorder(Palette.hairline, lineWidth: 1)
                }
            }
            .contentShape(capsule)
            .scaleEffect(
                InteractionFeedbackPolicy.pressScale(
                    isPressed: configuration.isPressed,
                    pressedScale: 0.97,
                    reduceMotion: reduceMotion
                )
            )
            .animation(Motion.press, value: configuration.isPressed)
            .animation(
                Motion.respectingReducedMotion(reduceMotion, preferred: Motion.hoverHighlight),
                value: isHovering
            )
            .onHover { isHovering = isEnabled && $0 }
            .pointingHandCursor(enabled: isEnabled)
    }

    private var increasedContrast: Bool {
        InterfaceContrastPolicy.usesIncreasedContrast(accessibilityContrast)
    }

    private var foreground: Color {
        guard isEnabled else { return Palette.textTertiary }
        return role == .primary ? Palette.islandTop : Palette.textPrimary
    }

    private var background: Color {
        switch role {
        case .primary:
            guard isEnabled else { return Palette.textPrimary.opacity(0.10) }
            if configuration.isPressed { return Palette.islandActionPressed }
            return isHovering ? Palette.islandActionHover : Palette.textPrimary
        case .secondary:
            guard isEnabled else { return Palette.islandTile.opacity(0.6) }
            if configuration.isPressed { return Palette.islandControlPressed }
            return isHovering ? Palette.islandControlHover : Palette.islandTile
        }
    }
}

/// A low-noise outlined capsule for compact island surfaces. The empty panel
/// uses it so the next step reads as interactive without turning a quiet
/// state into a promotion.
struct IslandQuietActionButtonStyle: ButtonStyle {
    /// The header-line size: a glyph beside a countdown, not a pill of its own.
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        IslandQuietActionButtonBody(configuration: configuration, compact: compact)
    }
}

enum IslandQuietActionMetrics {
    static let compactHeight: CGFloat = 18
    static let compactHorizontalPadding: CGFloat = 7
    /// How far the compact capsule may reach past a header line's text.
    static let compactLineOverhang: CGFloat = 2
}

private struct IslandQuietActionButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let compact: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let capsule = Capsule()
        configuration.label
            .font(Typo.islandControl)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? IslandQuietActionMetrics.compactHorizontalPadding : 12)
            .frame(height: compact ? IslandQuietActionMetrics.compactHeight : IslandPillMetrics.height)
            .background {
                capsule
                    .fill(Palette.textPrimary.opacity(configuration.isPressed ? 0.10 : (isHovering ? 0.07 : 0.035)))
                    .overlay { capsule.strokeBorder(Palette.hairline, lineWidth: 0.75) }
            }
            .contentShape(capsule)
            .scaleEffect(
                InteractionFeedbackPolicy.pressScale(
                    isPressed: configuration.isPressed,
                    pressedScale: 0.96,
                    reduceMotion: reduceMotion
                )
            )
            .animation(Motion.press, value: configuration.isPressed)
            .animation(
                Motion.respectingReducedMotion(reduceMotion, preferred: Motion.hoverHighlight),
                value: isHovering
            )
            .onHover { isHovering = isEnabled && $0 }
            .pointingHandCursor(enabled: isEnabled)
    }

    private var foreground: Color {
        guard isEnabled else { return Palette.textTertiary }
        return isHovering || configuration.isPressed ? Palette.textPrimary : Palette.textSecondary
    }
}

/// Icon-only island controls (history, settings). The glyph stays small; the
/// hit area is a 28pt circle, the macOS size for a toolbar control.
struct IslandIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IslandIconButtonBody(configuration: configuration)
    }
}

private struct IslandIconButtonBody: View {
    let configuration: ButtonStyle.Configuration

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isHovering || configuration.isPressed ? Palette.textPrimary : Palette.textSecondary)
            .frame(width: 28, height: 28)
            .background {
                Circle().fill(Palette.textPrimary.opacity(configuration.isPressed ? 0.10 : (isHovering ? 0.06 : 0)))
            }
            .contentShape(Circle())
            .scaleEffect(
                InteractionFeedbackPolicy.pressScale(
                    isPressed: configuration.isPressed,
                    pressedScale: 0.96,
                    reduceMotion: reduceMotion
                )
            )
            .animation(Motion.press, value: configuration.isPressed)
            .animation(
                Motion.respectingReducedMotion(reduceMotion, preferred: Motion.hoverHighlight),
                value: isHovering
            )
            .onHover { isHovering = $0 }
            .pointingHandCursor()
    }
}

/// Pure interaction policy shared by button styles and covered without
/// relying on a rendered SwiftUI frame. Reduced Motion preserves immediate
/// opacity/color acknowledgement while removing press-scale geometry.
enum InteractionFeedbackPolicy {
    static func pressScale(
        isPressed: Bool,
        pressedScale: CGFloat,
        reduceMotion: Bool
    ) -> CGFloat {
        guard isPressed, Motion.allowsSpatialFeedback(reduceMotion) else {
            return 1
        }
        return pressedScale
    }
}
