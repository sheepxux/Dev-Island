import SwiftUI
import IslandCore

/// A second live session, split off the compact bar as its own black circle:
/// the Agent it belongs to, and an orange point while it waits on you.
struct IslandCompanionCircle: View {
    let task: AgentTask
    let diameter: CGFloat

    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        ZStack {
            Circle()
                .fill(Palette.notchBlack)

            AgentLogoBadge(
                source: task.source,
                size: diameter - 6,
                ink: Palette.textPrimary,
                badge: nil
            )
            .id(task.source)
            .transition(.opacity)
        }
        .frame(width: diameter, height: diameter)
        .overlay(alignment: .topTrailing) {
            if task.status == .waiting {
                Circle()
                    .fill(Palette.stateWaiting)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Palette.notchBlack, lineWidth: 1.5))
                    .offset(x: 1, y: -1)
                    .transition(.opacity)
            }
        }
        .animation(Motion.colorTransition, value: task.status)
        .contentShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("Second session: %@", language: language, TaskCardPresentation.liveTitle(for: task)))
        .accessibilityAddTraits(.isButton)
    }
}

/// The circle leaves from under the bar's trailing edge and travels out to
/// its place, so it reads as part of the island separating rather than a
/// second object fading in.
struct IslandCompanionSplit: ViewModifier {
    let progress: CGFloat
    let travel: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.6 + 0.4 * progress, anchor: .leading)
            .offset(x: -travel * (1 - progress))
    }
}

extension AnyTransition {
    static func islandCompanionSplit(travel: CGFloat) -> AnyTransition {
        .modifier(
            active: IslandCompanionSplit(progress: 0, travel: travel),
            identity: IslandCompanionSplit(progress: 1, travel: travel)
        )
    }
}
