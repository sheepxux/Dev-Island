import SwiftUI

/// The light around the compact island: a soft halo that spills out past
/// its lower edge, with no line drawn on the edge itself. The owner asked
/// for this look on 2026-11-25 from a picture of an island glowing softly
/// underneath; before that it was a thin ring. Two things they then
/// settled the same day: the halo is the state's own colour (blue while a
/// session works, orange while something waits on the user, green and red
/// for a finish and a failure), not the picture's run of several hues; and
/// on the two sides it fades out towards the top instead of climbing to
/// the menu bar.
///
/// When it lights is as it was with the ring (the owner again, the same
/// day: "光圈触发的状态就是跟之前一样就行"): steady while anything waits on
/// the user, and one flash when a session starts, finishes or fails. It
/// is not on for the whole of a working turn.
struct IslandEdgeGlow: Equatable {
    /// The halo's tones, left to right along the island: one state's hue
    /// with a lighter step of it in the middle.
    var colors: [Color]
    /// 0 is dark, 1 is full.
    var strength: Double

    init(colors: [Color], strength: Double) {
        self.colors = colors
        self.strength = strength
    }

    /// A halo in one state's hue: the hue at both ends and a lighter step
    /// of it between, which gives the glow some depth.
    init(color: Color, strength: Double) {
        self.init(colors: Self.ramp(around: color), strength: strength)
    }

    static func ramp(around color: Color) -> [Color] {
        let lighter = DotMatrixColor(color).blended(toward: DotMatrixColor(.white), 0.35)
        return [color, Color(.sRGB, red: lighter.red, green: lighter.green, blue: lighter.blue, opacity: lighter.alpha),
                color]
    }

    static let rise = Animation.easeOut(duration: 0.22)
    /// How long a flash stays lit before it fades.
    static let hold: TimeInterval = 1.2
    static let fade = Animation.easeInOut(duration: 0.9)

    /// Two blurred bands along the outline: a narrow bright one against
    /// the edge and a wide faint one that carries the colour outward.
    static let coreWidth: CGFloat = 8
    static let coreBlur: CGFloat = 5
    static let washWidth: CGFloat = 18
    static let washBlur: CGFloat = 14
    static let washOpacity: Double = 0.85
    /// How far the halo can reach past the edge; the mask leaves this much
    /// room around the outline.
    static let reach: CGFloat = 44
    /// On the sides the halo is nothing at this share of the island's
    /// height from the top and full by the second, so it wraps the lower
    /// corners and the bottom edge without climbing to the menu bar.
    static let sideFadeStart: CGFloat = 0.2
    static let sideFadeEnd: CGFloat = 0.85

    /// Which halo the island wears. Waiting outranks everything: it is the
    /// one that asks, and it is steady. Otherwise the island glows only
    /// for as long as a flash lasts.
    static func glow(state: BarState, flashColor: Color?, flashStrength: Double) -> IslandEdgeGlow? {
        if state == .waiting { return IslandEdgeGlow(color: Palette.stateWaiting, strength: 1) }
        if let flashColor, flashStrength > 0 { return IslandEdgeGlow(color: flashColor, strength: flashStrength) }
        return nil
    }

    /// The hue a change in the sessions lights: a failure in red, a finish
    /// in green, a session starting in the running blue. A failure wins
    /// over a finish, a finish over a start. Waiting is the steady ring,
    /// not a flash.
    static func flashColor(from old: TaskStatusSummary, to new: TaskStatusSummary) -> Color? {
        if new.failed > old.failed { return Palette.stateFailed }
        if new.completed > old.completed { return Palette.stateCompleted }
        if new.running > old.running { return Palette.stateRunning }
        return nil
    }
}

/// The halo drawn around the island's outline, outside its clip so it
/// reaches past the edge, and cut away inside the outline so the island
/// stays black. Nothing here moves by itself: it is drawn once and only
/// redrawn when the island changes size or the hues change.
struct IslandEdgeGlowRing: View {
    let outline: NotchPanelShape
    let glow: IslandEdgeGlow

    var body: some View {
        let hues = LinearGradient(colors: glow.colors, startPoint: .leading, endPoint: .trailing)
        ZStack {
            outline
                .stroke(hues, lineWidth: IslandEdgeGlow.washWidth)
                .blur(radius: IslandEdgeGlow.washBlur)
                .opacity(IslandEdgeGlow.washOpacity)
            outline
                .stroke(hues, lineWidth: IslandEdgeGlow.coreWidth)
                .blur(radius: IslandEdgeGlow.coreBlur)
        }
        .mask {
            Rectangle()
                .padding(-IslandEdgeGlow.reach)
                .overlay { outline.blendMode(.destinationOut) }
                .compositingGroup()
        }
        // Nothing at the top of the sides, everything below the island.
        .mask {
            GeometryReader { proxy in
                let reach = IslandEdgeGlow.reach
                let total = proxy.size.height + 2 * reach
                LinearGradient(stops: [
                    .init(color: .clear, location: (reach + proxy.size.height * IslandEdgeGlow.sideFadeStart) / total),
                    .init(color: .black, location: (reach + proxy.size.height * IslandEdgeGlow.sideFadeEnd) / total),
                ], startPoint: .top, endPoint: .bottom)
                .padding(-reach)
            }
        }
        .opacity(glow.strength)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
