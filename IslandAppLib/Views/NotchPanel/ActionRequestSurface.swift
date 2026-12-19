import SwiftUI
import IslandCore

/// Focused decision surface that replaces the blocked session's ordinary row
/// while a response is required. It stays separate from `TaskCard` so SwiftUI
/// never nests Allow / Deny buttons inside the row's jump-back button.
struct ActionRequestSurface: View {
    let request: AgentActionRequest
    /// Session title carried by the matching live task. Keeping it inside the
    /// decision surface avoids repeating a full clickable TaskCard above the
    /// request while preserving enough context for a safe decision.
    var contextTitle: String? = nil
    var additionalQueuedCount: Int = 0
    /// Deterministic override for previews/tests. Production uses a tiny clock
    /// inside the request header, leaving the form and decision surface stable.
    var now: Date? = nil
    var isLive: Bool = true
    /// The oldest unresolved request alone owns key equivalents. This keeps
    /// shortcuts deterministic when several Agent sessions need attention.
    var isKeyboardPrimary: Bool = false
    let onDecision: (AgentActionDecision) -> Void
    /// Allow, accepting the request's own suggested rule.
    var onAcceptSuggestedRule: (AgentPermissionRule) -> Void = { _ in }
    var onAnswer: ([AgentQuestionAnswer]) -> Void = { _ in }
    var onDeferToAgent: () -> Void = {}
    var onQuestionDraftChange: (QuestionAnswerDraft) -> Void = { _ in }
    /// Deny, or reject the plan, with the user's reason for the Agent.
    var onDenyWithReason: (AgentDenialReason) -> Void = { _ in }
    var onDenialDraftChange: (String?) -> Void = { _ in }
    /// Brings the Agent's app forward at this session (contract v7.2.88);
    /// `nil` while the island has no session row to go to.
    var onOpenSession: (() -> Void)? = nil
    private let initialQuestionDraft: QuestionAnswerDraft?

    @State private var questionDraft: QuestionAnswerDraft
    @State private var questionPageOpacity = 1.0
    @State private var isComposingAnswer = false
    @State private var answerFocusRequestID: UUID?
    @State private var planRenderingState = PlanMarkdownRenderingOperationState()
    /// The reason being written; `nil` while the decision row shows.
    @State private var denialDraft: String?
    @State private var denialFocusRequestID: UUID?
    @State private var isComposingDenial = false
    /// How tall the reading area may be so that the whole card, decisions
    /// included, fits the session list. Everything else on the card is
    /// measured and the reading area gets what is left.
    @State private var readingCap = ActionRequestReadingMetrics.maximumHeight

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.islandExpandedTextSize) private var textSize
    @Environment(\.islandPanelListMaxHeight) private var listMaxHeight
    @Environment(\.devIslandLanguage) private var language

    init(
        request: AgentActionRequest,
        contextTitle: String? = nil,
        additionalQueuedCount: Int = 0,
        now: Date? = nil,
        isLive: Bool = true,
        isKeyboardPrimary: Bool = false,
        initialPlanDocument: PlanMarkdownDocument? = nil,
        initialQuestionDraft: QuestionAnswerDraft? = nil,
        initialDenialDraft: String? = nil,
        onDecision: @escaping (AgentActionDecision) -> Void,
        onAcceptSuggestedRule: @escaping (AgentPermissionRule) -> Void = { _ in },
        onAnswer: @escaping ([AgentQuestionAnswer]) -> Void = { _ in },
        onDeferToAgent: @escaping () -> Void = {},
        onQuestionDraftChange: @escaping (QuestionAnswerDraft) -> Void = { _ in },
        onDenyWithReason: @escaping (AgentDenialReason) -> Void = { _ in },
        onDenialDraftChange: @escaping (String?) -> Void = { _ in },
        onOpenSession: (() -> Void)? = nil
    ) {
        self.request = request
        self.contextTitle = contextTitle
        self.additionalQueuedCount = additionalQueuedCount
        self.now = now
        self.isLive = isLive
        self.isKeyboardPrimary = isKeyboardPrimary
        self.onDecision = onDecision
        self.onAcceptSuggestedRule = onAcceptSuggestedRule
        self.onAnswer = onAnswer
        self.onDeferToAgent = onDeferToAgent
        self.onQuestionDraftChange = onQuestionDraftChange
        self.onDenyWithReason = onDenyWithReason
        self.onDenialDraftChange = onDenialDraftChange
        self.onOpenSession = onOpenSession
        self.initialQuestionDraft = initialQuestionDraft
        _denialDraft = State(initialValue: request.kind == .question ? nil : initialDenialDraft)
        _questionDraft = State(
            initialValue: QuestionAnswerDraft(questions: request.questions, restoring: initialQuestionDraft)
        )
        _planRenderingState = State(
            initialValue: PlanMarkdownRenderingOperationState(
                requestID: initialPlanDocument == nil ? nil : request.id,
                document: initialPlanDocument
            )
        )
    }

    var body: some View {
        let card = RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            header
                .opacity(request.kind == .question ? questionPageOpacity : 1)

            switch request.kind {
            case .permission:
                permissionContent
            case .question:
                questionContent
                    .opacity(questionPageOpacity)
            case .planReview:
                planReviewContent
            }
        }
        .padding(.horizontal, TaskCardMetrics.horizontalPadding)
        .padding(.top, 11)
        .padding(.bottom, 12)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ActionRequestLayoutKey.self,
                    value: ActionRequestLayout(card: proxy.size.height, reader: 0)
                )
            }
        }
        .onPreferenceChange(ActionRequestLayoutKey.self) { layout in
            let cap = ActionRequestReadingMetrics.cap(for: layout, listHeight: listMaxHeight)
            if abs(cap - readingCap) > 0.5 { readingCap = cap }
        }
        // The one thing in the panel that asks for something is raised off
        // it: a lighter step plus a ring, since shadows vanish on black.
        .background { card.fill(Palette.islandRaised) }
        .overlay {
            card.strokeBorder(
                Palette.hairline,
                lineWidth: InterfaceContrastPolicy.borderWidth(
                    increased: usesIncreasedContrast,
                    standard: 0.75
                )
            )
        }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilitySortPriority(isKeyboardPrimary ? 100 : 0)
        .onChange(of: request.id) { _, _ in
            answerFocusRequestID = nil
            denialDraft = nil
            denialFocusRequestID = nil
            isComposingDenial = false
            questionDraft = QuestionAnswerDraft(questions: request.questions, restoring: initialQuestionDraft)
            questionPageOpacity = 1
            isComposingAnswer = false
            planRenderingState.invalidate()
        }
        .onChange(of: request.questions) { _, questions in
            answerFocusRequestID = nil
            questionDraft = QuestionAnswerDraft(questions: questions, restoring: questionDraft)
            questionPageOpacity = 1
            isComposingAnswer = false
        }
        .onChange(of: questionDraft) { _, draft in
            guard request.kind == .question, draft.questions == request.questions else { return }
            onQuestionDraftChange(draft)
        }
        .onChange(of: currentQuestion) { _, _ in
            isComposingAnswer = false
            answerFocusRequestID = nil
        }
        .onChange(of: isLive) { _, live in
            if !live {
                answerFocusRequestID = nil
                denialFocusRequestID = nil
                // An editor opened and left empty closes with the panel.
                if denialDraft?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                    denialDraft = nil
                }
            }
        }
        .onChange(of: denialDraft) { _, draft in
            guard request.kind != .question else { return }
            onDenialDraftChange(draft)
        }
        .task(id: request.id) { await renderPlanIfNeeded() }
        .onDisappear {
            answerFocusRequestID = nil
            denialFocusRequestID = nil
            planRenderingState.invalidate()
            // Switching to a Codex form destroys this list row. Flush any
            // selection made in the same render cycle to its stable owner.
            if request.kind == .question, questionDraft.questions == request.questions {
                onQuestionDraftChange(questionDraft)
            }
        }
    }

    @ViewBuilder
    private var planReviewContent: some View {
        if request.planReview != nil {
            ActionRequestReadingArea(maximumHeight: readingCap) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(request.title)
                            .font(Typo.islandHeadline(textSize))
                            .foregroundStyle(Palette.textPrimary)

                        Text(request.message)
                            .font(Typo.islandBody(textSize))
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 11)
                    .padding(.top, 10)
                    if let document = planRenderingState.document {
                        if document.blocks.isEmpty {
                            Text(L10n.string(
                                "This plan cannot be rendered safely.",
                                language: language
                            ))
                                .font(Typo.islandMeta(textSize))
                                .foregroundStyle(Palette.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 10)
                        } else {
                            PlanMarkdownView(document: document)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 10)
                        }
                    } else {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.mini)
                                .accessibilityHidden(true)
                            Text(L10n.string("Preparing plan…", language: language))
                                .font(Typo.islandMeta(textSize))
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(
                            L10n.string("Preparing Claude Code plan", language: language)
                        )
                    }
                }
            }
            .modifier(IslandWell(increasedContrast: usesIncreasedContrast))
            .accessibilityLabel(
                L10n.string("Claude Code plan", language: language)
            )

            queuedLabel

            if denialDraft != nil {
                denialComposer
            } else {
                HStack(spacing: 7) {
                    Button(L10n.string("Continue in Claude", language: language)) {
                        onDeferToAgent()
                    }
                        .buttonStyle(IslandPillButtonStyle(role: .secondary))
                        .help(actionHelp(
                            "Continue reviewing this plan in Claude Code",
                            shortcut: "⌃T"
                        ))
                        .accessibilityLabel(
                            L10n.string("Continue plan review in Claude Code", language: language)
                        )
                        .accessibilityHint(
                            L10n.string(
                                "Returns this review to Claude Code without deciding it here",
                                language: language
                            )
                        )
                        .actionRequestKeyboardShortcut(
                            "t",
                            modifiers: [.control],
                            enabled: isKeyboardPrimary
                        )

                    Spacer(minLength: 5)

                    Button { onDecision(.deny) } label: {
                        ActionDecisionLabel(
                            title: L10n.string("Reject", language: language),
                            shortcut: isKeyboardPrimary ? "⌃N" : nil
                        )
                    }
                        .buttonStyle(IslandPillButtonStyle(role: .secondary))
                        .disabled(!isPlanDecisionReady)
                        .help(actionHelp("Reject this plan", shortcut: "⌃N"))
                        .accessibilityHint(
                            L10n.string(
                                "Rejects this plan and lets Claude Code continue",
                                language: language
                            )
                        )
                        .actionRequestKeyboardShortcut(
                            "n",
                            modifiers: [.control],
                            enabled: isKeyboardPrimary && isPlanDecisionReady
                        )

                    Button { onDecision(.allow) } label: {
                        ActionDecisionLabel(
                            title: L10n.string("Approve plan", language: language),
                            shortcut: isKeyboardPrimary ? "⌃Y" : nil,
                            isPrimary: true
                        )
                    }
                        .buttonStyle(IslandPillButtonStyle(role: .primary))
                        .disabled(!isPlanDecisionReady)
                        .help(actionHelp(
                            "Approve this plan and let Claude Code continue",
                            shortcut: "⌃Y"
                        ))
                        .accessibilityHint(
                            L10n.string(
                                "Approves this plan and lets Claude Code continue",
                                language: language
                            )
                        )
                        .actionRequestKeyboardShortcut(
                            "y",
                            modifiers: [.control],
                            enabled: isKeyboardPrimary && isPlanDecisionReady
                        )
                }

                denialEntry(enabled: isPlanDecisionReady)
            }
        } else {
            Text(L10n.string("This plan cannot be rendered safely.", language: language))
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textSecondary)
            Button(L10n.string("Continue in Claude", language: language)) {
                onDeferToAgent()
            }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .help(actionHelp(
                    "Continue reviewing this plan in Claude Code",
                    shortcut: "⌃T"
                ))
                .accessibilityLabel(
                    L10n.string("Continue plan review in Claude Code", language: language)
                )
                .accessibilityHint(
                    L10n.string(
                        "Returns this review to Claude Code because it cannot be rendered safely here",
                        language: language
                    )
                )
                .actionRequestKeyboardShortcut(
                    "t",
                    modifiers: [.control],
                    enabled: isKeyboardPrimary
                )
        }
    }

    @MainActor
    private func renderPlanIfNeeded() async {
        guard let markdown = request.planReview?.markdown else {
            planRenderingState.invalidate()
            return
        }

        let requestID = request.id
        let operationID = planRenderingState.begin(requestID: requestID)
        let document = await PlanMarkdownRenderingExecutor.render(markdown)
        guard !Task.isCancelled else { return }
        planRenderingState.accept(
            document,
            requestID: requestID,
            operationID: operationID
        )
    }

    private var isPlanDecisionReady: Bool {
        planRenderingState.document?.isReadyForDecision == true
    }

    @ViewBuilder
    private var permissionContent: some View {
        ActionRequestReadingArea(maximumHeight: readingCap) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(request.title)
                        .font(Typo.islandHeadline(textSize))
                        .foregroundStyle(Palette.textPrimary)

                    Text(request.message)
                        .font(Typo.islandBody(textSize))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // A file edit shows what would change; anything else shows
                // the command being approved, at full strength rather than as
                // muted decoration.
                if let change = request.fileChange {
                    FileChangePreview(change: change, increasedContrast: usesIncreasedContrast)
                } else if let detail = request.detail, !detail.isEmpty {
                    Text(detail)
                        .font(Typo.islandCode(textSize))
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .modifier(IslandWell(increasedContrast: usesIncreasedContrast))
                }
            }
        }

        queuedLabel

        if denialDraft != nil {
            denialComposer
        } else {
            permissionDecisions
            denialEntry(enabled: true)
        }
    }

    @ViewBuilder
    private var permissionDecisions: some View {
        if let rule = request.suggestedAllowRule {
            suggestedRuleAction(rule)
        }

        HStack(spacing: IslandPillMetrics.pairSpacing) {
            Button { onDecision(.deny) } label: {
                ActionDecisionLabel(
                    title: L10n.string("Deny", language: language),
                    shortcut: isKeyboardPrimary ? "⌃N" : nil
                )
            }
                .buttonStyle(IslandPillButtonStyle(role: .secondary, fillsWidth: true))
                .help(actionHelp("Deny this request", shortcut: "⌃N"))
                .accessibilityHint(
                    L10n.string("Denies this permission request", language: language)
                )
                .actionRequestKeyboardShortcut(
                    "n",
                    modifiers: [.control],
                    enabled: isKeyboardPrimary
                )

            Button { onDecision(.allow) } label: {
                ActionDecisionLabel(
                    title: L10n.string("Allow once", language: language),
                    shortcut: isKeyboardPrimary ? "⌃Y" : nil,
                    isPrimary: true
                )
            }
                .buttonStyle(IslandPillButtonStyle(role: .primary, fillsWidth: true))
                .help(actionHelp("Allow this request once", shortcut: "⌃Y"))
                .accessibilityHint(
                    L10n.string(
                        "Allows this permission for this request only",
                        language: language
                    )
                )
                .actionRequestKeyboardShortcut(
                    "y",
                    modifiers: [.control],
                    enabled: isKeyboardPrimary
                )
        }
        // The two keys are Dev Island's, from any app, for exactly as long
        // as these two buttons are on screen on the card that owns the
        // panel's keys. The modifiers above cover the case where the
        // system-wide keys are switched off and the panel has the keyboard.
        .modifier(DecisionKeyClaim(id: .action(request.id), isActive: isKeyboardPrimary && isLive))
    }

    /// The aside under a decision row that opens the reason editor.
    private func denialEntry(enabled: Bool) -> some View {
        DenialReasonEntryButton(
            title: DenialReasonPresentation.entryTitle(for: request.kind, agent: agentName, language: language),
            shortcut: isKeyboardPrimary ? "⌃R" : nil
        ) {
            guard isLive else { return }
            denialDraft = ""
            denialFocusRequestID = UUID()
        }
            .disabled(!isLive || !enabled)
            .help(actionHelp(DenialReasonPresentation.entryHelpKey(for: request.kind), shortcut: "⌃R"))
            // Control-R, for "reason": the panel's keys share one modifier,
            // as Vibe Island's do. It is bound only while the decision row
            // is showing, so never while a reason is being typed.
            .actionRequestKeyboardShortcut(
                "r",
                modifiers: [.control],
                enabled: isKeyboardPrimary && isLive && enabled
            )
    }

    private var denialComposer: some View {
        DenialReasonComposer(
            kind: request.kind,
            agent: agentName,
            draft: Binding(
                get: { denialDraft ?? "" },
                set: { if isLive { denialDraft = $0 } }
            ),
            focusRequestID: $denialFocusRequestID,
            isLive: isLive,
            onCompositionChange: { isComposingDenial = $0 },
            onCancel: {
                denialFocusRequestID = nil
                denialDraft = nil
            },
            onSend: { reason in
                guard isLive, !isComposingDenial else { return }
                denialFocusRequestID = nil
                onDenyWithReason(reason)
            }
        )
    }

    /// Allow this and every later request the rule matches. The rule and
    /// where it is saved are printed beside the action, because the choice
    /// outlives this request and the card is the only place it is shown.
    private func suggestedRuleAction(_ rule: AgentPermissionRule) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { onAcceptSuggestedRule(rule) } label: {
                ActionDecisionLabel(
                    title: L10n.string("Always allow", language: language),
                    shortcut: isKeyboardPrimary ? "⌃A" : nil
                )
            }
                .buttonStyle(IslandPillButtonStyle(role: .secondary, fillsWidth: true))
                .help(actionHelp("Allow this and later matching requests", shortcut: "⌃A"))
                .accessibilityLabel(SuggestedRulePresentation.accessibilityLabel(rule, language: language))
                .accessibilityHint(L10n.string("Allow this and later matching requests", language: language))
                .actionRequestKeyboardShortcut(
                    "a",
                    modifiers: [.control],
                    enabled: isKeyboardPrimary
                )

            // The rule is shown whole, never shortened; a long one scrolls
            // in place so it cannot push the decisions out of the list.
            ActionRequestReadingArea(
                maximumHeight: ActionRequestReadingMetrics.captionMaximumHeight,
                countsTowardReadingCap: false
            ) {
                Text(SuggestedRulePresentation.caption(rule, language: language))
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var questionContent: some View {
        if let question = currentQuestion {
            ActionRequestReadingArea(identity: question.id, maximumHeight: readingCap) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        // Amber already marks the card once, in its header.
                        Text(question.header)
                            .font(Typo.islandLabel(textSize))
                            .foregroundStyle(Palette.textSecondary)

                        Text(question.question)
                            .font(Typo.islandHeadline(textSize))
                            .foregroundStyle(Palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        if question.allowsMultipleSelection {
                            Text(L10n.string("Select one or more", language: language))
                                .font(Typo.islandMeta(textSize))
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }

                    VStack(spacing: 5) {
                        ForEach(question.options) { option in
                            Button {
                                toggle(option: option, in: question)
                            } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    QuestionSelectionMark(
                                        selected: isSelected(option, in: question),
                                        allowsMultipleSelection: question.allowsMultipleSelection
                                    )
                                    .frame(width: 15, height: 16)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.label)
                                            .font(Typo.islandBody(textSize).weight(.medium))
                                            .foregroundStyle(Palette.textPrimary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        if let description = option.description {
                                            Text(description)
                                                .font(Typo.islandMeta(textSize))
                                                .foregroundStyle(Palette.textSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(QuestionOptionButtonStyle(
                                isSelected: isSelected(option, in: question)
                            ))
                            .disabled(!isLive || isComposingAnswer)
                            .accessibilityLabel(option.label)
                            .accessibilityValue(
                                L10n.string(
                                    isSelected(option, in: question) ? "Selected" : "Not selected",
                                    language: language
                                )
                            )
                            .accessibilityHint(
                                option.description
                                    ?? L10n.string("Select this answer", language: language)
                            )
                            .accessibilitySelected(isSelected(option, in: question))
                        }

                        Button {
                            guard isLive, !isComposingAnswer, currentQuestion == question else { return }
                            questionDraft.useFreeText(in: question)
                            answerFocusRequestID = UUID()
                        } label: {
                            HStack(alignment: .top, spacing: 9) {
                                QuestionSelectionMark(
                                    selected: questionDraft.isFreeText(for: question),
                                    allowsMultipleSelection: false
                                )
                                .frame(width: 15, height: 16)
                                Text(L10n.string("Write your own reply", language: language))
                                    .font(Typo.islandBody(textSize).weight(.medium))
                                    .foregroundStyle(Palette.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(QuestionOptionButtonStyle(
                            isSelected: questionDraft.isFreeText(for: question)
                        ))
                        .disabled(!isLive || isComposingAnswer)
                        .accessibilityValue(L10n.string(
                            questionDraft.isFreeText(for: question) ? "Selected" : "Not selected",
                            language: language
                        ))
                        .accessibilitySelected(questionDraft.isFreeText(for: question))
                    }

                    if questionDraft.isFreeText(for: question) {
                        freeTextAnswer(for: question)
                    }
                }
            }

            queuedLabel

            HStack(spacing: 7) {
                Button(L10n.string("Continue in Claude", language: language)) {
                    onDeferToAgent()
                }
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                    .disabled(!isLive || isComposingAnswer)
                    .help(
                        questionDraft.isFreeText(for: question)
                            ? L10n.string("Continue answering this question in Claude Code", language: language)
                            : actionHelp("Continue answering this question in Claude Code", shortcut: "⌃T")
                    )
                    .accessibilityLabel(
                        L10n.string("Continue answering in Claude Code", language: language)
                    )
                    .accessibilityHint(
                        L10n.string(
                            "Returns this question to Claude Code without answering it here",
                            language: language
                        )
                    )
                    // Not while the answer is being typed: in a text editor
                    // Control-T is an editing key (it swaps two characters),
                    // and handing the question back would drop the draft.
                    .actionRequestKeyboardShortcut(
                        "t",
                        modifiers: [.control],
                        enabled: isKeyboardPrimary && !questionDraft.isFreeText(for: question)
                    )

                Spacer(minLength: 5)

                if questionDraft.currentIndex > 0 {
                    Button(L10n.string("Back", language: language)) {
                        goBackOneQuestion()
                    }
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                    .disabled(!isLive || isComposingAnswer)
                    .accessibilityHint(
                        L10n.string("Returns to the previous question", language: language)
                    )
                }

                Button {
                    advanceOrSubmit()
                } label: {
                    ActionDecisionLabel(
                        title: L10n.string(
                            isLastQuestion ? "Submit" : "Next",
                            language: language
                        ),
                        shortcut: isKeyboardPrimary ? questionSubmitKey(for: question) : nil,
                        isPrimary: true
                    )
                }
                .buttonStyle(IslandPillButtonStyle(role: .primary))
                .disabled(!isLive || isComposingAnswer || !questionDraft.hasAnswer(for: question))
                .help(actionHelp(
                    isLastQuestion ? "Submit answers" : "Next question",
                    shortcut: questionSubmitKey(for: question)
                ))
                .accessibilityHint(
                    L10n.string(
                        isLastQuestion
                            ? "Submits all answers to Claude Code"
                            : "Moves to the next question",
                        language: language
                    )
                )
                .actionRequestKeyboardShortcut(
                    .return,
                    modifiers: [.control],
                    enabled: isKeyboardPrimary && !questionDraft.isFreeText(for: question)
                )
            }
        } else {
            Text(L10n.string(
                "This question cannot be rendered safely.",
                language: language
            ))
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textSecondary)
            Button(L10n.string("Continue in Claude", language: language)) {
                onDeferToAgent()
            }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .help(actionHelp(
                    "Continue answering this question in Claude Code",
                    shortcut: "⌃T"
                ))
                .accessibilityLabel(
                    L10n.string("Continue answering in Claude Code", language: language)
                )
                .accessibilityHint(
                    L10n.string(
                        "Returns this question to Claude Code because it cannot be rendered safely here",
                        language: language
                    )
                )
                .actionRequestKeyboardShortcut(
                    "t",
                    modifiers: [.control],
                    enabled: isKeyboardPrimary
                )
        }
    }

    @ViewBuilder
    private var queuedLabel: some View {
        if additionalQueuedCount > 0 {
            Text(L10n.format(
                "+%lld queued",
                language: language,
                Int64(additionalQueuedCount)
            ))
                .font(Typo.islandNumeric)
                .foregroundStyle(Palette.textTertiary)
                .monospacedDigit()
                .accessibilityLabel(
                    L10n.format(
                        "%lld more requests queued for this session",
                        language: language,
                        Int64(additionalQueuedCount)
                    )
                )
        }
    }

    @ViewBuilder
    private var header: some View {
        if let now {
            header(at: now)
        } else {
            TimelineView(
                .animation(minimumInterval: 1.0, paused: !isLive)
            ) { context in
                header(at: context.date)
            }
        }
    }

    private func header(at referenceDate: Date) -> some View {
        let expiresIn = PanelClockPresentation.requestCountdown(
            expiresAt: request.expiresAt,
            at: referenceDate
        )
        // The session title keeps a line of its own, so two sessions of the
        // same Agent stay distinguishable however long the title is.
        return HStack(spacing: 11) {
            AgentStatusTile(
                source: request.source,
                status: .waiting,
                isLive: isLive,
                ringColor: Palette.islandRaised
            )
            VStack(alignment: .leading, spacing: 2) {
                headerLine(expiresIn: expiresIn)
                Text(sessionContext)
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .help(sessionContext)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            L10n.format(
                "%@, %@, expires in %@",
                language: language,
                headerLabel,
                agentAndSession,
                expiresIn
            )
        )
        .accessibilityAction(named: L10n.string("Go to session", language: language), ifPresent: onOpenSession)
    }

    private var accessibilityLabel: String {
        L10n.format(
            "%@ for %@",
            language: language,
            headerLabel,
            agentAndSession
        )
    }

    private var usesIncreasedContrast: Bool {
        InterfaceContrastPolicy.usesIncreasedContrast(accessibilityContrast)
    }

    private var accessibilityHint: String {
        guard isKeyboardPrimary else {
            return L10n.string(
                "Use Tab to move through this request. Keyboard shortcuts are reserved for the oldest pending request.",
                language: language
            )
        }

        let key: String
        switch request.kind {
        case .permission:
            key = "Oldest pending request. Control Y allows once and Control N denies. Escape only closes Dev Island."
        case .planReview:
            key = "Oldest pending request. Control Y approves, Control N rejects, and Control T continues in Claude Code. Escape only closes Dev Island."
        case .question:
            key = "Oldest pending request. Control Return advances or submits after an answer is ready, and Control T continues in Claude Code. While you type an answer, Command Return continues instead. Escape only closes Dev Island."
        }
        return L10n.string(key, language: language)
    }

    private func headerLine(expiresIn: String) -> some View {
        HStack(spacing: 6) {
            Text(headerLabel)
                .font(Typo.islandLabel(textSize))
                .foregroundStyle(Palette.stateWaiting)
                .fixedSize()

            Text(verbatim: "·")
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textTertiary)

            Text(agentName)
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            Text(expiresIn)
                .font(Typo.islandNumeric)
                .foregroundStyle(Palette.textTertiary)
                .monospacedDigit()
                .fixedSize()
                .accessibilityLabel(
                    L10n.format("Expires in %@", language: language, expiresIn)
                )

            if let onOpenSession {
                // As in Vibe Island, the way to the session sits beside the
                // time left: the same jump as the session row, into the
                // Agent's own app or terminal tab.
                Button(action: onOpenSession) {
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(IslandQuietActionButtonStyle(compact: true))
                // Drawn at full size but laid out no taller than the text
                // beside it, so the card does not move when it appears.
                .padding(.vertical, -IslandQuietActionMetrics.compactLineOverhang)
                .help(L10n.string("Go to session", language: language))
            }
        }
    }

    /// The key printed on Next and Submit. While an answer is being typed
    /// the key is the editor's own Command-Return; otherwise it is the
    /// panel's Control-Return.
    private func questionSubmitKey(for question: AgentQuestion) -> String {
        questionDraft.isFreeText(for: question) ? "⌘↩" : "⌃↩"
    }

    private func actionHelp(_ message: String, shortcut: String) -> String {
        let localizedMessage = L10n.string(message, language: language)
        return isKeyboardPrimary ? "\(localizedMessage) (\(shortcut))" : localizedMessage
    }

    private var headerLabel: String {
        switch request.kind {
        case .permission:
            return L10n.string("Approval", language: language)
        case .planReview:
            return L10n.string("Plan review", language: language)
        case .question:
            guard request.questions.count > 1 else {
                return L10n.string("Question", language: language)
            }
            return L10n.format(
                "Question %lld of %lld",
                language: language,
                Int64(min(questionDraft.currentIndex + 1, request.questions.count)),
                Int64(request.questions.count)
            )
        }
    }

    private var currentQuestion: AgentQuestion? {
        questionDraft.currentQuestion
    }

    private var isLastQuestion: Bool {
        questionDraft.isLastQuestion
    }

    private func freeTextAnswer(for question: AgentQuestion) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.string("Your reply", language: language))
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textSecondary)
            NativeQuestionTextEditor(
                text: Binding(
                    get: { questionDraft.text(for: question) },
                    set: {
                        guard isLive, currentQuestion == question else { return }
                        questionDraft.setText($0, in: question)
                    }
                ),
                focusRequestID: $answerFocusRequestID,
                isEditable: isLive,
                // The focused editor continues or sends for its own card,
                // whichever card owns the panel's other shortcuts. The panel
                // unbinds those while this editor is open, because SwiftUI
                // resolves a bound shortcut before the editor is asked.
                submissionEnabled: isLive && questionDraft.hasAnswer(for: question),
                shortcutEnabled: isLive,
                accessibilityLabel: L10n.string("Your reply", language: language),
                accessibilityHelp: L10n.string(
                    "Return adds a new line. Command Return continues or sends.", language: language
                ),
                onCompositionChange: {
                    guard currentQuestion == question else { return }
                    isComposingAnswer = $0
                },
                onSubmit: {
                    guard currentQuestion == question else { return }
                    advanceOrSubmit()
                }
            )
            .id(question)
            .id(request.id)
            Text(L10n.string("Return for a new line · ⌘Return to continue", language: language))
                .font(Typo.islandMeta(textSize))
                .foregroundStyle(Palette.textTertiary)
            let text = questionDraft.text(for: question)
            if text.count > AgentQuestionAnswer.maximumFreeTextCharacters
                || text.utf8.count > AgentQuestionAnswer.maximumFreeTextBytes {
                Text(L10n.string("Your reply is too long. Shorten it before sending.", language: language))
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.stateFailed)
            }
        }
    }

    private func isSelected(
        _ option: AgentQuestionOption,
        in question: AgentQuestion
    ) -> Bool {
        questionDraft.isSelected(option, in: question)
    }

    private func toggle(option: AgentQuestionOption, in question: AgentQuestion) {
        answerFocusRequestID = nil
        questionDraft.toggle(option, in: question)
    }

    private func advanceOrSubmit() {
        guard isLive, !isComposingAnswer else { return }
        answerFocusRequestID = nil
        let outcome: QuestionAnswerDraft.Outcome
        if reduceMotion || isLastQuestion {
            outcome = questionDraft.advanceOrSubmit()
        } else {
            var nextOutcome: QuestionAnswerDraft.Outcome = .blocked
            var replacement = Transaction(animation: nil)
            replacement.disablesAnimations = true
            withTransaction(replacement) {
                questionPageOpacity = 0
                nextOutcome = questionDraft.advanceOrSubmit()
            }
            if nextOutcome == .advanced {
                withAnimation(Motion.questionPageReveal) {
                    questionPageOpacity = 1
                }
            } else {
                questionPageOpacity = 1
            }
            outcome = nextOutcome
        }

        if case let .submit(answers) = outcome {
            onAnswer(answers)
        }
    }

    private func goBackOneQuestion() {
        answerFocusRequestID = nil
        guard !reduceMotion else {
            _ = questionDraft.goBack()
            return
        }

        var didMove = false
        var replacement = Transaction(animation: nil)
        replacement.disablesAnimations = true
        withTransaction(replacement) {
            questionPageOpacity = 0
            didMove = questionDraft.goBack()
        }
        if didMove {
            withAnimation(Motion.questionPageReveal) {
                questionPageOpacity = 1
            }
        } else {
            questionPageOpacity = 1
        }
    }

    private var agentName: String {
        LocalAgentRegistry.descriptor(for: request.source)?.displayName
            ?? request.source.capitalized
    }

    /// The session in words the user already knows: its own title. A short
    /// fingerprint stands in only when the request's session row is not in
    /// the panel to borrow a title from.
    private var sessionContext: String {
        if let contextTitle, !contextTitle.isEmpty {
            return contextTitle
        }
        return ActionRequestPresentationPolicy.sessionReference(
            for: request.sessionId,
            language: language
        )
    }

    /// Who is asking: the Agent, then the session.
    private var agentAndSession: String {
        "\(agentName) · \(sessionContext)"
    }

}

private extension View {
    func actionRequestKeyboardShortcut(
        _ key: KeyEquivalent,
        modifiers: EventModifiers,
        enabled: Bool
    ) -> some View {
        modifier(ActionRequestKeyboardShortcut(key: key, modifiers: modifiers, enabled: enabled))
    }

    @ViewBuilder
    func accessibilitySelected(_ selected: Bool) -> some View {
        if selected {
            accessibilityAddTraits(.isSelected)
        } else {
            self
        }
    }
}

struct ActionRequestKeyboardShortcut: ViewModifier {
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let enabled: Bool
    @Environment(\.islandDecisionRowInView) private var isInView

    func body(content: Content) -> some View {
        // Nil takes the shortcut away without rebuilding the button.
        content.keyboardShortcut(enabled && isInView ? KeyboardShortcut(key, modifiers: modifiers) : nil)
    }
}

/// Short requests keep their natural height; long prose, options and commands
/// scroll together inside the card while its action row remains stationary.
/// Heights that keep a request card inside the session list.
enum ActionRequestReadingMetrics {
    /// The reading area on a card with nothing unusual below it.
    static let maximumHeight: CGFloat = 210
    /// Below this the request can no longer be read; the list scrolls instead.
    static let minimumHeight: CGFloat = 60
    /// About three lines of rule text under Always allow.
    static let captionMaximumHeight: CGFloat = 46

    /// What is left for the reading area once the rest of the card (header,
    /// decisions, a rule, a reason being written) has taken its share of
    /// the list's height.
    static func cap(for layout: ActionRequestLayout,
                    listHeight: CGFloat = NotchMetrics.panelTaskListMaxHeight) -> CGFloat {
        guard layout.card > 0, layout.reader > 0, layout.card >= layout.reader else { return maximumHeight }
        let rest = layout.card - layout.reader
        return min(maximumHeight, max(minimumHeight, listHeight - 4 - rest))
    }
}

/// The measured height of a request card and of the reading area inside it.
struct ActionRequestLayout: Equatable {
    var card: CGFloat
    var reader: CGFloat
}

struct ActionRequestLayoutKey: PreferenceKey {
    static var defaultValue = ActionRequestLayout(card: 0, reader: 0)
    static func reduce(value: inout ActionRequestLayout, nextValue: () -> ActionRequestLayout) {
        let next = nextValue()
        value = ActionRequestLayout(card: max(value.card, next.card), reader: max(value.reader, next.reader))
    }
}

struct ActionRequestReadingArea<Content: View>: View {
    var identity: String? = nil
    var maximumHeight: CGFloat = ActionRequestReadingMetrics.maximumHeight
    /// False for a small scrolling aside that is part of the card's fixed
    /// footer rather than the request being read.
    var countsTowardReadingCap = true
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView(.vertical) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ActionRequestReadingHeightKey.self, value: proxy.size.height)
                    }
                }
        }
        .scrollIndicators(.visible)
        .frame(height: min(contentHeight ?? maximumHeight, maximumHeight))
        .onPreferenceChange(ActionRequestReadingHeightKey.self) {
            if $0 > 0 { contentHeight = $0 }
        }
        .background {
            if countsTowardReadingCap {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ActionRequestLayoutKey.self,
                        value: ActionRequestLayout(card: 0, reader: proxy.size.height)
                    )
                }
            }
        }
        // A question owns its reading position, while its selections live in
        // the outer draft. Both Next and Back begin with the whole new prompt.
        .id(identity)
    }
}

private struct ActionRequestReadingHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct PlanMarkdownView: View {
    let document: PlanMarkdownDocument
    var showsCodeScrollIndicators = false

    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { item in
                blockView(item.element)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: PlanMarkdownRenderedBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(text)
                .font(headingFont(level: level))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(let text):
            Text(text)
                .font(Typo.islandBody(textSize))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

        case .unorderedListItem(let text):
            listRow(marker: "•", text: text)

        case .orderedListItem(let marker, let text):
            listRow(marker: marker, text: text)

        case .code(let code):
            ScrollView(.horizontal, showsIndicators: showsCodeScrollIndicators) {
                Text(code)
                    .font(Typo.islandCode(textSize))
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
            }
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Palette.textPrimary.opacity(usesIncreasedContrast ? 0.075 : 0.035))
            }
        }
    }

    private func listRow(marker: String, text: AttributedString) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(marker)
                .font(Typo.islandNumeric)
                .foregroundStyle(Palette.stateWaiting)
                .frame(width: 19, alignment: .trailing)

            Text(text)
                .font(Typo.islandBody(textSize))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headingFont(level: Int) -> Font {
        level <= 2 ? Typo.islandHeadline(textSize) : Typo.islandBody(textSize).weight(.semibold)
    }

    private var usesIncreasedContrast: Bool {
        InterfaceContrastPolicy.usesIncreasedContrast(accessibilityContrast)
    }
}

/// A decision's title with its key equivalent. Only the oldest pending
/// request owns shortcuts, so only it shows them. As Vibe Island places it,
/// a button that spans its row keeps the title centred and the key at its
/// far end; the key rests faint, so it stays discoverable, and comes up
/// fully under the pointer.
struct ActionDecisionLabel: View {
    let title: String
    let shortcut: String?
    var isPrimary = false

    @Environment(\.islandPillHovered) private var isHovered
    @Environment(\.islandPillFillsWidth) private var fillsWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How present the key is: faint at rest, full under the pointer.
    static func shortcutOpacity(hovered: Bool) -> Double { hovered ? 1 : 0.45 }

    var body: some View {
        if let shortcut, fillsWidth {
            HStack(spacing: 6) {
                key(shortcut).hidden()
                Spacer(minLength: 0)
                Text(title)
                Spacer(minLength: 0)
                key(shortcut)
            }
        } else {
            HStack(spacing: 6) {
                Text(title)
                if let shortcut { key(shortcut) }
            }
        }
    }

    private func key(_ shortcut: String) -> some View {
        Text(verbatim: shortcut)
            .font(Typo.islandNumeric)
            .foregroundStyle(isPrimary ? Palette.islandActionShortcut : Palette.textSecondary)
            .opacity(Self.shortcutOpacity(hovered: isHovered))
            .animation(Motion.respectingReducedMotion(reduceMotion, preferred: Motion.hoverHighlight),
                       value: isHovered)
            .accessibilityHidden(true)
    }
}

/// Sunken wells for commands and plan text inside a request card.
struct IslandWell: ViewModifier {
    let increasedContrast: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchMetrics.panelWellRadius, style: .continuous)
        content
            .background { shape.fill(Palette.islandWell) }
            .overlay {
                shape.strokeBorder(
                    Palette.hairline,
                    lineWidth: InterfaceContrastPolicy.borderWidth(
                        increased: increasedContrast,
                        standard: 0.75
                    )
                )
            }
    }
}

/// The system's selection marks: a circle for one-of-many, a square for
/// any-of-many, filled with a checkmark once chosen. The two states share
/// one frame and cross-fade in place, so selecting never shifts the label.
enum QuestionSelectionPresentation {
    enum Tone: Equatable {
        case quiet
        case attention
    }

    struct Style: Equatable {
        let symbolName: String
        let tone: Tone
    }

    static func style(
        selected: Bool,
        allowsMultipleSelection: Bool
    ) -> Style {
        let shape = allowsMultipleSelection ? "square" : "circle"
        guard selected else {
            return Style(symbolName: shape, tone: .quiet)
        }
        return Style(symbolName: "checkmark.\(shape).fill", tone: .attention)
    }
}

struct QuestionSelectionMark: View {
    let selected: Bool
    let allowsMultipleSelection: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast

    var body: some View {
        let quiet = QuestionSelectionPresentation.style(
            selected: false,
            allowsMultipleSelection: allowsMultipleSelection
        )
        let active = QuestionSelectionPresentation.style(
            selected: true,
            allowsMultipleSelection: allowsMultipleSelection
        )

        ZStack {
            mark(for: quiet)
                .opacity(selected ? 0 : 1)
            mark(for: active)
                .opacity(selected ? 1 : 0)
        }
        .frame(width: 15, height: 15)
        .animation(reduceMotion ? nil : Motion.colorTransition, value: selected)
        .accessibilityHidden(true)
    }

    private func mark(
        for style: QuestionSelectionPresentation.Style
    ) -> some View {
        Image(systemName: style.symbolName)
            .font(.system(size: 14, weight: .medium))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                style.tone == .attention ? Palette.notchBlack : color(for: style.tone),
                color(for: style.tone)
            )
    }

    private func color(
        for tone: QuestionSelectionPresentation.Tone
    ) -> Color {
        switch tone {
        case .quiet:
            return InterfaceContrastPolicy.usesIncreasedContrast(accessibilityContrast)
                ? Palette.textSecondary
                : Palette.textTertiary
        case .attention:
            return Palette.stateWaiting
        }
    }
}

private struct QuestionOptionButtonStyle: ButtonStyle {
    let isSelected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast

    func makeBody(configuration: Configuration) -> some View {
        QuestionOptionButtonBody(
            configuration: configuration,
            isSelected: isSelected,
            reduceMotion: reduceMotion,
            increasedContrast: InterfaceContrastPolicy.usesIncreasedContrast(accessibilityContrast)
        )
    }
}

private struct QuestionOptionButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let isSelected: Bool
    let reduceMotion: Bool
    let increasedContrast: Bool

    @State private var isHovering = false

    var body: some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Palette.stateWaiting.opacity(
                                increasedContrast
                                    ? (configuration.isPressed ? 0.22 : (isHovering ? 0.19 : 0.16))
                                    : (configuration.isPressed ? 0.14 : (isHovering ? 0.12 : 0.085))
                            )
                            : Palette.textPrimary.opacity(
                                increasedContrast
                                    ? (configuration.isPressed ? 0.12 : (isHovering ? 0.1 : 0.07))
                                    : (configuration.isPressed ? 0.065 : (isHovering ? 0.055 : 0.032))
                            )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        isSelected
                            ? Palette.stateWaiting.opacity(
                                increasedContrast ? (isHovering ? 0.72 : 0.62) : (isHovering ? 0.48 : 0.34)
                            )
                            : Palette.textPrimary.opacity(
                                increasedContrast ? (isHovering ? 0.3 : 0.22) : (isHovering ? 0.13 : 0.065)
                            ),
                        lineWidth: increasedContrast ? 1 : 0.6
                    )
            }
            .scaleEffect(
                InteractionFeedbackPolicy.pressScale(
                    isPressed: configuration.isPressed,
                    pressedScale: 0.98,
                    reduceMotion: reduceMotion
                )
            )
            .animation(Motion.press, value: configuration.isPressed)
            .animation(
                Motion.respectingReducedMotion(
                    reduceMotion,
                    preferred: Motion.hover
                ),
                value: isHovering
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .pointingHandCursor()
    }
}

private extension View {
    /// The header is one VoiceOver element, so its button is offered as the
    /// element's own named action.
    @ViewBuilder
    func accessibilityAction(named name: String, ifPresent action: (() -> Void)?) -> some View {
        if let action {
            accessibilityAction(named: Text(name), action)
        } else {
            self
        }
    }
}
