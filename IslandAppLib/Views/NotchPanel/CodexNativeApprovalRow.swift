import SwiftUI
import IslandCore

struct CodexNativeApprovalRow: View {
    let entry: CodexNativeApproval
    let sessionTitle: String?
    var isKeyboardPrimary = false
    var canRespond = false
    var onDecision: ((CodexNativeApprovalDecision) -> Void)? = nil
    let onOpen: () -> Void
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 9) {
                AgentLogoBadge(source: "codex", size: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(Typo.islandLabel(textSize))
                        .foregroundStyle(entry.isCurrent ? Palette.stateWaiting : Palette.textSecondary)
                    Text(sessionTitle.flatMap { $0.isEmpty ? nil : $0 }
                         ?? "Codex · \(entry.conversationID.prefix(8))")
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                    Text(L10n.string(messageKey, language: language))
                        .font(Typo.islandBody(textSize))
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let details = entry.details {
                ScrollView(.vertical) {
                    detailContent(details)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.visible)
                .frame(minHeight: 74, maxHeight: 180)
                .accessibilityIdentifier("codex-approval-details")
            }
            HStack(spacing: 8) {
                if isKeyboardPrimary {
                    openButton.keyboardShortcut("o", modifiers: .command)
                } else {
                    openButton
                }
                Spacer(minLength: 0)
                if entry.decisionState == .submitting {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(L10n.string("Sending…", language: language))
                } else if entry.details != nil && entry.decisionState == .ready && onDecision != nil {
                    decisionButton(.deny, title: "Deny")
                    decisionButton(.allowOnce, title: "Allow once")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.islandRaised, in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .accessibilityElement(children: .contain)
    }

    private var messageKey: String {
        if entry.decisionState == .outcomeUnknown { return "Result not yet confirmed" }
        if entry.decisionState == .submitting { return "Sending…" }
        if !entry.isCurrent { return "Refreshing request status…" }
        return entry.details == nil ? "Review and respond to this request in Codex."
            : "Answer on the island: Allow once, or Deny."
    }

    @ViewBuilder
    private func detailContent(_ details: CodexNativeApprovalDetails) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch details {
            case .command(let command, let cwd, let reason):
                if let reason { detailText(reason) }
                detailText(L10n.string("Working directory", language: language) + ": " + cwd)
                codeText(command)
            case .fileChange(let cwd, let reason, let grantRoot, let changes):
                if let reason { detailText(reason) }
                detailText(L10n.string("Working directory", language: language) + ": " + cwd)
                if let grantRoot {
                    detailText((language.resolvedIdentifier == "zh-Hans" ? "请求访问目录：" : "Requested access directory: ") + grantRoot)
                }
                ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                    VStack(alignment: .leading, spacing: 4) {
                        let operation = language.resolvedIdentifier == "zh-Hans"
                            ? ["add": "新增", "delete": "删除", "update": "修改"][change.kind] ?? change.kind
                            : change.kind.capitalized
                        detailText(operation + ": " + change.path)
                        if let movePath = change.movePath { detailText("→ " + movePath) }
                        codeText(change.diff)
                    }
                }
            }
        }
    }

    private func detailText(_ value: String) -> some View {
        Text(value).font(Typo.islandBody(textSize)).foregroundStyle(Palette.textPrimary)
    }

    private func codeText(_ value: String) -> some View {
        Text(value).font(Typo.islandCode(textSize)).foregroundStyle(Palette.textPrimary)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.notchBlack.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
    }

    private func decisionButton(_ decision: CodexNativeApprovalDecision, title: String) -> some View {
        Button(L10n.string(title, language: language)) { onDecision?(decision) }
            .buttonStyle(IslandQuietActionButtonStyle())
            .disabled(!canRespond || !entry.isCurrent)
            .accessibilityIdentifier(decision == .allowOnce ? "codex-approval-once" : "codex-approval-deny")
    }

    private var title: String {
        switch entry.kind {
        case .command: return L10n.string("Command approval", language: language)
        case .fileChange: return L10n.string("File change approval", language: language)
        case .permissions: return L10n.string("Permissions request", language: language)
        case .connector: return L10n.string("Connector request", language: language)
        }
    }

    private var openButton: some View {
        Button(action: onOpen) {
            Label(L10n.string("Review in Codex", language: language), systemImage: "arrow.up.forward")
        }
        .buttonStyle(IslandQuietActionButtonStyle())
        .accessibilityHint(L10n.string("Opens the conversation that owns this request.", language: language))
    }
}

/// Reprojection of the same request cannot repeatedly open the island.
/// Request fingerprints survive owner/socket reconnects. At the bound, new
/// requests remain visible but stop causing automatic window expansion.
struct CodexNativeApprovalAttentionTracker {
    private var observed: Set<String> = []

    mutating func consume(_ entries: [CodexNativeApproval]) -> TaskIdentity? {
        guard observed.count < 4_096 else { return nil }
        let current = entries.filter { $0.isCurrent && !observed.contains($0.requestFingerprint) }
        let first = current.first
        observed.formUnion(current.prefix(4_096 - observed.count).map(\.requestFingerprint))
        return first?.taskIdentity
    }
}
