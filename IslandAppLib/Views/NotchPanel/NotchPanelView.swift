import SwiftUI
import IslandCore

/// Intrinsic height of the panel's content, published to `IslandRootView`
/// so the morphing silhouette can size itself to what's actually inside.
/// Before this existed the expanded height was a fixed 360pt guess, and
/// anything past ~5 tasks pushed the "Connect Service" footer outside the
/// silhouette's clip.
struct PanelContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Expanded panel content. A single warm graphite surface with line-based
/// hierarchy; rows only emerge on hover and task state is never used as a
/// decorative panel accent.
struct NotchPanelView: View {
    let tasks: [AgentTask]
    let manusConnectionStatus: ConnectionStatus
    let localAgentStatus: LocalHookServiceStatus
    let apiKeyStatus: APIKeyStatus
    /// Layout snapshot of the host display so the panel knows whether to
    /// reserve space for the hardware notch at the top.
    let layout: NotchMetrics.Layout
    let highlightedTask: TaskIdentity?
    var revealCoordinator: IslandCoordinator = .shared
    var pendingActionRequests: [AgentActionRequest] = []
    /// Hook requests that left without an answer (`TaskStore.lapsedActionRequests`):
    /// receipts at the top that stay until closed or the session moves on.
    var lapsedActionRequests: [AgentActionRequestLapse] = []
    var onDismissLapsedRequest: (UUID) -> Void = { _ in }
    var nativeQuestions: CodexQuestionCoordinator? = nil
    var openClawQuestions: CodexQuestionCoordinator? = nil
    var onOpenOpenClawQuestion: (String) -> Void = { _ in }
    var onOpenNativeQuestion: (String) -> Void = { _ in }
    var hermesApprovals: HermesNativeApprovalCoordinator? = nil
    var onOpenHermesApproval: (String) -> Void = { _ in }
    var onHermesApprovalResponse: (String, String, HermesNativeApprovalChoice) async -> Void = { _, _, _ in }
    var openClawApprovals: OpenClawApprovalCoordinator? = nil
    var onOpenOpenClawApproval: (String?) -> Void = { _ in }
    var onOpenClawApprovalResponse: (String, String, OpenClawApprovalChoice) async -> Void = { _, _, _ in }
    var onNavigation: () -> Void = {}
    var onRequestsHandled: () -> Bool = { false }
    var onAutomaticCollapseSuppressionChanged: (Bool) -> Void = { _ in }
    /// A request waits on the user (or none does any more): the panel stays
    /// open against the pointer leaving while one does. Separate from the
    /// hold above, which is for answers on their way and their receipts.
    var onPendingRequestHoldChanged: (Bool) -> Void = { _ in }
    /// Sessions the user hid from the island (`HiddenSessions`), a way to
    /// hide one more, and the way to bring them all back.
    var hiddenSessionCount = 0
    var onHideSession: ((AgentTask) -> Void)? = nil
    var onShowHiddenSessions: () -> Void = {}
    /// Whether a click on a session's row goes to the session
    /// (`IslandClickJump`). Off, a row is only looked at; the session
    /// switcher and the reply's own button still go there.
    var rowTapJumps = true
    let onTaskTap: (AgentTask) -> Void
    var onActionDecision: (UUID, AgentActionDecision) -> Bool = { _, _ in false }
    var onActionAcceptRule: (UUID, AgentPermissionRule) -> Bool = { _, _ in false }
    var onActionDenyWithReason: (UUID, AgentDenialReason) -> Bool = { _, _ in false }
    var onQuestionAnswer: (UUID, [AgentQuestionAnswer]) -> Bool = { _, _ in false }
    var onActionDefer: (UUID) -> Void = { _ in }
    let onSettingsTap: () -> Void
    let onConnectTap: () -> Void
    var onHistoryTap: () -> Void = {}
    /// When `false` the view renders content only — the parent
    /// (`IslandRootView`) is drawing a shared backdrop that spans both bar
    /// and panel states for a single SwiftUI morph.
    var drawsBackdrop: Bool = true
    /// The production root has already built one attention-first snapshot.
    /// Reuse its state instead of sorting the same rows again; standalone
    /// previews may omit this and retain the generic derivation path.
    var presentationState: BarState? = nil
    /// The root snapshot has already counted every status in one pass. Reuse
    /// it for the header count and accessibility summary instead of scanning
    /// the same task rows again inside the expanded panel.
    var presentationSummary: TaskStatusSummary? = nil
    var presentationFamilies: TaskFamilyPresentation? = nil
    var codexCompletionRecaps: [TaskIdentity: CodexCompletionRecap] = [:]
    var codexTaskChecklists: [TaskIdentity: CodexTaskChecklist] = [:]
    /// The model and effort a session runs with, where its Agent records it.
    var sessionModels: [TaskIdentity: AgentModelLabel] = [:]
    /// Empty unless the user turned on Show Output Speed.
    var sessionOutputSpeeds: [TaskIdentity: AgentOutputSpeed] = [:]
    /// Opened by itself for a request (`IslandCoordinator.focusesAttention`):
    /// only that request shows until the user asks for every session.
    var focusesAttention: Bool = false
    /// Opened by itself for a finished or failed task
    /// (`IslandCoordinator.briefRevealFocus`): only that session's row
    /// shows until the user asks for every session.
    var resultFocus: TaskIdentity?
    /// Deterministic final-state input for DEBUG/QA snapshot hosts, which do
    /// not advance the run loop long enough for the asynchronous renderer.
    /// Production leaves this empty and always uses the off-main path.
    var initialPlanDocuments: [UUID: PlanMarkdownDocument] = [:]
    /// Whether the panel is actually on screen. `false` keeps the layout
    /// (the parent measures it to size the silhouette) but stops the clock
    /// below and every per-card animation.
    var isLive: Bool = true
    /// True after the parent has finished hiding the panel content.
    var isPanelHidden: Bool = false
    /// Pre-rendered "Today: …" line for the idle state; nil hides the row.
    var todaySummary: String? = nil
    /// Tutorial and isolated preview hosts must not show real usage data.
    var showsUsageInsights: Bool = false
    /// Deterministic override for previews/tests: the header's usage strip
    /// drawn from these readings instead of the live controllers.
    var usageStripOverride: [UsageHeaderStrip.Provider]? = nil
    /// "X is running but not reporting" notice for the idle state.
    var reportingNotice: LocalAgentReportingNotice? = nil
    /// Fading Glass's fixed line under the list (`IslandPanelFooter`). It
    /// takes its height out of the list's, and usage moves down to it.
    var showsFooter = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandPanelSize) private var panelSize
    @Environment(\.islandSessionCardDetails) private var cardDetails
    @State private var responseReceipts: [UUID: ActionResponseReceipt] = [:]
    // Internal initial state also lets hidden hosts mount an already-open
    // editor; production starts at the list and exposes no selection setter.
    @State var navigation = IslandPanelNavigationState()
    @State private var nativeReceiptTracker = NativeQuestionReceiptTracker()
    @State private var nativeRetentionOwner = UUID()
    @State private var hermesReceiptState = HermesApprovalReceiptState()
    @State private var openClawReceiptState = OpenClawApprovalPresentationReceiptState()
    @State private var currentNativeReceiptObservation: NativeQuestionReceiptObservation?
    @State private var attentionQueue = IslandAttentionQueue()
    @State private var questionDrafts = QuestionAnswerDraftCache()
    @State private var denialDrafts = DenialReasonDraftCache()
    @State private var shortcutHold = RequestShortcutHold()
    /// No click and no key on a card that has only just appeared, or just
    /// moved up because the one before it left on its own.
    @State private var arrivalHold = RequestArrivalHold()
    /// The user asked for every session while the panel focused on a request.
    @State private var showsAllSessions = false
    @State private var receiptContentHeight: CGFloat = 0
    @State private var currentAttentionCount = 0
    @Namespace private var receiptViewport
    @Namespace private var sessionViewport
    @State private var sessionViewportSize: CGSize = .zero
    @State private var expandedRecapFrames: [CodexCompletionRecapIdentity: CGRect] = [:]
    @AppStorage(TaskNotificationPreferences.signalSoundsKey)
    private var signalSounds = true
    @AppStorage(IslandExpandedTextSize.preferenceKey)
    private var storedTextSize = IslandExpandedTextSize.standard.rawValue

    private var textSize: IslandExpandedTextSize { .init(storedValue: storedTextSize) }

    private var allNativeQuestionEntries: [CodexQuestionEntry] {
        (nativeQuestions?.entries ?? []) + (openClawQuestions?.entries ?? [])
    }

    private func questionCoordinator(for groupID: String) -> CodexQuestionCoordinator? {
        openClawQuestions?.entry(id: groupID) != nil ? openClawQuestions : nativeQuestions
    }

    private var selectedNativeQuestionID: String? {
        get { navigation.selectedNativeQuestionID }
        nonmutating set { navigation.selectedNativeQuestionID = newValue }
    }

    private var revealTrigger: IslandPanelNavigationState.Trigger {
        .init(id: navigation.pendingReveal?.id, isLive: isLive)
    }

    private var retainedNativeQuestionIDs: Set<String> {
        guard !isPanelHidden else { return [] }
        var ids = Set(nativeReceiptTracker.receipts.map { $0.identity.groupID })
        if let selectedNativeQuestionID { ids.insert(selectedNativeQuestionID) }
        if isLive, selectedNativeQuestionID == nil {
            // Retain the displayed rows through their transition to receipts.
            // A different display may still be reading one of these groups.
            ids.formUnion(NativeQuestionListPresentation(entries: allNativeQuestionEntries).entries.map(\.id))
        }
        return ids
    }

    private func updateNativeQuestionRetention() {
        nativeQuestions?.setPresentationRetention(groupIDs: retainedNativeQuestionIDs, owner: nativeRetentionOwner)
        openClawQuestions?.setPresentationRetention(groupIDs: retainedNativeQuestionIDs, owner: nativeRetentionOwner)
    }

    var body: some View {
        let requestPresentation = ActionRequestPresentationSnapshot(
            requests: pendingActionRequests,
            tasks: tasks
        )

        ZStack(alignment: .top) {
            if drawsBackdrop {
                NotchPanelShape(
                    notchWidth: layout.hasNotch ? layout.notchWidth : 0,
                    notchHeight: layout.hasNotch ? layout.notchHeight : 0
                )
                .fill(Palette.islandTop)
            }

            VStack(spacing: 0) {
                topRow
                // Beside a hardware notch the wings have no room for the
                // strip, so usage keeps its own row under the header.
                if showsUsageInsights, layout.hasNotch, !showsFooter {
                    UsageSummaryView(onOpenUsage: openUsageSettings)
                        .padding(.horizontal, NotchMetrics.panelInset)
                }
                panelBody(requestPresentation: requestPresentation)
                    .padding(.top, layout.hasNotch ? 8 : 0)
                    .environment(\.islandPanelListMaxHeight, listMaxHeight)
                if showsFooter {
                    IslandPanelFooter(summary: headerSummary) {
                        if showsUsageStrip {
                            UsageHeaderStrip(stateSummary: "", providersOverride: usageStripOverride,
                                             isLive: isLive && !isPanelHidden, onOpenUsage: openUsageSettings)
                                .islandPanelFooterPlate()
                        }
                    }
                }
            }
            // Measured on the content stack rather than the outer frame:
            // the parent sizes the silhouette FROM this value, so reading
            // it off the parent-imposed frame would be circular.
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: PanelContentHeightKey.self,
                        value: proxy.size.height
                    )
                }
            }
        }
        .environment(\.islandExpandedTextSize, textSize)
        .frame(width: panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        // A decision made with the system-wide shortcut never passes through
        // the in-panel buttons, so mirror the same short receipt here.
        .onReceive(NotificationCenter.default.publisher(for: .islandGlobalDecisionApplied)) { note in
            guard let request = note.userInfo?[GlobalDecisionShortcutService.requestUserInfoKey]
                    as? AgentActionRequest,
                  let decision = note.userInfo?[GlobalDecisionShortcutService.decisionUserInfoKey]
                    as? AgentActionDecision else { return }
            // The user answered it, with the system-wide chord: the next
            // request may take over the panel's shortcuts at once.
            shortcutHold.noteAnsweredHere(request.id)
            arrivalHold.noteAnsweredHere(.action(request.id))
            guard isLive else { return }
            _ = stageResponseReceipt(
                ActionResponseReceiptPresentation.decision(
                    for: request,
                    decision: decision,
                    language: language
                ),
                for: request.taskIdentity
            )
        }
        .onChange(of: revealCoordinator.explicitRevealIntent, initial: true) { _, intent in
            if navigation.observe(intent) { onNavigation() }
        }
        .onChange(of: selectedNativeQuestionID) { _, _ in onNavigation() }
        .onChange(of: nativeReceiptObservation, initial: true) { _, observation in
            currentNativeReceiptObservation = observation
            if nativeReceiptTracker.observe(observation) {
                selectedNativeQuestionID = nil
            }
            // Transfer row ownership to a new receipt before releasing it.
            updateNativeQuestionRetention()
        }
        .onChange(of: suppressesAutomaticCollapse, initial: true) { _, suppressed in
            onAutomaticCollapseSuppressionChanged(suppressed)
        }
        .onChange(of: holdsOpenForPendingRequests, initial: true) { _, holds in
            onPendingRequestHoldChanged(holds)
        }
        // A new focused open starts focused again.
        .onChange(of: focusesAttention) { _, _ in showsAllSessions = false }
        .onChange(of: resultFocus) { _, _ in showsAllSessions = false }
        .onChange(of: shownResultFocus, initial: true) { _, shown in
            revealCoordinator.noteBriefFocus(shown: shown)
        }
        .onChange(of: AttentionFocusReport(shown: isFocusingAttention,
                                           expanded: revealCoordinator.mode == .expanded),
                  initial: true) { _, report in
            revealCoordinator.noteAttentionFocus(shown: report.shown)
        }
        .onChange(of: attentionPresentation.currentIDs, initial: true) { _, ids in
            attentionQueue.reconcile(ids)
        }
        .onChange(of: hermesReceiptEntries.map(HermesApprovalIdentity.init), initial: true) { _, _ in
            hermesReceiptState.reconcile(hermesApprovalEntries)
        }
        .onChange(of: openClawReceiptEntries.map { OpenClawApprovalPresentationEntry($0).identity }, initial: true) { _, _ in
            openClawReceiptState.reconcile(openClawPresentationEntries)
        }
        .onChange(of: pendingActionRequests, initial: true) { previous, requests in
            // Before the drafts go: a request that left while it was being
            // written to must not hand its Command-Return to the next card.
            shortcutHold.observe(previous: previous.map(\.id), current: requests.map(\.id)) { id in
                denialDrafts[id] != nil || questionDrafts[id]?.isWritingFreeText == true
            }
            questionDrafts.reconcile(requests)
            denialDrafts.reconcile(requests)
        }
        .task(id: shortcutHold.graceToken) {
            guard let token = shortcutHold.graceToken else { return }
            try? await Task.sleep(for: .seconds(RequestShortcutHold.graceSeconds))
            guard !Task.isCancelled else { return }
            shortcutHold.endGrace(token)
        }
        .onChange(of: attentionArrivals, initial: true) { _, arrivals in
            arrivalHold.observe(arrivals, now: .now)
        }
        .task(id: arrivalHold.nextRelease) {
            guard let release = arrivalHold.nextRelease else { return }
            let wait = release.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            arrivalHold.release(upTo: .now)
        }
        .onChange(of: attentionPresentation.count, initial: true) { _, count in
            currentAttentionCount = count
        }
        .onChange(of: isLive) { _, live in
            // Closing the panel and opening it again is a fresh look at it.
            shortcutHold.endOnInteraction()
            if !live { denialDrafts.discardEmpty() }
            if live {
                if showsUsageInsights {
                    AgentUsageController.shared.refreshPresentationClock()
                    ClaudeUsageController.shared.refreshPresentationClock()
                    StatusLineUsageController.antigravity.refreshPresentationClock()
                }
                responseReceipts = responseReceipts.filter { !$0.value.isCompleting }
                dismissCompletingHermesReceipts()
                dismissCompletingOpenClawReceipts()
            } else {
                expandedRecapFrames.removeAll()
                // Keep the receipt during fade-out, but retire its timer.
                // A quick reopen may cancel the parent's hidden callback.
                for receiptID in Array(responseReceipts.keys) {
                    responseReceipts[receiptID]?.isCompleting = true
                }
                for entry in hermesReceiptEntries {
                    _ = hermesReceiptState.beginCompletion(HermesApprovalIdentity(entry),
                        entries: hermesApprovalEntries, isLive: true)
                }
                for entry in openClawPresentationEntries where OpenClawApprovalPresentation.isReceipt(entry) {
                    _ = openClawReceiptState.beginCompletion(entry.identity,
                        entries: openClawPresentationEntries, isVisible: true)
                }
            }
        }
        .onDisappear {
            navigation.cancelPendingReveal()
            onAutomaticCollapseSuppressionChanged(false)
            onPendingRequestHoldChanged(false)
            nativeQuestions?.setPresentationRetention(groupIDs: [], owner: nativeRetentionOwner)
            openClawQuestions?.setPresentationRetention(groupIDs: [], owner: nativeRetentionOwner)
        }
        .onChange(of: isPanelHidden) { _, hidden in
            guard hidden else { return }
            navigation.selectQuestion(nil)
            nativeReceiptTracker.panelDidHide()
            responseReceipts.removeAll()
            dismissCompletingHermesReceipts()
            dismissCompletingOpenClawReceipts()
            updateNativeQuestionRetention()
        }
    }

    @MainActor
    private func finishNativeReceipt(id: UUID) {
        defer { updateNativeQuestionRetention() }
        guard isLive,
              let observation = currentNativeReceiptObservation,
              let completion = nativeReceiptTracker.complete(id: id,
                  current: observation, selectedEntry: selectedNativeQuestion) else { return }
        switch completion {
        case .nextQuestion(let groupID, let pageIndex):
            questionCoordinator(for: groupID)?.setPage(groupID: groupID, index: pageIndex)
            if questionCoordinator(for: groupID)?.entry(id: groupID)?.pageIndex != pageIndex {
                // A native confirmation can precede the sender's return.
                // If navigation is still locked, keep the other questions visible.
                selectedNativeQuestionID = nil
            }
        case .questionList:
            selectedNativeQuestionID = nil
        case .keepVisible:
            break
        case .collapse:
            // A later Hook answer owns its full receipt duration too. Its
            // timer will close the panel when no other receipt is active.
            if !receiptCompletionPolicy().canCollapse {
                nativeReceiptTracker.discard(id: id)
                selectedNativeQuestionID = nil
                return
            }
            // Keep the answered content through the fade-out. Clearing selection
            // here would briefly replace it with the sessions list.
            if !onRequestsHandled() {
                nativeReceiptTracker.discard(id: id)
                selectedNativeQuestionID = nil
            }
        }
    }

    @MainActor
    private func finishHermesReceipt(_ identity: HermesApprovalIdentity) {
        guard hermesReceiptState.beginCompletion(identity, entries: hermesApprovalEntries,
                                                  isLive: areHermesReceiptsVisible) else { return }
        if receiptCompletionPolicy().canCollapse, onRequestsHandled() {
            // Retain the same native receipt while the panel fades away.
            return
        }
        dismissHermesReceipt(identity)
    }

    private func dismissHermesReceipt(_ identity: HermesApprovalIdentity) {
        guard let entry = hermesApprovalEntries.first(where: { HermesApprovalIdentity($0) == identity }),
              HermesApprovalPresentation.isReceipt(entry) else { return }
        hermesApprovals?.dismiss(entryID: identity.entryID)
    }

    private func dismissCompletingHermesReceipts() {
        for identity in hermesReceiptState.completingIDs { dismissHermesReceipt(identity) }
        hermesReceiptState.reconcile(hermesApprovalEntries)
    }

    @MainActor
    private func finishOpenClawReceipt(_ identity: OpenClawApprovalPresentationIdentity) {
        guard openClawReceiptState.beginCompletion(identity, entries: openClawPresentationEntries,
                                                    isVisible: areOpenClawReceiptsVisible) else { return }
        if receiptCompletionPolicy().canCollapse, onRequestsHandled() { return }
        dismissOpenClawReceipt(identity)
    }

    private func dismissOpenClawReceipt(_ identity: OpenClawApprovalPresentationIdentity) {
        guard let entry = openClawApprovalEntries.first(where: {
            OpenClawApprovalPresentationEntry($0).identity == identity
        }), OpenClawApprovalPresentation.isReceipt(entry) else { return }
        openClawApprovals?.dismiss(entryID: identity.entryID)
    }

    private func dismissCompletingOpenClawReceipts() {
        for identity in openClawReceiptState.completingIDs { dismissOpenClawReceipt(identity) }
        openClawReceiptState.reconcile(openClawPresentationEntries)
    }

    private func receiptCompletionPolicy(excludingHookID: UUID? = nil) -> IslandReceiptCompletionPolicy {
        .init(pendingAttentionCount: currentAttentionCount,
              hasHookReceipt: responseReceipts.values.contains { $0.id != excludingHookID && !$0.isCompleting },
              hasCodexReceipt: nativeReceiptTracker.hasActiveReceipts,
              hasHermesReceipt: hasActiveHermesReceipts, hasOpenClawReceipt: hasActiveOpenClawReceipts,
              hasVisibleExpandedRecap: hasVisibleExpandedRecap)
    }

    // MARK: - Top row (header)

    /// On notched displays, header content is split into the side extensions
    /// flanking the hardware notch so the otherwise-empty space is used.
    /// On synthetic-notch displays, the header sits at the top of the
    /// panel below a small padding.
    @ViewBuilder
    private var topRow: some View {
        if layout.hasNotch {
            HStack(spacing: 0) {
                // No rows sit beside the notch, so the wing keeps its own
                // tighter inset instead of the row column.
                titleLabel
                    .padding(.leading, 14)
                    .frame(width: sideExtensionWidth, alignment: .leading)

                // Hardware notch corridor — transparent
                Spacer().frame(width: layout.notchWidth)

                trailingCluster
                    .padding(.trailing, 8)
                    .frame(width: sideExtensionWidth, alignment: .trailing)
            }
            .frame(height: layout.notchHeight)
        } else {
            HStack(spacing: 6) {
                // Where Vibe Island's header has its usage strip, this one
                // has it too once the user turned usage on; the state word
                // and the counts stay in the bar, and for VoiceOver here.
                if showsUsageStrip, !showsFooter {
                    UsageHeaderStrip(stateSummary: headerAccessibilityLabel,
                                     providersOverride: usageStripOverride, isLive: isLive && !isPanelHidden,
                                     onOpenUsage: openUsageSettings)
                } else {
                    titleLabel
                }
                Spacer()
                trailingCluster
            }
            // Measured off Vibe Island's panel: the buttons are 28 pt
            // squares 4 pt under the top edge, the last one 18 pt from the
            // side, and the first row's first line starts 48 pt down.
            .padding(.leading, NotchMetrics.panelInset + TaskCardMetrics.horizontalPadding)
            .padding(.trailing, 18)
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
    }

    /// Usage as one strip: in the header, or in the fixed line when the
    /// panel has one.
    private var showsUsageStrip: Bool {
        usageStripOverride != nil || (showsUsageInsights && UsageHeaderStrip.isEnabled)
    }

    /// The list's share of the panel. The fixed line's height comes out of
    /// it, so the tallest panel is as tall as it was.
    private var listMaxHeight: CGFloat {
        panelSize.listMaxHeight - (showsFooter ? IslandPanelFooterMetrics.height : 0)
    }

    private func openUsageSettings() {
        cancelPendingNavigation()
        revealCoordinator.collapse()
        NotificationCenter.default.post(name: .islandOpenSettingsRequested,
            object: nil, userInfo: ["showUsage": true])
    }

    /// Gap between the header's state mark and its title; the empty state
    /// aligns its text to the title with it.
    private static let headerMarkSpacing: CGFloat = 7

    /// The first variant that fits its space, never a truncated one. Beside
    /// a hardware notch the wing can be under 90pt, so the state word gives
    /// way to the mark and its count; VoiceOver always hears the full label.
    private var titleLabel: some View {
        ViewThatFits(in: .horizontal) {
            headerTitle(showsWord: true, showsTotal: !layout.hasNotch)
            headerTitle(showsWord: true, showsTotal: false)
            headerTitle(showsWord: false, showsTotal: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headerAccessibilityLabel)
    }

    private func headerTitle(showsWord: Bool, showsTotal: Bool) -> some View {
        HStack(spacing: Self.headerMarkSpacing) {
            headerSymbol

            if showsWord {
                Text(L10n.string(headerTitle, language: language))
                    .font(Typo.islandHeadline)
                    .foregroundStyle(Palette.textPrimary)
            }

            // `verbatim` on both counts: a literal with an interpolation is
            // a localization key, and under the app's locale override
            // SwiftUI looks every such key up by parsing the whole strings
            // file again (88 KB, about a millisecond) each time the text is
            // resolved. This header is measured in several variants on every
            // layout pass; it was a quarter of the main thread's work while
            // the island opened.
            if headerCount > 0 {
                Text(verbatim: "\(headerCount)")
                    .font(Typo.islandNumeric)
                    .foregroundStyle(headerState.color)
                    .monospacedDigit()
            }

            if showsTotal, headerSummary.total > 0, headerCount != headerSummary.total {
                Text(verbatim: "· \(sessionCountLabel)")
                    .font(Typo.islandMeta)
                    .foregroundStyle(Palette.textTertiary)
                    .monospacedDigit()
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var headerSymbol: some View {
        Image(systemName: headerSymbolName)
            .font(.system(size: TaskCardLeadingIdentityMetrics.statusSize + 1, weight: .semibold))
            .foregroundStyle(headerState.color)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(
                .variableColor.iterative.dimInactiveLayers.nonReversing,
                options: .repeating,
                isActive: headerState == .running && isLive && !reduceMotion
            )
            .frame(width: TaskCardLeadingIdentityMetrics.statusSize + 4)
            .animation(Motion.colorTransition, value: headerState)
            .accessibilityHidden(true)
    }

    private var headerSymbolName: String {
        switch headerState {
        case .idle:      return "circle.dotted"
        case .running:   return "ellipsis"
        case .waiting:   return "exclamationmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed:    return "xmark.circle.fill"
        }
    }

    private var headerState: BarState {
        attentionPresentation.count > 0 ? .waiting : (presentationState ?? BarState.derive(from: familyPresentation.roots))
    }

    /// Names the state the header count refers to, in the words the rows
    /// already use, so "2" always reads as "2 of this kind".
    private var headerTitle: String {
        switch headerState {
        case .waiting:   return "Needs you"
        case .failed:    return "Failed"
        case .completed: return "Completed"
        case .running:   return "Running"
        case .idle:      return "No sessions"
        }
    }

    private var headerCount: Int {
        switch headerState {
        case .waiting:   return attentionPresentation.count
        case .failed:    return headerSummary.failed
        case .completed: return headerSummary.completed
        case .running:   return headerSummary.running
        case .idle:      return 0
        }
    }

    private var headerSummary: TaskStatusSummary {
        presentationSummary ?? TaskStatusSummary(tasks: familyPresentation.roots)
    }

    private var sessionCountLabel: String {
        L10n.sessionCount(headerSummary.total, language: language)
    }

    private var headerAccessibilityLabel: String {
        if attentionPresentation.count > 0 {
            return L10n.format("%lld items need your attention. %lld sessions total.", language: language,
                               Int64(attentionPresentation.count), Int64(headerSummary.total))
        }
        guard headerSummary.total > 0 else {
            return L10n.string("No sessions", language: language)
        }
        return L10n.format(
            "%@, %lld. %@. %lld sessions total.",
            language: language,
            L10n.string(headerTitle, language: language),
            Int64(headerCount),
            headerSummary.accessibilityLabel(language: language),
            Int64(headerSummary.total)
        )
    }

    @ViewBuilder
    private var trailingCluster: some View {
        HStack(spacing: 2) {
            connectionDot
            // One click mutes every cue, as in Vibe Island's panel. It is
            // the same switch as Settings > Notifications > Signal Sounds.
            Button(action: { signalSounds.toggle() }) {
                Image(systemName: PanelCueMutePresentation.symbol(soundsOn: signalSounds))
            }
            .buttonStyle(IslandIconButtonStyle())
            .help(L10n.string(PanelCueMutePresentation.actionKey(soundsOn: signalSounds), language: language))
            .accessibilityLabel(
                L10n.string(PanelCueMutePresentation.actionKey(soundsOn: signalSounds), language: language)
            )
            .accessibilityValue(
                L10n.string(PanelCueMutePresentation.stateKey(soundsOn: signalSounds), language: language)
            )
            Button(action: { cancelPendingNavigation(); onHistoryTap() }) {
                Image(systemName: "clock.arrow.circlepath")
            }
            .buttonStyle(IslandIconButtonStyle())
            .help(L10n.string("Session History", language: language))
            .accessibilityLabel(
                L10n.string("Session History", language: language)
            )
            .accessibilityHint(
                L10n.string("View recent tasks and results", language: language)
            )

            Button(action: { cancelPendingNavigation(); onSettingsTap() }) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(IslandIconButtonStyle())
            .help(L10n.string("Open Settings", language: language))
            .accessibilityLabel(
                L10n.string("Open Dev Island Settings", language: language)
            )
            .accessibilityHint(
                L10n.string("Opens settings in a separate window", language: language)
            )
        }
    }

    private var sideExtensionWidth: CGFloat {
        (panelWidth - layout.notchWidth) / 2
    }

    @ViewBuilder
    private var connectionDot: some View {
        let presentation = AgentConnectionIndicatorPresentation.snapshot(
            localAgentStatus: localAgentStatus,
            apiKeyStatus: apiKeyStatus,
            manusStatus: manusConnectionStatus,
            language: language
        )

        // Healthy connections are the expected state and stay silent; the
        // mark shows only while a transport is reconnecting or broken. Its
        // slot is always reserved, so the header never shifts when it
        // appears.
        let isQuiet = presentation.state == .available
        Image(systemName: connectionSymbol(presentation.state))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(connectionColor(presentation.state))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(
                .variableColor.iterative.dimInactiveLayers.nonReversing,
                options: .repeating,
                isActive: presentation.state == .transitioning && isLive && !reduceMotion
            )
            .frame(width: 20, height: 28)
            .opacity(isQuiet ? 0 : 1)
            .animation(Motion.colorTransition, value: presentation.state)
            .contentShape(Rectangle())
            .help(isQuiet ? "" : presentation.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(presentation.accessibilityLabel)
            .accessibilityValue(presentation.accessibilityValue)
            .accessibilityHidden(isQuiet)
    }

    private func connectionColor(
        _ state: AgentConnectionIndicatorSnapshot.State
    ) -> Color {
        switch state {
        case .available:       return Palette.stateCompleted
        // A transport reconnecting is not a session at work: neutral, so
        // the running blue keeps one meaning.
        case .transitioning:   return Palette.textPrimary
        case .needsAttention:  return Palette.stateWaiting
        case .inactive:        return Palette.stateIdle
        }
    }

    /// Reconnecting reads as activity, a broken link as a warning, and a
    /// switched-off transport as plainly off.
    private func connectionSymbol(
        _ state: AgentConnectionIndicatorSnapshot.State
    ) -> String {
        switch state {
        case .available:       return "checkmark.circle.fill"
        case .transitioning:   return "ellipsis"
        case .needsAttention:  return "exclamationmark.triangle.fill"
        case .inactive:        return "circle.slash"
        }
    }

    @ViewBuilder
    private func panelBody(
        requestPresentation: ActionRequestPresentationSnapshot
    ) -> some View {
        // The scroll container is deliberately clock-free. Task durations and
        // action countdowns own tiny row/header-local clocks, so a second tick
        // cannot reconstruct ScrollViewReader, the list's stack, Plan Review, hover
        // state, or the decision buttons around the changing text.
        if let selectedNativeQuestionID,
           let nativeQuestions = questionCoordinator(for: selectedNativeQuestionID),
           let entry = nativeQuestions.entry(id: selectedNativeQuestionID) {
            let selectedReceiptID = nativeReceiptTracker.receipt.flatMap { $0.isCompleting ? nil : $0.id }
            let editorRevealID = revealCoordinator.explicitRevealIntent?.id
            NativeQuestionSurface(
                coordinator: nativeQuestions, groupID: entry.id,
                contextTitle: tasks.first { $0.identity == entry.group.islandTaskIdentity }?.title,
                isLive: isLive, isKeyboardPrimary: navigation.pendingReveal == nil,
                height: listMaxHeight - NotchMetrics.panelInset,
                onSend: {
                    Task {
                        guard navigation.selectedNativeQuestionID == entry.id,
                              revealCoordinator.explicitRevealIntent?.id == editorRevealID,
                              nativeQuestions.entry(id: entry.id)?.currentQuestion == entry.currentQuestion else { return }
                        await nativeQuestions.submit(groupID: entry.id)
                    }
                },
                onOpenCodex: {
                    cancelPendingNavigation()
                    if entry.group.islandSource == "openclaw" { onOpenOpenClawQuestion(entry.id) }
                    else { onOpenNativeQuestion(entry.group.conversationID) }
                },
                onBack: {
                    onNavigation()
                    navigation.selectQuestion(nil)
                }
            )
            .modifier(IslandReceiptDisplayTimer(
                identity: selectedReceiptID,
                isLive: isLive, onElapsed: {
                    if let selectedReceiptID { finishNativeReceipt(id: selectedReceiptID) }
                }))
            .padding(.horizontal, NotchMetrics.panelInset)
            .padding(.bottom, NotchMetrics.panelInset)
        } else if familyPresentation.roots.isEmpty && !tasks.contains(where: { $0.status == .waiting })
                    && pendingActionRequests.isEmpty && nativeQuestionList.entries.isEmpty
                    && (nativeQuestions?.nativeApprovals.isEmpty ?? true)
                    && hermesApprovalEntries.isEmpty && openClawApprovalEntries.isEmpty
                    && nativeReceiptTracker.listReceipts.isEmpty && responseReceipts.isEmpty
                    && lapsedActionRequests.isEmpty {
            VStack(spacing: 0) {
                emptyState
                hiddenSessionsRow
                    .padding(.horizontal, NotchMetrics.panelInset)
                    .padding(.bottom, hiddenSessionCount > 0 ? NotchMetrics.panelInset : 0)
            }
            .task(id: revealTrigger) {
                await finishExplicitReveal(using: nil)
            }
        } else {
            taskList(requestPresentation: requestPresentation)
        }
    }

    private func taskList(
        requestPresentation: ActionRequestPresentationSnapshot
    ) -> some View {
        VStack(spacing: 0) {
            if !nativeReceiptTracker.listReceipts.isEmpty || !responseReceipts.isEmpty
                || !hermesReceiptEntries.isEmpty || !openClawReceiptEntries.isEmpty
                || !lapsedActionRequests.isEmpty {
                // Receipts stay visible even when attention scrolls the sessions
                // list to a newly arrived question. Their area shares the same
                // height budget, with scrolling only for simultaneous answers.
                ScrollView(.vertical) {
                    VStack(spacing: 6) {
                        ForEach(ActionRequestLapsePresentation.groups(lapsedActionRequests)) { group in
                            let task = tasks.first { $0.identity == group.taskIdentity }
                            ActionRequestLapseRow(
                                group: group,
                                onOpenSession: task.map { task in { onTaskTap(task) } },
                                onDismiss: { group.lapses.forEach { onDismissLapsedRequest($0.id) } })
                        }
                        ForEach(responseReceipts.values.sorted { $0.createdAt < $1.createdAt }) { receipt in
                            ActionResponseReceiptRow(snapshot: receipt.snapshot, isLive: isLive)
                                .modifier(IslandReceiptDisplayTimer(identity: receipt.isCompleting ? nil : receipt.id,
                                    isLive: isLive, viewport: receiptViewport, viewportHeight: receiptTrayHeight,
                                    onElapsed: { finishResponseReceipt(receipt) }))
                        }
                        ForEach(nativeReceiptTracker.listReceipts) { receipt in
                            NativeQuestionAnsweredReceipt(question: receipt.question, compact: true)
                                .padding(10)
                                .background(Palette.islandRaised,
                                    in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
                                .modifier(IslandReceiptDisplayTimer(identity: receipt.isCompleting ? nil : receipt.id,
                                    isLive: isLive, viewport: receiptViewport, viewportHeight: receiptTrayHeight,
                                    onElapsed: { finishNativeReceipt(id: receipt.id) }))
                        }
                        ForEach(hermesReceiptEntries) { entry in
                            let identity = HermesApprovalIdentity(entry)
                            HermesApprovalReceiptView(entry: entry)
                                .modifier(IslandReceiptDisplayTimer(
                                    identity: hermesReceiptState.completingIDs.contains(identity) ? nil : identity,
                                    isLive: isLive, viewport: receiptViewport, viewportHeight: receiptTrayHeight,
                                    onElapsed: { finishHermesReceipt(identity) }))
                        }
                        ForEach(openClawReceiptEntries) { entry in
                            let identity = OpenClawApprovalPresentationEntry(entry).identity
                            OpenClawApprovalReceiptView(entry: OpenClawApprovalPresentationEntry(entry))
                                .modifier(IslandReceiptDisplayTimer(
                                    identity: openClawReceiptState.completingIDs.contains(identity) ? nil : identity,
                                    isLive: isLive, viewport: receiptViewport, viewportHeight: receiptTrayHeight,
                                    onElapsed: { finishOpenClawReceipt(identity) }))
                        }
                    }
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: IslandReceiptTrayHeightKey.self, value: proxy.size.height)
                        }
                    }
                }
                .onPreferenceChange(IslandReceiptTrayHeightKey.self) { receiptContentHeight = $0 }
                .scrollIndicators(.visible)
                .frame(height: receiptTrayHeight)
                .coordinateSpace(name: receiptViewport)
                .padding(.horizontal, NotchMetrics.panelInset)
                .padding(.bottom, 6)
            }
            sessionList(requestPresentation: requestPresentation)
        }
        .frame(maxHeight: listMaxHeight)
    }

    private var receiptTrayHeight: CGFloat {
        let estimate = CGFloat(nativeReceiptTracker.listReceipts.count) * 72
            + CGFloat(responseReceipts.count) * TaskCardMetrics.minHeight
            + CGFloat(hermesReceiptEntries.count + openClawReceiptEntries.count) * 72
            + CGFloat(ActionRequestLapsePresentation.groups(lapsedActionRequests).count) * 104
        return min(receiptContentHeight > 0 ? receiptContentHeight : estimate, 144)
    }

    private func sessionList(
        requestPresentation: ActionRequestPresentationSnapshot
    ) -> some View {
        let attention = attentionPresentation
        let nativeList = nativeQuestionList
        let fallbackQuestions = nativeList.fallbackEntries
        let represented = attention.representedTaskIDs.union(nativeList.representedTaskIDs)
            .union(hermesReceiptEntries.map(\.taskIdentity))
            .union(openClawReceiptEntries.compactMap(\.taskIdentity))
        let receiptTaskIDs = Set(responseReceipts.values.map(\.taskIdentity))
        let remaining = tasks.filter { !represented.contains($0.identity) && !receiptTaskIDs.contains($0.identity) }
        let waiting = remaining.filter { $0.status == .waiting }
        // One flat list, as Vibe Island's panel has: every row names its
        // own project in its first line, and no heading stands between rows.
        let sessions = remaining.filter { $0.parentIdentity == nil && $0.status != .waiting }
        let separateRows = represented.union(receiptTaskIDs).union(waiting.map(\.identity))
        let firstAttention = Dictionary(attention.items.compactMap { item in
            item.taskIdentity.map { ($0, item.id) }
        }, uniquingKeysWith: { first, _ in first })
        let firstFallback = Dictionary(fallbackQuestions.map { entry in
            (TaskIdentity(source: "codex", id: entry.group.conversationID), entry.id)
        }, uniquingKeysWith: { first, _ in first })
        let revealTargets = IslandSessionRevealTargets(attention: attention.items,
            fallbackQuestions: fallbackQuestions, visibleTasks: waiting + sessions,
            families: familyPresentation)
        let focusing = isFocusingAttention
        let shownAttention = focusing
            ? AttentionFocusPolicy.shownItems(attention.items, id: \.id, chordTarget: chordTargetID,
                                              drafted: draftedAttentionIDs(attention.items))
            : attention.items
        // The sessions the focus opened for stay in sight when they have no
        // card: they wait for the user too.
        let focusSessions = revealCoordinator.attentionFocusSessions
        let focusedWaiting = focusing ? waiting.filter { focusSessions.contains($0.identity) } : []
        let hiddenCount = AttentionFocusPolicy.hiddenCount(attention: attention.items.count,
            shown: shownAttention.count, waiting: waiting.count, shownWaiting: focusedWaiting.count,
            fallbackQuestions: fallbackQuestions.count, grouped: sessions.count)
        // A brief reveal shows the one session it opened for.
        let resultTask = AttentionFocusPolicy.resultFocus(resultFocus,
            rows: waiting + sessions, identity: \.identity,
            focusesAttention: focusesAttention, showsAll: showsAllSessions,
            pendingCount: attention.items.count + fallbackQuestions.count + waiting.count)
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // Not lazy. A lazy stack only estimates the height of rows
                // it has not laid out, and in the 488 pt list a reveal placed
                // by those estimates stopped short of a request far down
                // about every other time once the list had been scrolled
                // back to its start (`IslandPanelNavigationHostTests`).
                // Sessions and requests number in the tens at most; every
                // row has its real height, and a reveal lands on it.
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id(IslandSessionRevealTargets.ListAnchor.start)
                    if shortcutHold.explainsItself, !attention.items.isEmpty {
                        shortcutHoldNotice
                    } else if isWritingOnAnotherCard(than: attention.items.first) {
                        shortcutNotice(L10n.string(
                            "Shortcuts are paused while a reply is being written on another card.",
                            language: language
                        ))
                    }
                    ForEach(shownAttention) { item in
                        // A card that has just appeared, or just moved up on
                        // its own, takes no click and binds no key yet.
                        let held = arrivalHold.isHolding(item.id)
                        VStack(spacing: 0) {
                            Group {
                                switch item {
                                case .action(let request):
                                    actionRow(request, requestPresentation: requestPresentation,
                                              isKeyboardPrimary: attention.isKeyboardPrimary(request) && !held)
                                case .nativeQuestion(let entry):
                                    nativeQuestionRow(entry)
                                case .codexApproval(let entry):
                                    CodexNativeApprovalRow(entry: entry,
                                        sessionTitle: tasks.first { $0.identity == entry.taskIdentity }?.title,
                                        isKeyboardPrimary: isLive && attention.items.first?.id == item.id && !held,
                                        canRespond: isLive && nativeQuestions?.canSubmitNativeApproval(id: entry.id) == true,
                                        onDecision: { decision in
                                            arrivalHold.noteAnsweredHere(.codexApproval(entry.id))
                                            Task { await nativeQuestions?.submitNativeApproval(id: entry.id, decision: decision) }
                                        }) {
                                        guard nativeQuestions?.nativeApprovals.contains(where: { $0.id == entry.id }) == true else { return }
                                        cancelPendingNavigation()
                                        onOpenNativeQuestion(entry.conversationID)
                                    }
                                case .hermesApproval(let entry):
                                    hermesApprovalRow(entry)
                                case .openClawApproval(let entry):
                                    openClawApprovalRow(entry)
                                }
                            }
                            .allowsHitTesting(!held)
                            if let owner = item.taskIdentity, firstAttention[owner] == item.id {
                                subagentActivity(for: owner, excluding: separateRows)
                            }
                        }
                        .id(item.id)
                    }
                    if focusing {
                        ForEach(focusedWaiting, id: \.identity) { task in
                            taskRow(task, excludingChildren: separateRows, namesProject: true)
                                .id(IslandSessionRevealTargets.TaskAnchor(task))
                        }
                        if hiddenCount > 0 {
                            AttentionShowAllRow(title: AttentionFocusPolicy.showAllTitle(
                                sessionCount: familyPresentation.roots.count, language: language)) {
                                withAnimation(reduceMotion || !isLive ? nil : Motion.layout) {
                                    showsAllSessions = true
                                }
                            }
                        }
                    } else if let resultTask {
                        taskRow(resultTask, excludingChildren: separateRows, namesProject: true)
                            .id(IslandSessionRevealTargets.TaskAnchor(resultTask))
                        if familyPresentation.roots.count > 1 {
                            AttentionShowAllRow(title: AttentionFocusPolicy.showAllTitle(
                                sessionCount: familyPresentation.roots.count, language: language)) {
                                withAnimation(reduceMotion || !isLive ? nil : Motion.layout) {
                                    showsAllSessions = true
                                }
                            }
                        }
                    } else {
                        ForEach(waiting, id: \.identity) { task in
                            taskRow(task, excludingChildren: separateRows, namesProject: true)
                                .id(IslandSessionRevealTargets.TaskAnchor(task))
                        }
                        ForEach(fallbackQuestions) { entry in
                            let owner = TaskIdentity(source: "codex", id: entry.group.conversationID)
                            VStack(spacing: 0) {
                                nativeQuestionRow(entry)
                                if firstAttention[owner] == nil, firstFallback[owner] == entry.id {
                                    subagentActivity(for: owner, excluding: separateRows)
                                }
                            }
                            .id(IslandAttentionItem.ID.nativeQuestion(entry.id))
                        }
                        ForEach(sessions, id: \.identity) { task in
                            taskRow(task, excludingChildren: separateRows, namesProject: true)
                                .id(IslandSessionRevealTargets.TaskAnchor(task))
                        }
                        hiddenSessionsRow
                    }
                }
                .padding(.horizontal, NotchMetrics.panelInset)
                .padding(.bottom, NotchMetrics.panelListBottomInset)
            }
            .coordinateSpace(name: sessionViewport)
            .background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                        sessionViewportSize = size
                    }
                }
            }
            .onPreferenceChange(CodexCompletionRecapVisibilityKey.self) { expandedRecapFrames = $0 }
            .task(id: revealTrigger) {
                await finishExplicitReveal(using: proxy, targets: revealTargets)
            }
            .onChange(of: highlightedTask, initial: true) { _, identity in
                guard navigation.pendingReveal == nil, let identity,
                      let target = revealTargets.anchor(for: identity) else { return }
                if isLive && !reduceMotion {
                    withAnimation(Motion.contentReveal) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                } else {
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
        .frame(maxHeight: listMaxHeight)
    }

    @MainActor
    private func finishExplicitReveal(using proxy: ScrollViewProxy?, targets: IslandSessionRevealTargets? = nil) async {
        guard isLive, let id = navigation.pendingReveal?.id else { return }
        // The editor and list are mutually exclusive. Let the destination
        // mount first, then make one bounded attempt against its actual rows.
        await Task.yield()
        guard !Task.isCancelled, revealCoordinator.explicitRevealIntent?.id == id,
              let intent = navigation.consume(id, isLive: isLive) else { return }
        let target = intent.target.flatMap { targets?.anchor(for: $0) }
        if target == nil, revealCoordinator.highlightedTask == intent.target {
            revealCoordinator.clearHighlight()
        }
        guard let proxy else { return }
        let anchor = target ?? AnyHashable(IslandSessionRevealTargets.ListAnchor.start)
        if reduceMotion {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) { proxy.scrollTo(anchor, anchor: .top) }
        } else {
            withAnimation(Motion.contentReveal) { proxy.scrollTo(anchor, anchor: .top) }
        }
    }

    private func cancelPendingNavigation() {
        navigation.cancelPendingReveal()
        onNavigation()
    }

    private func actionRow(_ request: AgentActionRequest,
                           requestPresentation: ActionRequestPresentationSnapshot,
                           isKeyboardPrimary: Bool) -> some View {
        ActionRequestSurface(
            request: request,
            contextTitle: tasks.first { $0.identity == request.taskIdentity }
                .map { TaskCardPresentation.sessionContext(for: $0, language: language) },
            additionalQueuedCount: requestPresentation.additionalCount(for: request.taskIdentity),
            isLive: isLive,
            // No card binds the panel's shortcuts while they are on hold, or
            // while a reason is being written on another card: there
            // Command-Return belongs to that editor.
            isKeyboardPrimary: isLive && isKeyboardPrimary && !shortcutHold.isActive
                && !denialDrafts.hasOpenDraft(otherThan: request.id)
                && !questionDrafts.hasFreeTextOpen(otherThan: request.id),
            initialPlanDocument: initialPlanDocuments[request.id],
            initialQuestionDraft: questionDrafts[request.id],
            initialDenialDraft: denialDrafts[request.id],
            onDecision: { resolveDecision(request, decision: $0, for: request.taskIdentity) },
            onAcceptSuggestedRule: { resolveAcceptedRule(request, rule: $0, for: request.taskIdentity) },
            onAnswer: { resolveAnswers(request, answers: $0, for: request.taskIdentity) },
            onDeferToAgent: {
                cancelPendingNavigation()
                shortcutHold.noteAnsweredHere(request.id)
                arrivalHold.noteAnsweredHere(.action(request.id))
                shortcutHold.endOnInteraction()
                onActionDefer(request.id)
            },
            onQuestionDraftChange: { draft in
                questionDrafts.save(draft, for: request.id)
            },
            onDenyWithReason: { resolveDenial(request, reason: $0, for: request.taskIdentity) },
            onDenialDraftChange: { denialDrafts.save($0, for: request.id) },
            onOpenSession: tasks.first { $0.identity == request.taskIdentity }.map { task in
                { cancelPendingNavigation(); onTaskTap(task) }
            }
        )
    }

    /// Shown only when a request left while it was being written to, the one
    /// case where missing shortcuts would otherwise be a puzzle.
    private var shortcutHoldNotice: some View {
        Button { shortcutHold.endOnInteraction() } label: {
            shortcutNotice(L10n.string(
                "The request you were answering is gone. Click here to use shortcuts again.",
                language: language
            ))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .pointingHandCursor()
    }

    private func shortcutNotice(_ text: String) -> some View {
        Text(text)
            .font(Typo.islandMeta(textSize))
            .foregroundStyle(Palette.stateWaiting)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TaskCardMetrics.horizontalPadding)
            .padding(.vertical, 6)
    }

    /// The oldest request has lost its shortcuts to an editor open on some
    /// other card, possibly one scrolled out of sight. Say so.
    private func isWritingOnAnotherCard(than first: IslandAttentionItem?) -> Bool {
        guard isLive, case .action(let request)? = first else { return false }
        return denialDrafts.hasOpenDraft(otherThan: request.id)
            || questionDrafts.hasFreeTextOpen(otherThan: request.id)
    }

    /// The user answered this request in the panel, so the next one may take
    /// over the shortcuts at once.
    private func answeringHere(_ request: AgentActionRequest, _ send: () -> Bool) -> Bool {
        shortcutHold.noteAnsweredHere(request.id)
        arrivalHold.noteAnsweredHere(.action(request.id))
        shortcutHold.endOnInteraction()
        guard send() else {
            shortcutHold.forgetAnswer(request.id)
            arrivalHold.forgetAnswer(.action(request.id))
            return false
        }
        return true
    }

    private var familyPresentation: TaskFamilyPresentation {
        presentationFamilies ?? TaskFamilyPresentation(tasks: tasks)
    }

    private func taskRow(_ task: AgentTask, excludingChildren: Set<TaskIdentity> = [],
                         namesProject: Bool = false) -> some View {
        VStack(spacing: 0) {
            TaskCard(task: task, isHighlighted: task.identity == highlightedTask,
                     isLive: isLive, namesProject: namesProject,
                     model: sessionModels[task.identity],
                     outputSpeed: sessionOutputSpeeds[task.identity],
                     isUnread: CompletionReadMarks.shared.isUnread(task),
                     restsOnOneLine: TaskCardPresentation.restsOnOneLine(
                        task, isUnread: CompletionReadMarks.shared.isUnread(task),
                        carriesDetail: codexTaskChecklists[task.identity] != nil
                            || codexCompletionRecaps[task.identity] != nil
                            || (cardDetails.showsSubagents && !familyPresentation
                                .children(of: task.identity, excluding: excludingChildren).isEmpty)),
                     onHide: onHideSession.flatMap { hide in
                         HiddenSessionPolicy.canHide(task.status) && task.parentIdentity == nil
                             ? { cancelPendingNavigation(); hide(task) } : nil
                     },
                     onTap: {
                         guard rowTapJumps else { return }
                         cancelPendingNavigation(); onTaskTap(task)
                     })
            if let checklist = codexTaskChecklists[task.identity] {
                TaskChecklistView(task: task, checklist: checklist, isLive: isLive)
            }
            if let recap = codexCompletionRecaps[task.identity] {
                CodexCompletionRecapSurface(task: task, recap: recap,
                    isLive: isLive && selectedNativeQuestion == nil,
                    viewport: AnyHashable(sessionViewport), onOpen: { cancelPendingNavigation(); onTaskTap(task) })
            }
            subagentActivity(for: task.identity, excluding: excludingChildren)
        }
        .transition(.opacity)
    }

    @ViewBuilder
    private func subagentActivity(for identity: TaskIdentity, excluding: Set<TaskIdentity>) -> some View {
        let children = familyPresentation.children(of: identity, excluding: excluding)
        if cardDetails.showsSubagents, !children.isEmpty {
            SubagentActivityView(children: children, isLive: isLive)
        }
    }

    /// "Show 2 hidden sessions": brings back every session put away from
    /// under the pointer.
    @ViewBuilder
    private var hiddenSessionsRow: some View {
        if hiddenSessionCount > 0 {
            AttentionShowAllRow(title: HiddenSessionsPresentation.showTitle(
                count: hiddenSessionCount, language: language), symbol: "eye") {
                withAnimation(reduceMotion || !isLive ? nil : Motion.layout) {
                    onShowHiddenSessions()
                }
            }
        }
    }

    /// The cards asking for a decision, with when each reached the app
    /// where that is known (a hook request records it; the native ones are
    /// counted from when the panel first sees them).
    private var attentionArrivals: [RequestArrivalHold.Item] {
        attentionPresentation.items.map { item in
            if case .action(let request) = item {
                return .init(id: item.id, arrivedAt: request.createdAt)
            }
            return .init(id: item.id, arrivedAt: nil)
        }
    }

    private var attentionPresentation: IslandAttentionPresentation {
        IslandAttentionPresentation(tasks: tasks, requests: pendingActionRequests,
                                    nativeEntries: allNativeQuestionEntries,
                                    hermesEntries: hermesApprovalEntries,
                                    openClawEntries: openClawApprovalEntries,
                                    codexApprovals: nativeQuestions?.nativeApprovals ?? [], queue: attentionQueue)
    }

    private var suppressesAutomaticCollapse: Bool {
        isLive && (responseReceipts.values.contains(where: { !$0.isCompleting }) || nativeReceiptTracker.hasActiveReceipts
            || hasActiveHermesReceipts || hermesApprovalEntries.contains(where: { $0.state == .sending })
            || hasActiveOpenClawReceipts || openClawApprovalEntries.contains(where: { $0.state == .sending })
            || selectedNativeQuestion?.currentState == .submitting
            || selectedNativeQuestion?.currentState == .awaitingConfirmation
            || hasVisibleExpandedRecap || isFocusingAttention)
    }

    /// While anything waits on the user the panel stays open when the
    /// pointer leaves, however it was opened, as Vibe Island's does. Escape
    /// and a click outside still close it.
    private var holdsOpenForPendingRequests: Bool {
        isLive && AttentionFocusPolicy.holdsPanelOpen(pendingCount: attentionPresentation.items.count)
    }

    /// The session the one-row layout of a brief reveal is showing, for
    /// the coordinator to open the island once it is laid out.
    private var shownResultFocus: TaskIdentity? {
        guard let resultFocus else { return nil }
        return AttentionFocusPolicy.resultFocus(resultFocus,
            rows: tasks.filter { $0.parentIdentity == nil }, identity: \.identity,
            focusesAttention: focusesAttention, showsAll: showsAllSessions,
            pendingCount: attentionPresentation.items.count + nativeQuestionList.fallbackEntries.count
                + tasks.filter { $0.status == .waiting }.count)?.identity
    }

    /// While the panel focuses on a request it stays open when the pointer
    /// leaves, as Vibe Island's does; Escape and a click outside still close.
    private var isFocusingAttention: Bool {
        AttentionFocusPolicy.isFocusing(opensForAttention: focusesAttention, showsAll: showsAllSessions,
                                        attentionCount: attentionPresentation.items.count)
    }

    /// Request cards holding a reply being written: a denial reason or a
    /// free-text answer.
    private func draftedAttentionIDs(_ items: [IslandAttentionItem]) -> Set<IslandAttentionItem.ID> {
        Set(items.compactMap { item in
            guard case .action(let request) = item,
                  denialDrafts[request.id] != nil || questionDrafts[request.id]?.isWritingFreeText == true
            else { return nil }
            return item.id
        })
    }

    /// The hook request the system-wide decision chord acts on.
    private var chordTargetID: IslandAttentionItem.ID? {
        pendingActionRequests.first.map { .action($0.id) }
    }

    /// What the coordinator hears about the focus: whether it shows, and
    /// whether the island is open, so an open that shows nothing ends it.
    private struct AttentionFocusReport: Equatable {
        let shown: Bool
        let expanded: Bool
    }

    private var hasVisibleExpandedRecap: Bool {
        guard isLive, selectedNativeQuestion == nil else { return false }
        return expandedRecapFrames.contains { identity, frame in
            guard CodexCompletionRecapPresentation.isVisible(frame, in: sessionViewportSize),
                  let task = tasks.first(where: { $0.identity == identity.taskIdentity }) else { return false }
            return CodexCompletionRecapPresentation.identity(task: task,
                recap: codexCompletionRecaps[identity.taskIdentity], now: .now) == identity
        }
    }

    private var hermesApprovalEntries: [HermesNativeApprovalEntry] {
        hermesApprovals?.isEnabled == true ? hermesApprovals?.entries ?? [] : []
    }

    private var hermesReceiptEntries: [HermesNativeApprovalEntry] {
        hermesApprovalEntries.filter(HermesApprovalPresentation.isReceipt)
    }

    private var hasActiveHermesReceipts: Bool {
        !hermesReceiptState.activeReceipts(in: hermesApprovalEntries).isEmpty
    }

    private var areHermesReceiptsVisible: Bool { isLive && selectedNativeQuestion == nil }

    private func hermesApprovalRow(_ entry: HermesNativeApprovalEntry) -> some View {
        HermesApprovalSurface(
            entry: entry, contextTitle: tasks.first { $0.identity == entry.taskIdentity }?.title,
            isLive: isLive,
            onRespond: { choice in
                guard isLive, HermesApprovalPresentation.canRespond(entry, choice: choice) else { return }
                arrivalHold.noteAnsweredHere(.hermesApproval(entry.id))
                Task {
                    await onHermesApprovalResponse(entry.id, entry.revision, choice)
                }
            },
            onOpenHermes: { cancelPendingNavigation(); onOpenHermesApproval(entry.taskIdentity.id) }
        )
    }

    private var openClawApprovalEntries: [OpenClawApprovalEntry] {
        openClawApprovals?.isEnabled == true ? openClawApprovals?.entries ?? [] : []
    }

    private var openClawPresentationEntries: [OpenClawApprovalPresentationEntry] {
        openClawApprovalEntries.map(openClawDisplay)
    }

    private func openClawDisplay(_ entry: OpenClawApprovalEntry) -> OpenClawApprovalPresentationEntry {
        .init(entry, isConnectionReady: openClawApprovals?.connectionState == .ready)
    }

    private var openClawReceiptEntries: [OpenClawApprovalEntry] {
        openClawApprovalEntries.filter(OpenClawApprovalPresentation.isReceipt)
    }

    private var hasActiveOpenClawReceipts: Bool {
        !openClawReceiptState.activeReceipts(in: openClawPresentationEntries).isEmpty
    }

    private var areOpenClawReceiptsVisible: Bool { isLive && selectedNativeQuestion == nil }

    private func openClawApprovalRow(_ entry: OpenClawApprovalEntry) -> some View {
        let display = openClawDisplay(entry)
        return OpenClawApprovalSurface(
            entry: display,
            contextTitle: entry.taskIdentity.flatMap { identity in tasks.first { $0.identity == identity }?.title },
            isLive: isLive,
            onRespond: { identity, choice in
                guard isLive, identity == display.identity,
                      OpenClawApprovalPresentation.canRespond(display, choice: choice, at: Date()) else { return }
                arrivalHold.noteAnsweredHere(.openClawApproval(entry.id))
                Task {
                    await onOpenClawApprovalResponse(identity.entryID, identity.revision, choice.nativeChoice)
                }
            },
            onOpenOpenClaw: { cancelPendingNavigation(); onOpenOpenClawApproval(entry.sessionKey) }
        )
    }

    private var nativeQuestionList: NativeQuestionListPresentation {
        NativeQuestionListPresentation(entries: allNativeQuestionEntries)
    }

    private var selectedNativeQuestion: CodexQuestionEntry? {
        selectedNativeQuestionID.flatMap { questionCoordinator(for: $0)?.entry(id: $0) }
    }

    private var nativeReceiptObservation: NativeQuestionReceiptObservation {
        NativeQuestionReceiptObservation(selectedEntry: selectedNativeQuestion,
            entries: allNativeQuestionEntries, isLive: isLive,
            hookIDs: Set(pendingActionRequests.map(\.id)))
    }

    private func nativeQuestionRow(_ entry: CodexQuestionEntry) -> some View {
        let rowQuestion = NativeQuestionListPresentation.displayedQuestion(for: entry)
        let rowLabel = NativeQuestionListPresentation.label(for: entry)
        let sessionTitle = tasks.first { $0.identity == entry.group.islandTaskIdentity }?.title
        return Button {
            // Navigation belongs to this explicit click. A question arriving
            // in the background never replaces the user's current editor.
            cancelPendingNavigation()
            if entry.currentState.isTerminal,
               let index = entry.group.questions.firstIndex(where: { entry.states[$0.id]?.isTerminal == false }) {
                questionCoordinator(for: entry.id)?.setPage(groupID: entry.id, index: index)
            }
            navigation.selectQuestion(entry.id)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                AgentLogoBadge(source: entry.group.islandSource, size: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string(rowLabel.rawValue, language: language)
                        .replacingOccurrences(of: "Codex", with: entry.group.islandSourceName))
                        .font(Typo.islandLabel(textSize))
                        .foregroundStyle(rowLabel == .nativeFallback
                            ? Palette.textSecondary : Palette.stateWaiting)
                    if let sessionTitle, !sessionTitle.isEmpty {
                        Text(sessionTitle)
                            .font(Typo.islandMeta(textSize)).foregroundStyle(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Text(rowQuestion?.prompt ?? L10n.string("Please answer in Codex", language: language)
                        .replacingOccurrences(of: "Codex", with: entry.group.islandSourceName))
                        .font(Typo.islandBody(textSize)).foregroundStyle(Palette.textPrimary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Palette.textSecondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .background(Palette.islandRaised, in: RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius))
        .pointingHandCursor()
    }

    private func resolveDecision(
        _ request: AgentActionRequest,
        decision: AgentActionDecision,
        for identity: TaskIdentity
    ) {
        let receipt = stageResponseReceipt(
            ActionResponseReceiptPresentation.decision(
                for: request,
                decision: decision,
                language: language
            ),
            for: identity
        )
        guard answeringHere(request, { onActionDecision(request.id, decision) }) else {
            discardResponseReceipt(receipt)
            return
        }
    }

    private func resolveAcceptedRule(
        _ request: AgentActionRequest,
        rule: AgentPermissionRule,
        for identity: TaskIdentity
    ) {
        let receipt = stageResponseReceipt(
            ActionResponseReceiptPresentation.ruleAccepted(for: request, language: language),
            for: identity
        )
        guard answeringHere(request, { onActionAcceptRule(request.id, rule) }) else {
            discardResponseReceipt(receipt)
            return
        }
    }

    private func resolveDenial(
        _ request: AgentActionRequest,
        reason: AgentDenialReason,
        for identity: TaskIdentity
    ) {
        let receipt = stageResponseReceipt(
            ActionResponseReceiptPresentation.denialWithReason(for: request, language: language),
            for: identity
        )
        guard answeringHere(request, { onActionDenyWithReason(request.id, reason) }) else {
            discardResponseReceipt(receipt)
            return
        }
        denialDrafts.save(nil, for: request.id)
    }

    private func resolveAnswers(
        _ request: AgentActionRequest,
        answers: [AgentQuestionAnswer],
        for identity: TaskIdentity
    ) {
        let receipt = stageResponseReceipt(
            ActionResponseReceiptPresentation.answersSent(
                for: request,
                language: language
            ),
            for: identity
        )
        guard answeringHere(request, { onQuestionAnswer(request.id, answers) }) else {
            discardResponseReceipt(receipt)
            return
        }
    }

    /// Reserve the post-response row before mutating `TaskStore`. Observation
    /// publishes the request removal synchronously; without this reservation,
    /// SwiftUI briefly constructs the full TaskCard between the form and the
    /// receipt, then throws it away one statement later. Besides being wasted
    /// work, that transient row can lazily decode brand and system glyphs on
    /// the interaction frame. The request branch still wins while it exists,
    /// so staging the receipt is not visible and is safe to roll back when a
    /// stale response loses the store race.
    private func stageResponseReceipt(
        _ snapshot: ActionResponseReceiptSnapshot,
        for identity: TaskIdentity
    ) -> ActionResponseReceipt {
        let receipt = ActionResponseReceipt(taskIdentity: identity, snapshot: snapshot)
        let transaction = Transaction(animation: nil)
        withTransaction(transaction) {
            responseReceipts[receipt.id] = receipt
        }
        return receipt
    }

    private func discardResponseReceipt(_ receipt: ActionResponseReceipt) {
        guard responseReceipts[receipt.id] != nil else { return }
        let transaction = Transaction(animation: nil)
        withTransaction(transaction) {
            _ = responseReceipts.removeValue(forKey: receipt.id)
        }
    }

    private func finishResponseReceipt(_ receipt: ActionResponseReceipt) {
        guard isLive, selectedNativeQuestion == nil,
              responseReceipts[receipt.id]?.isCompleting == false else { return }
        // The row has now been visible for the same full reading interval as
        // native receipts. Use current State, not the pre-response requests.
        if receiptCompletionPolicy(excludingHookID: receipt.id).canCollapse {
            responseReceipts[receipt.id]?.isCompleting = true
            if onRequestsHandled() { return }
        }
        withAnimation(Motion.respectingReducedMotion(reduceMotion, preferred: Motion.contentReveal)) {
            _ = responseReceipts.removeValue(forKey: receipt.id)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        // The header already names the state ("No sessions") with its mark;
        // the body only explains what will appear and offers the next step,
        // aligned under the header's text rather than repeating a mark.
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.string(
                    "Agent sessions will appear here automatically.",
                    language: language
                ))
                    .font(Typo.islandBody)
                    .foregroundStyle(Palette.textSecondary)

                if let reportingNotice {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reportingNotice.title)
                            .font(Typo.islandLabel)
                            .foregroundStyle(Palette.stateWaiting)
                        Text(reportingNotice.hint)
                            .font(Typo.islandMeta)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .accessibilityElement(children: .combine)
                }

                if let todaySummary {
                    Text(todaySummary)
                        .font(Typo.islandMeta)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                Button(action: { cancelPendingNavigation(); onConnectTap() }) {
                    HStack(spacing: 5) {
                        Text(L10n.string("Connect an agent", language: language))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(IslandQuietActionButtonStyle())
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(
            .leading,
            NotchMetrics.panelInset
                + TaskCardMetrics.horizontalPadding
                + TaskCardLeadingIdentityMetrics.statusSize
                + Self.headerMarkSpacing
        )
        .padding(.trailing, 18)
        .padding(.top, 2)
        .padding(.bottom, 16)
    }

    // MARK: - Geometry

    private var panelWidth: CGFloat {
        panelSize.panelWidth(for: layout)
    }

}

private struct ActionResponseReceipt: Identifiable, Equatable {
    let id = UUID()
    let createdAt = Date.now
    let taskIdentity: TaskIdentity
    var isCompleting = false
    let snapshot: ActionResponseReceiptSnapshot
}

/// A calm, non-interactive bridge between the decision form and the ordinary
/// running row. It confirms that the response reached the Agent while the
/// actual Hook continues immediately in the background.
private struct ActionResponseReceiptRow: View {
    let snapshot: ActionResponseReceiptSnapshot
    let isLive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        HStack(spacing: TaskCardLeadingIdentityMetrics.spacing) {
            Image(systemName: "checkmark.circle.fill")
            .font(.system(size: TaskCardLeadingIdentityMetrics.statusSize, weight: .medium))
            .foregroundStyle(Palette.stateCompleted)
            .accessibilityHidden(true)
            .frame(
                width: TaskCardLeadingIdentityMetrics.statusSize,
                height: TaskCardLeadingIdentityMetrics.statusSize
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.title)
                    .font(Typo.islandTitle(textSize))
                    .foregroundStyle(Palette.textPrimary)

                Text(snapshot.detail)
                    .font(Typo.islandMeta(textSize))
                    .foregroundStyle(Palette.textSecondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, TaskCardMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, minHeight: TaskCardMetrics.minHeight, alignment: .leading)
        .transition(.opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.accessibilityLabel)
    }
}

// PREVIEWS && DEBUG — these previews reference TaskStore.previewTasks
// which lives behind a #if DEBUG extension; release builds (CI / Cask
// release artifact) need the block stripped entirely.
#if PREVIEWS && DEBUG
private let previewLayoutNoNotch = NotchMetrics.Layout(
    hasNotch: false,
    barHeight: 28,
    notchHeight: 0,
    menuBarHeight: 28,
    notchWidth: NotchMetrics.defaultNotchWidth,
    topMargin: 0
)

private let previewLayoutNotched = NotchMetrics.Layout(
    hasNotch: true,
    barHeight: 39,
    notchHeight: 32,
    menuBarHeight: 32,
    notchWidth: 200,
    topMargin: 0
)

#Preview("Panel — no notch, 3 tasks") {
    NotchPanelView(
        tasks: TaskStore.previewTasks,
        manusConnectionStatus: .connected,
        localAgentStatus: .listening,
        apiKeyStatus: .valid,
        layout: previewLayoutNoNotch,
        highlightedTask: nil,
        onTaskTap: { _ in },
        onSettingsTap: {},
        onConnectTap: {}
    )
    .padding(40)
    .background(Color.gray.opacity(0.25))
}

#Preview("Panel — notched, 3 tasks") {
    NotchPanelView(
        tasks: TaskStore.previewTasks,
        manusConnectionStatus: .connected,
        localAgentStatus: .listening,
        apiKeyStatus: .valid,
        layout: previewLayoutNotched,
        highlightedTask: TaskStore.previewTasks.first?.identity,
        onTaskTap: { _ in },
        onSettingsTap: {},
        onConnectTap: {}
    )
    .padding(40)
    .background(Color.gray.opacity(0.25))
}

#Preview("Panel — empty") {
    NotchPanelView(
        tasks: [],
        manusConnectionStatus: .reconnecting,
        localAgentStatus: .starting,
        apiKeyStatus: .valid,
        layout: previewLayoutNoNotch,
        highlightedTask: nil,
        onTaskTap: { _ in },
        onSettingsTap: {},
        onConnectTap: {}
    )
    .padding(40)
    .background(Color.gray.opacity(0.25))
}
#endif
