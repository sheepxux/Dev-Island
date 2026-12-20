import SwiftUI
import IslandCore

/// The words around "deny with a reason". A permission request asks what the
/// Agent should do instead; a plan asks what to change. Both go to the Agent
/// with the denial, and nowhere else.
enum DenialReasonPresentation {
    static func entryTitle(for kind: AgentActionRequest.Kind, agent: String,
                           language: DevIslandLanguage) -> String {
        switch kind {
        case .planReview:
            return L10n.string("Reject and say what to change…", language: language)
        case .permission, .question:
            return L10n.format("Deny and tell %@ why…", language: language, agent)
        }
    }

    static func fieldLabel(for kind: AgentActionRequest.Kind, agent: String,
                           language: DevIslandLanguage) -> String {
        switch kind {
        case .planReview:
            return L10n.format("Tell %@ what to change", language: language, agent)
        case .permission, .question:
            return L10n.format("Tell %@ what to do instead", language: language, agent)
        }
    }

    static func sendTitle(for kind: AgentActionRequest.Kind, language: DevIslandLanguage) -> String {
        switch kind {
        case .planReview:
            return L10n.string("Reject and send", language: language)
        case .permission, .question:
            return L10n.string("Deny and send", language: language)
        }
    }

    /// Untranslated help keys; the card localizes them with the shortcut.
    static func entryHelpKey(for kind: AgentActionRequest.Kind) -> String {
        kind == .planReview ? "Reject this plan and say what to change" : "Deny this request and say why"
    }

    static func sendHelpKey(for kind: AgentActionRequest.Kind) -> String {
        kind == .planReview ? "Send your feedback and reject this plan" : "Send your reason and deny this request"
    }

    /// The reason as it will be sent, or `nil` while it cannot be.
    static func reason(from draft: String) -> AgentDenialReason? {
        AgentDenialReason(draft)
    }

    static func isTooLong(_ draft: String) -> Bool {
        draft.count > AgentDenialReason.maximumCharacters
            || draft.utf8.count > AgentDenialReason.maximumUTF8Bytes
    }

    /// Why a draft with text in it cannot be sent, in words for the user.
    /// `nil` for an empty draft (nothing to explain) and for one that can go.
    static func problem(with draft: String, language: DevIslandLanguage) -> String? {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reason(from: draft) == nil else { return nil }
        if isTooLong(draft) {
            return L10n.string("Your reason is too long. Shorten it before sending.", language: language)
        }
        return L10n.string("Your reason has a character that cannot be sent. Remove it and try again.",
                           language: language)
    }
}

/// Reasons being written, kept by request while the card's row may be
/// rebuilt (scrolling, collapsing the panel) and dropped with the request.
struct DenialReasonDraftCache {
    private var drafts: [UUID: String] = [:]

    subscript(id: UUID) -> String? { drafts[id] }

    mutating func reconcile(_ requests: [AgentActionRequest]) {
        let live = Set(requests.lazy.filter { $0.kind != .question }.map(\.id))
        drafts = drafts.filter { live.contains($0.key) }
    }

    /// `nil` means the user is not writing one.
    mutating func save(_ draft: String?, for id: UUID) {
        drafts[id] = draft
    }

    /// Whether a reason is being written on a card other than `id`. While
    /// one is, Command-Return belongs to that editor, so no other card may
    /// bind it to Allow.
    func hasOpenDraft(otherThan id: UUID) -> Bool {
        drafts.keys.contains { $0 != id }
    }

    /// An editor that was opened and left empty is not worth keeping open
    /// across a closed panel, where it would go on holding the shortcuts.
    mutating func discardEmpty() {
        drafts = drafts.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// The editor that replaces a card's decision row while a reason is being
/// written: the reason, then Cancel and the one action that sends it.
struct DenialReasonComposer: View {
    let kind: AgentActionRequest.Kind
    let agent: String
    @Binding var draft: String
    @Binding var focusRequestID: UUID?
    let isLive: Bool
    var onCompositionChange: (Bool) -> Void = { _ in }
    let onCancel: () -> Void
    let onSend: (AgentDenialReason) -> Void

    @Environment(\.islandExpandedTextSize) private var textSize
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        let label = DenialReasonPresentation.fieldLabel(for: kind, agent: agent, language: language)
        let reason = DenialReasonPresentation.reason(from: draft)
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textSecondary)
            NativeQuestionTextEditor(
                text: $draft,
                focusRequestID: $focusRequestID,
                isEditable: isLive,
                // The focused editor sends for its own card, whichever card
                // owns the panel's other shortcuts.
                submissionEnabled: isLive && reason != nil,
                // Consume ⌘Return even when it cannot send, so it never falls
                // through to another session's request.
                shortcutEnabled: isLive,
                accessibilityLabel: label,
                accessibilityHelp: L10n.string("Return adds a new line. Command Return sends.", language: language),
                onCompositionChange: onCompositionChange,
                onSubmit: { if let reason { onSend(reason) } }
            )
            Text(L10n.string("Return for a new line · ⌘Return to send", language: language))
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textTertiary)
            if let problem = DenialReasonPresentation.problem(with: draft, language: language) {
                Text(problem)
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.stateFailed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        HStack(spacing: IslandPillMetrics.pairSpacing) {
            // Escape is not bound here: in the island it always and only
            // collapses the panel, and the draft is kept for when it reopens.
            Button(action: onCancel) {
                Text(L10n.string("Cancel", language: language))
            }
                .buttonStyle(IslandPillButtonStyle(role: .secondary, fillsWidth: true))
                .help(L10n.string("Go back without sending", language: language))

            // Writing a reason already chose to deny, so sending it is this
            // row's main action.
            Button { if let reason { onSend(reason) } } label: {
                HStack(spacing: 6) {
                    Text(DenialReasonPresentation.sendTitle(for: kind, language: language))
                    if isLive {
                        Text(verbatim: "⌘↩")
                            .font(Typo.islandNumeric)
                            .foregroundStyle(Palette.islandActionShortcut)
                            .accessibilityHidden(true)
                    }
                }
            }
                .buttonStyle(IslandPillButtonStyle(role: .primary, fillsWidth: true))
                .disabled(!isLive || reason == nil)
                .help(L10n.string(DenialReasonPresentation.sendHelpKey(for: kind), language: language) + " (⌘↩)")
                .accessibilityHint(L10n.string(DenialReasonPresentation.sendHelpKey(for: kind), language: language))
        }
    }
}

/// The quiet way into the composer, under a card's decision row. It reads
/// as an aside rather than a third choice of equal weight.
struct DenialReasonEntryButton: View {
    let title: String
    let shortcut: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 11, weight: .medium))
                    .accessibilityHidden(true)
                Text(title)
                if let shortcut {
                    Text(verbatim: shortcut)
                        .font(Typo.islandNumeric)
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(DenialReasonEntryButtonStyle())
    }
}

private struct DenialReasonEntryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        DenialReasonEntryButtonBody(configuration: configuration)
    }
}

private struct DenialReasonEntryButtonBody: View {
    let configuration: ButtonStyle.Configuration

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.islandExpandedTextSize) private var textSize
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(Typo.islandMeta(textSize))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(Motion.hoverHighlight, value: isHovering)
            .onHover { isHovering = isEnabled && $0 }
            .pointingHandCursor(enabled: isEnabled)
    }

    private var foreground: Color {
        guard isEnabled else { return Palette.textTertiary }
        return isHovering ? Palette.textPrimary : Palette.textSecondary
    }
}
