import SwiftUI
import IslandCore

/// No default choice or key equivalent. The callback carries exactly the
/// identity on screen; the parent still rechecks the native request before send.
struct OpenClawApprovalSurface: View {
    typealias Entry = OpenClawApprovalPresentationEntry
    let entry: Entry
    var contextTitle: String? = nil
    var isLive = true
    let onRespond: (OpenClawApprovalPresentationIdentity, Entry.Choice) -> Void
    let onOpenOpenClaw: () -> Void

    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize
    @State private var reachedDeadline: Date?

    var body: some View {
        // TimelineView may suspend scheduled updates for an occluded host.
        // A view-owned task commits expiry once, without a ticking UI, and is
        // canceled when this request changes or the panel stops being live.
        card(at: reachedDeadline == entry.expiresAt ? max(Date(), entry.expiresAt) : Date())
            .task(id: DeadlineClock(identity: entry.identity, deadline: entry.expiresAt,
                                    isPending: entry.state == .pending, isLive: isLive)) {
                await refreshAtDeadline()
            }
    }

    @MainActor
    private func refreshAtDeadline() async {
        guard isLive, entry.state == .pending,
              entry.expiresAt.timeIntervalSince1970.isFinite else { return }
        // Recheck wall time after waking, including a system clock correction.
        // Bound each sleep before converting a vendor date to nanoseconds.
        while !Task.isCancelled {
            let remaining = entry.expiresAt.timeIntervalSinceNow
            guard remaining > 0 else {
                reachedDeadline = entry.expiresAt
                return
            }
            do { try await Task.sleep(nanoseconds: UInt64(min(remaining, 86_400) * 1_000_000_000)) }
            catch { return }
        }
    }

    private struct DeadlineClock: Equatable {
        let identity: OpenClawApprovalPresentationIdentity
        let deadline: Date
        let isPending: Bool
        let isLive: Bool
    }

    private func card(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 9) {
                AgentLogoBadge(source: "openclaw", size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localized(OpenClawApprovalPresentation.headerKey(entry)))
                        .font(Typo.islandLabel(textSize)).foregroundStyle(Palette.stateWaiting)
                    if let contextTitle, !contextTitle.isEmpty {
                        Text(contextTitle).font(Typo.islandMeta(textSize))
                            .foregroundStyle(Palette.textSecondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

            ScrollView(.vertical) {
                requestContent
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
            .frame(minHeight: 74, maxHeight: 154)

            Text(localized(OpenClawApprovalPresentation.messageKey(entry, at: now)))
                .font(Typo.islandMeta(textSize)).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(localized("Open OpenClaw"), action: onOpenOpenClaw)
                    .buttonStyle(IslandQuietActionButtonStyle())
                    .disabled(!isLive)
                    .accessibilityIdentifier("openclaw-approval-open")
                Spacer(minLength: 0)
                if entry.state == .sending {
                    ProgressView().controlSize(.small).accessibilityLabel(localized("Sending…"))
                } else if OpenClawApprovalPresentation.displayedState(entry, at: now) == .pending {
                    if entry.offeredChoices.contains(.deny) { decisionButton(.deny, title: "Deny", at: now) }
                    if entry.offeredChoices.contains(.once) { decisionButton(.once, title: "Allow once", at: now) }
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
        .accessibilityLabel(localized(OpenClawApprovalPresentation.headerKey(entry)))
    }

    @ViewBuilder
    private var requestContent: some View {
        switch entry.content {
        case .execution(let execution):
            VStack(alignment: .leading, spacing: 8) {
                metadata("Execution host", value: execution.host, identifier: "host")
                metadata("Node", value: execution.nodeID, identifier: "node")
                metadata("Working directory", value: execution.cwd, identifier: "cwd")
                if let warning = execution.warningText, !warning.isEmpty {
                    Text(warning).font(Typo.islandBody(textSize)).foregroundStyle(Palette.stateWaiting)
                        .accessibilityIdentifier("openclaw-approval-warning")
                }
                Text(execution.command).font(Typo.islandCode(textSize))
                    .foregroundStyle(Palette.textPrimary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.notchBlack.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityIdentifier("openclaw-approval-command")
            }
        case .plugin(let plugin):
            VStack(alignment: .leading, spacing: 8) {
                Text(plugin.title).font(Typo.islandLabel(textSize)).foregroundStyle(Palette.textPrimary)
                    .accessibilityIdentifier("openclaw-approval-plugin-title")
                metadata("Severity", value: plugin.severity, identifier: "severity")
                metadata("Tool", value: plugin.toolName, identifier: "tool")
                Text(plugin.description).font(Typo.islandBody(textSize)).foregroundStyle(Palette.textPrimary)
                    .accessibilityIdentifier("openclaw-approval-plugin-description")
            }
        }
    }

    private func metadata(_ key: String, value: String?, identifier: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(localized(key)).font(Typo.islandMeta(textSize)).foregroundStyle(Palette.textSecondary)
                .frame(width: 92, alignment: .leading)
            Text(OpenClawApprovalPresentation.hasText(value) ? (value ?? "") : localized("Not provided by OpenClaw"))
                .font(Typo.islandCode(textSize)).foregroundStyle(Palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("openclaw-approval-\(identifier)")
        }
    }

    private func decisionButton(_ choice: Entry.Choice, title: String, at now: Date) -> some View {
        Button(localized(title)) {
            guard isLive, OpenClawApprovalPresentation.canRespond(entry, choice: choice, at: Date()) else { return }
            onRespond(entry.identity, choice)
        }
        .buttonStyle(OpenClawApprovalButtonStyle())
        .disabled(!isLive || !OpenClawApprovalPresentation.canRespond(entry, choice: choice, at: now))
        .accessibilityIdentifier("openclaw-approval-\(choice.rawValue)")
    }

    private func localized(_ key: String) -> String { L10n.string(key, language: language) }
}

struct OpenClawApprovalReceiptView: View {
    let entry: OpenClawApprovalPresentationEntry
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    private var isConfirmed: Bool {
        if case .confirmed = entry.state { return true }
        return false
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            AgentLogoBadge(source: "openclaw", size: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string(OpenClawApprovalPresentation.receiptTitleKey(entry), language: language))
                    .font(Typo.islandLabel(textSize))
                    .foregroundStyle(isConfirmed ? Palette.stateCompleted : Palette.textSecondary)
                Text(OpenClawApprovalPresentation.receiptSummary(entry)).font(Typo.islandCode(textSize))
                    .foregroundStyle(Palette.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Palette.islandRaised, in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .accessibilityElement(children: .combine)
    }
}

private struct OpenClawApprovalButtonStyle: ButtonStyle {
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
