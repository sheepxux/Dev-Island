import SwiftUI
import IslandCore

/// No default button, selection, or key equivalent: each native response is
/// an explicit click, bound by the parent to the command revision on screen.
struct HermesApprovalSurface: View {
    let entry: HermesNativeApprovalEntry
    var contextTitle: String? = nil
    var isLive = true
    let onRespond: (HermesNativeApprovalChoice) -> Void
    let onOpenHermes: () -> Void

    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 9) {
                AgentLogoBadge(source: "hermes", size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localized("Hermes approval"))
                        .font(Typo.islandLabel(textSize)).foregroundStyle(Palette.stateWaiting)
                    if let contextTitle, !contextTitle.isEmpty {
                        Text(contextTitle).font(Typo.islandMeta(textSize))
                            .foregroundStyle(Palette.textSecondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    if !entry.detail.isEmpty {
                        Text(entry.detail).font(Typo.islandBody(textSize))
                            .foregroundStyle(Palette.textPrimary)
                            .accessibilityIdentifier("hermes-approval-detail")
                    }
                    if !entry.command.isEmpty {
                        Text(entry.command).font(Typo.islandCode(textSize))
                            .foregroundStyle(Palette.textPrimary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.notchBlack.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityIdentifier("hermes-approval-command")
                    }
                }
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
            .frame(minHeight: 74, maxHeight: 154)

            Text(localized(HermesApprovalPresentation.messageKey(entry)))
                .font(Typo.islandMeta(textSize)).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(localized("Open Hermes"), action: onOpenHermes)
                    .buttonStyle(IslandQuietActionButtonStyle())
                    .disabled(!isLive)
                    .accessibilityIdentifier("hermes-approval-open")
                Spacer(minLength: 0)
                if entry.state == .sending {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(localized("Sending…"))
                } else if entry.state == .pending {
                    if entry.choices.contains(.deny) {
                        decisionButton(.deny, title: "Deny")
                    }
                    if entry.choices.contains(.once) {
                        decisionButton(.once, title: "Allow once")
                    }
                }
            }
        }
        .padding(12)
        .background(Palette.islandRaised, in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .overlay {
            RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius)
                .strokeBorder(Palette.hairline, lineWidth: 0.75)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localized("Hermes approval"))
    }

    private func decisionButton(_ choice: HermesNativeApprovalChoice, title: String) -> some View {
        Button(localized(title)) { onRespond(choice) }
            .buttonStyle(HermesApprovalButtonStyle())
            .disabled(!isLive || !HermesApprovalPresentation.canRespond(entry, choice: choice))
            .accessibilityIdentifier("hermes-approval-\(choice.rawValue)")
    }

    private func localized(_ key: String) -> String { L10n.string(key, language: language) }
}

/// A confirmed native receipt is distinct from a request that merely vanished.
struct HermesApprovalReceiptView: View {
    let entry: HermesNativeApprovalEntry
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    private var isConfirmed: Bool {
        if case .confirmed = entry.state { return true }
        return false
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            AgentLogoBadge(source: "hermes", size: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string(HermesApprovalPresentation.messageKey(entry), language: language))
                    .font(Typo.islandLabel(textSize))
                    .foregroundStyle(isConfirmed ? Palette.stateCompleted : Palette.textSecondary)
                Text(entry.command).font(Typo.islandCode(textSize))
                    .foregroundStyle(Palette.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Palette.islandRaised, in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .accessibilityElement(children: .combine)
    }
}

private struct HermesApprovalButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.islandControl)
            .foregroundStyle(isEnabled ? Palette.textPrimary : Palette.textTertiary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Palette.textPrimary.opacity(configuration.isPressed ? 0.15 : 0.08), in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.hairline, lineWidth: 0.75) }
            .contentShape(Capsule())
    }
}
