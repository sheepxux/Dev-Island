import SwiftUI

/// The light on the compact island's edge, as Vibe Island shows it: a
/// steady ring in the waiting hue while anything waits on the user, and
/// one flash in a state's hue when that state appears or finishes.
struct IslandEdgeGlow: Equatable {
    var color: Color
    /// 0 is dark, 1 is full.
    var strength: Double

    static let rise = Animation.easeOut(duration: 0.22)
    /// How long a flash stays lit before it fades.
    static let hold: TimeInterval = 1.2
    static let fade = Animation.easeInOut(duration: 0.9)

    /// The ring itself, and the two soft halos around it.
    static let ringWidth: CGFloat = 1.5
    static let innerRadius: CGFloat = 4
    static let outerRadius: CGFloat = 10

    /// The hue a change in the sessions lights: a failure in red, a finish
    /// in green, a session starting in the running white. A failure wins
    /// over a finish, a finish over a start. Waiting is the steady ring,
    /// not a flash.
    static func flashColor(from old: TaskStatusSummary, to new: TaskStatusSummary) -> Color? {
        if new.failed > old.failed { return Palette.stateFailed }
        if new.completed > old.completed { return Palette.stateCompleted }
        if new.running > old.running { return Palette.stateRunning }
        return nil
    }
}

/// The ring drawn along the island's outline, outside its clip so the halo
/// reaches past the edge. The halo is cut away inside the outline, so the
/// island stays black and only its edge lights.
struct IslandEdgeGlowRing: View {
    let outline: NotchPanelShape
    let glow: IslandEdgeGlow

    var body: some View {
        ZStack {
            outline
                .stroke(glow.color, lineWidth: IslandEdgeGlow.ringWidth * 2)
                .shadow(color: glow.color.opacity(0.9), radius: IslandEdgeGlow.innerRadius)
                .shadow(color: glow.color.opacity(0.55), radius: IslandEdgeGlow.outerRadius)
                .mask {
                    Rectangle()
                        .padding(-IslandEdgeGlow.outerRadius * 3)
                        .overlay { outline.blendMode(.destinationOut) }
                        .compositingGroup()
                }
            outline.stroke(glow.color, lineWidth: IslandEdgeGlow.ringWidth)
        }
        .opacity(glow.strength)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
