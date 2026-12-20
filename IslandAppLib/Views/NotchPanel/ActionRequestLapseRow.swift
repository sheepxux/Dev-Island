import SwiftUI
import IslandCore

/// A hook request that left without the user's answer, in the receipt tray
/// (contract v7.2.86). Drawn as the OpenClaw "Approval expired" receipt is:
/// the Agent's tile, what happened, where to answer, the command. It stays
/// until closed or the session moves on, and offers the way to the session
/// while the island still has it.
struct ActionRequestLapseRow: View {
    let group: ActionRequestLapseGroup
    /// `nil` once the session has left the island: nowhere to go.
    let onOpenSession: (() -> Void)?
    let onDismiss: () -> Void

    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            AgentLogoBadge(source: group.sources.first ?? group.lapses[0].request.source,
                           size: TaskCardLeadingIdentityMetrics.tileSize,
                           ink: Palette.textPrimary, badge: Palette.islandTile)
            VStack(alignment: .leading, spacing: 4) {
                Text(ActionRequestLapsePresentation.title(group, language: language))
                    .font(Typo.islandLabel(textSize))
                    .foregroundStyle(Palette.textSecondary)
                Text(ActionRequestLapsePresentation.detail(group, language: language))
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textSecondary)
                if let line = ActionRequestLapsePresentation.requestLine(group) {
                    Text(line).font(Typo.islandCode(textSize))
                        .foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.tail)
                }
                if let onOpenSession {
                    Button(action: onOpenSession) {
                        Label(L10n.string("Go to session", language: language), systemImage: "arrow.up.forward")
                    }
                    .buttonStyle(IslandQuietActionButtonStyle())
                    .pointingHandCursor()
                    .accessibilityHint(L10n.string("Opens the session this request came from.", language: language))
                    .padding(.top, 4)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(PressableButtonStyle(pressedScale: 0.96))
            .pointingHandCursor()
            .help(L10n.string("Close", language: language))
            .accessibilityLabel(L10n.string("Close", language: language))
        }
        .padding(10)
        .background(Palette.islandRaised, in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }
}
