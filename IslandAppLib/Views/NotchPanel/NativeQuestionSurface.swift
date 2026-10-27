import SwiftUI
import IslandCore

/// Replaces the task list while the user edits a native question. The parent
/// owns navigation and sending; the coordinator owns every answer and page.
struct NativeQuestionSurface: View {
    let coordinator: CodexQuestionCoordinator
    let groupID: String
    var contextTitle: String? = nil
    var isLive = true
    var isKeyboardPrimary = false
    var height = NotchMetrics.panelTaskListMaxHeight
    let onSend: () -> Void
    let onOpenCodex: () -> Void
    let onBack: () -> Void

    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isComposing = false
    @State private var answerFocusRequestID: UUID?
    @State private var elapsedSnapshotNoticeIdentity: NativeQuestionPresentationSnapshot.Identity?

    private var entry: CodexQuestionEntry? { coordinator.entry(id: groupID) }
    private var readingIdentity: NativeQuestionEditorIdentity? {
        guard let entry, let question = entry.currentQuestion else { return nil }
        return NativeQuestionEditorIdentity(groupID: entry.id, question: question)
    }
    private enum ReadingAnchor: Hashable { case top }
    private var statusPresentation: NativeQuestionStatusPresentation { .init(entry: entry) }
    private var showsSnapshotNotice: Bool {
        let identity = statusPresentation.snapshotNoticeIdentity
        return identity != nil && identity == elapsedSnapshotNoticeIdentity
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 7)

            if let entry, entry.currentState == .answered, let question = entry.currentQuestion {
                // Confirmation replaces the editor so even a long, scrolled
                // question shows its receipt for the entire visible interval.
                NativeQuestionAnsweredReceipt(question: question, compact: false,
                                              sourceName: entry.group.islandSourceName)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 0)
                                .id(ReadingAnchor.top)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 9) {
                                if let entry, let question = entry.currentQuestion {
                                    questionContent(question, entry: entry)
                                } else if entry?.availability != .unsupported {
                                    Text(localized("This question is no longer available."))
                                        .font(Typo.islandBody(textSize))
                                        .foregroundStyle(Palette.textSecondary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .scrollIndicators(.visible)
                    .onChange(of: readingIdentity) { _, _ in
                        // The top anchor exists before and after paging. Reset
                        // only the reading position, never the editor's lifetime.
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { proxy.scrollTo(ReadingAnchor.top, anchor: .top) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Rectangle().fill(Palette.hairline).frame(height: 1)
                VStack(alignment: .leading, spacing: 7) {
                    statusNotice
                    footer
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        // This is the whole task area, including its header and footer. Only
        // the middle ScrollView yields height. Recovery guidance and actions
        // remain visible even when the current question is long.
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Palette.islandRaised)
        .clipShape(RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .overlay {
            RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius)
                .strokeBorder(Palette.hairline, lineWidth: increasedContrast ? 1 : 0.75)
        }
        .background {
            NativeQuestionKeyboardScope(
                enabled: isLive && isKeyboardPrimary,
                onSubmit: advanceOrSend
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localized("Codex question"))
        .onChange(of: groupID) { _, _ in isComposing = false; answerFocusRequestID = nil }
        .onChange(of: entry?.currentQuestion) { _, _ in isComposing = false; answerFocusRequestID = nil }
        .onChange(of: entry?.currentDraft?.mode) { _, mode in
            if mode != .text { isComposing = false; answerFocusRequestID = nil }
        }
        .onChange(of: isLive) { _, live in if !live { answerFocusRequestID = nil } }
        .onChange(of: isLocked) { _, locked in if locked { answerFocusRequestID = nil } }
        .onDisappear { answerFocusRequestID = nil }
        .task(id: statusPresentation.snapshotNoticeIdentity) {
            elapsedSnapshotNoticeIdentity = nil
            guard let identity = statusPresentation.snapshotNoticeIdentity else { return }
            do { try await Task.sleep(nanoseconds: 800_000_000) }
            catch { return }
            guard !Task.isCancelled, statusPresentation.snapshotNoticeIdentity == identity else { return }
            elapsedSnapshotNoticeIdentity = identity
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                answerFocusRequestID = nil
                onBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 23)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.textSecondary)
            .accessibilityLabel(localized("Back to sessions"))
            .help(localized("Back to sessions"))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    DotMatrixMark(color: entry?.currentState == .answered ? Palette.stateCompleted : Palette.stateWaiting,
                                  size: 12, motion: .still, pattern: .ring, intensity: 1)
                        .accessibilityHidden(true)
                    Text(questionPosition)
                        .font(Typo.islandLabel(textSize))
                        .foregroundStyle(entry?.currentState == .answered ? Palette.stateCompleted : Palette.stateWaiting)
                    Text("· \(entry?.group.islandSourceName ?? "Codex")")
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                }
                if let contextTitle, !contextTitle.isEmpty {
                    Text(contextTitle)
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                        .help(contextTitle)
                }
            }
            Spacer(minLength: 0)
            if let entry, entry.group.kind == .asynchronous, entry.group.questions.count > 1 {
                HStack(spacing: 2) {
                    Button {
                        answerFocusRequestID = nil
                        coordinator.setPage(groupID: groupID, index: entry.pageIndex - 1)
                    } label: {
                        Image(systemName: "chevron.left").frame(width: 23, height: 23)
                    }
                    .disabled(entry.pageIndex == 0 || isComposing || entry.currentState == .submitting)
                    .accessibilityLabel(localized("Previous question"))
                    Button {
                        answerFocusRequestID = nil
                        coordinator.setPage(groupID: groupID, index: entry.pageIndex + 1)
                    } label: {
                        Image(systemName: "chevron.right").frame(width: 23, height: 23)
                    }
                    .disabled(!hasNextPage || isComposing || entry.currentState == .submitting)
                    .accessibilityLabel(localized("Next question"))
                }
                .font(Typo.islandMeta(textSize))
                .buttonStyle(.plain)
                .foregroundStyle(Palette.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func questionContent(_ question: CodexNativeQuestion, entry: CodexQuestionEntry) -> some View {
        Text(question.prompt)
            .font(Typo.islandHeadline(textSize))
            .foregroundStyle(Palette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)

        if entry.availability != .unsupported, entry.group.unsupportedReason == nil {
            if question.allowsMultipleSelection {
                Text(localized("Select one or more"))
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textSecondary)
            }

            VStack(spacing: 5) {
                ForEach(question.options) { option in
                    optionRow(
                        title: option.label,
                        detail: option.detail,
                        selected: entry.currentDraft?.mode == .selection
                            && entry.currentDraft?.selectedOptionIDs.contains(option.id) == true,
                        multiple: question.allowsMultipleSelection,
                        disabled: isLocked
                    ) {
                        guard coordinator.entry(id: groupID)?.group.questions.first(where: { $0.id == question.id }) == question else { return }
                        answerFocusRequestID = nil
                        coordinator.selectOption(groupID: groupID, questionID: question.id, optionID: option.id)
                    }
                }
                if question.allowsFreeText, !question.options.isEmpty {
                    optionRow(
                        title: localized("Write your own reply"),
                        detail: nil,
                        selected: entry.currentDraft?.mode == .text,
                        multiple: false,
                        disabled: isLocked
                    ) {
                        guard isLive, !isLocked, !isComposing,
                              coordinator.entry(id: groupID)?.currentQuestion == question else { return }
                        coordinator.setAnswerMode(groupID: groupID, questionID: question.id, mode: .text)
                        answerFocusRequestID = UUID()
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(question.prompt)

            if question.allowsFreeText,
               entry.currentDraft?.mode == .text || question.options.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(localized("Your reply"))
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                    NativeQuestionTextEditor(
                        text: Binding(
                            get: { coordinator.entry(id: groupID)?.drafts[question.id]?.text ?? "" },
                            set: { text in
                                guard coordinator.entry(id: groupID)?.group.questions.first(where: { $0.id == question.id }) == question else { return }
                                coordinator.setAnswerMode(groupID: groupID, questionID: question.id, mode: .text)
                                coordinator.setText(groupID: groupID, questionID: question.id, text: text)
                            }
                        ),
                        focusRequestID: $answerFocusRequestID,
                        isEditable: isLive && !isLocked,
                        submissionEnabled: primaryEnabled,
                        shortcutEnabled: isLive && isKeyboardPrimary,
                        accessibilityLabel: localized("Your reply"),
                        accessibilityHelp: localized("Return adds a new line. Command Return continues or sends."),
                        onCompositionChange: { isComposing = $0 },
                        onSubmit: advanceOrSend
                    )
                    .id(NativeQuestionEditorIdentity(groupID: entry.id, question: question))
                    Text(localized("Return for a new line · ⌘Return to continue"))
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textTertiary)
                    if (entry.currentDraft?.text.utf8.count ?? 0) > CodexNativeQuestionLimits.maximumTextBytes {
                        Text(localized("Your reply is too long. Shorten it before sending."))
                            .font(Typo.islandMeta(textSize))
                            .foregroundStyle(Palette.stateFailed)
                    }
                }
            }
        }
    }

    private func optionRow(
        title: String,
        detail: String?,
        selected: Bool,
        multiple: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                QuestionSelectionMark(selected: selected, allowsMultipleSelection: multiple)
                    .frame(width: 15, height: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Typo.islandBody(textSize).weight(.medium)).foregroundStyle(Palette.textPrimary)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(Typo.islandMeta(textSize)).foregroundStyle(Palette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Palette.textPrimary.opacity(selected ? 0.075 : 0.02))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(selected ? Palette.textPrimary.opacity(0.5) : Palette.hairline, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
        .accessibilityHint(detail.flatMap { $0.isEmpty ? nil : $0 } ?? localized("Select this answer"))
        .accessibilityValue(localized(selected ? "Selected" : "Not selected"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button(localized("Continue in Codex")) {
                answerFocusRequestID = nil
                onOpenCodex()
            }
                .buttonStyle(NativeQuestionButtonStyle(primary: false))
                .accessibilityHint(localized("Opens this conversation in Codex without sending your draft."))
            Spacer(minLength: 0)
            if let entry, entry.group.kind == .blocking, entry.pageIndex > 0 {
                Button(localized("Back")) {
                    answerFocusRequestID = nil
                    coordinator.setPage(groupID: groupID, index: entry.pageIndex - 1)
                }
                .buttonStyle(NativeQuestionButtonStyle(primary: false))
                .disabled(isComposing || entry.currentState == .submitting)
            }
            if needsStatusCheck {
                Button(localized("Check status")) {
                    Task { await coordinator.refresh(groupID: groupID) }
                }
                .buttonStyle(NativeQuestionButtonStyle(primary: false))
                .disabled(entry?.availability == .disconnected)
            } else {
                Button(primaryTitle, action: advanceOrSend)
                    .buttonStyle(NativeQuestionButtonStyle(primary: true))
                    .disabled(!primaryEnabled || isComposing)
                    .help(primaryTitle + (isKeyboardPrimary ? " (⌘↩)" : ""))
            }
        }
    }

    @ViewBuilder
    private var statusNotice: some View {
        if let copy = noticeCopy {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    Text(localized(copy.title))
                        .font(Typo.islandLabel(textSize))
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if showsSnapshotNotice {
                        Spacer(minLength: 0)
                        Button(localized("Check status")) {
                            Task { await coordinator.refresh(groupID: groupID) }
                        }
                        .buttonStyle(NativeQuestionButtonStyle(primary: false))
                    }
                }
                Text(localized(copy.detail)).font(Typo.islandMeta(textSize)).foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
        }
    }

    private var questionPosition: String {
        guard let entry, entry.group.questions.count > 1 else { return localized("Question") }
        return L10n.format("Question %lld of %lld", language: language,
                           Int64(entry.pageIndex + 1), Int64(entry.group.questions.count))
    }

    private var hasNextPage: Bool {
        guard let entry else { return false }
        return entry.pageIndex + 1 < entry.group.questions.count
    }

    private var isBlockingNext: Bool { entry?.group.kind == .blocking && hasNextPage }

    private var isLocked: Bool {
        guard let state = entry?.currentState else { return true }
        switch state {
        case .editing: return false
        case .submitting, .awaitingConfirmation, .outcomeUnknown, .answered, .withdrawn: return true
        }
    }

    private var needsStatusCheck: Bool {
        statusPresentation.checksStatusInFooter
    }

    private var primaryEnabled: Bool {
        guard isLive, let entry, !isLocked else { return false }
        if isBlockingNext {
            guard let draft = entry.currentDraft else { return false }
            return draft.mode == .text
                ? !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && draft.text.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes
                : !draft.selectedOptionIDs.isEmpty
        }
        return coordinator.canSubmit(groupID: groupID)
    }

    private var primaryTitle: String {
        if entry?.currentState == .submitting { return localized("Sending…") }
        if entry?.currentState == .answered { return localized("Handled") }
        if entry?.currentState == .withdrawn { return localized("Unavailable") }
        if isBlockingNext { return localized("Next") }
        return localized(entry?.group.kind == .blocking ? "Send all answers" : "Send")
    }

    private var noticeCopy: (title: String, detail: String)? {
        guard let entry else { return nil }
        if entry.availability == .unsupported {
            return ("Please answer in Codex", "This question needs to be answered in Codex.")
        }
        switch entry.currentState {
        case .answered: return nil // The dedicated receipt replaces the editor.
        case .withdrawn: return ("This question is no longer available.", "Your draft is kept here. Continue in Codex.")
        case .submitting: return ("Sending…", "Waiting for confirmation for this question.")
        case .awaitingConfirmation, .outcomeUnknown:
            return ("Result not yet confirmed", "Your draft is kept. Check the result before sending again.")
        case .editing: break
        }
        switch entry.availability {
        case .ready: return nil
        case .writeNotVerified: return ("Please answer in Codex", "You can prepare a reply here. Continue in Codex to send it.")
        case .disconnected: return ("Connection lost", "Your draft is kept. Reconnect before sending.")
        case .waitingForSnapshot:
            return showsSnapshotNotice
                ? ("Checking this question…", "Your draft is kept while Codex confirms the current state.")
                : nil
        case .turnEnded: return ("This turn has ended", "Your draft is kept. Continue in Codex to answer.")
        case .unsupported: return ("Please answer in Codex", "This question needs to be answered in Codex.")
        }
    }

    private func advanceOrSend() {
        guard !isComposing, primaryEnabled, let entry else { return }
        answerFocusRequestID = nil
        if isBlockingNext {
            coordinator.setPage(groupID: groupID, index: entry.pageIndex + 1)
        } else {
            onSend()
        }
    }

    private func localized(_ key: String) -> String {
        L10n.string(key, language: language)
            .replacingOccurrences(of: "Codex", with: entry?.group.islandSourceName ?? "Codex")
    }
    private var increasedContrast: Bool { InterfaceContrastPolicy.usesIncreasedContrast(contrast) }
}

/// Native accepted state only. A retained draft is not evidence of which
/// answer Codex accepted, so the receipt intentionally displays no draft.
struct NativeQuestionAnsweredReceipt: View {
    let question: CodexNativeQuestion
    let compact: Bool
    var sourceName = "Codex"
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        HStack(alignment: compact ? .top : .center, spacing: compact ? 10 : 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: compact ? 20 : 30, weight: .medium))
                .foregroundStyle(Palette.stateCompleted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                Text(L10n.string("Answered", language: language))
                    .font(compact ? Typo.islandLabel(textSize) : Typo.islandHeadline(textSize))
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(question.prompt)
                    .font(compact ? Typo.islandMeta(textSize) : Typo.islandBody(textSize))
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(compact ? 2 : 3)
                if !compact {
                    Text(L10n.string("Codex has confirmed this answer.", language: language)
                        .replacingOccurrences(of: "Codex", with: sourceName))
                        .font(Typo.islandMeta(textSize))
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Local view lifetime only: native IDs remain the coordinator's identity.
/// A snapshot sequence change must not tear down an active IME composition.
struct NativeQuestionEditorIdentity: Equatable, Hashable {
    let groupID: String
    let questionID: String
    let prompt: String
    let allowsFreeText: Bool
    let allowsMultipleSelection: Bool
    let options: [Option]

    struct Option: Hashable {
        let id: String
        let value: String
        let label: String
        let detail: String?
    }

    init(groupID: String, question: CodexNativeQuestion) {
        self.groupID = groupID
        questionID = question.id
        prompt = question.prompt
        allowsFreeText = question.allowsFreeText
        allowsMultipleSelection = question.allowsMultipleSelection
        options = question.options.map { Option(id: $0.id, value: $0.value, label: $0.label, detail: $0.detail) }
    }
}

private struct NativeQuestionButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.islandControl)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .foregroundStyle(primary ? Palette.islandWell : Palette.textPrimary)
            .background(primary ? Palette.textPrimary : Palette.textPrimary.opacity(configuration.isPressed ? 0.08 : 0.025))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.hairline, lineWidth: 1) }
            .opacity(enabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
    }
}
