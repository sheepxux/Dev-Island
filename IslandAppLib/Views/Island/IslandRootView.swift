import SwiftUI
import IslandCore

/// Unified root view for the bar ⇄ panel morph. Always rendered inside a
/// single `IslandWindow` whose frame is sized to the largest possible
/// state (panel + shadow padding); the visible silhouette is a SINGLE
/// `NotchPanelShape` whose width / height / corner radius are bound to
/// `IslandCoordinator.shared.mode` (and a local `isHovering` state). When
/// the coordinator flips mode it does so inside `withAnimation(.spring)`,
/// so SwiftUI interpolates every dependent value — the same mechanism
/// that makes the bar's hover-widen feel buttery.
///
/// One shape morphing == no cross-fade between two windows. Bar content
/// (status dot + count) and panel content (header / list / footer) ride
/// that shape (`IslandMorphSurface`, `IslandBloom`): the panel's content
/// comes into focus as the surface opens over it, and the bar's words
/// dissolve. All three are on the animation that changes the mode, so
/// nothing can arrive ahead of or behind the surface.
struct IslandRootView: View {
    private enum VisualPhase: Equatable {
        case collapsed
        case expanding
        case expanded
        case collapsing
    }

    let baseLayout: NotchMetrics.Layout
    /// Width of the host NSWindow's content view. The silhouette is
    /// centered horizontally inside this width, so we need it to compute
    /// the silhouette's rect for click-through hit-testing.
    let containerWidth: CGFloat
    /// Display › Panel Size, as the host window fitted it to its screen.
    var panelSize: IslandPanelSize = .standard
    /// Notifies the host NSWindow when the silhouette's bounding rect
    /// changes (mode flip, hover widen). The window's
    /// `ClickThroughHostingView` uses the rect to pass clicks through
    /// any transparent area outside the silhouette — without this the
    /// 408pt-tall window swallows clicks across the upper-middle of
    /// the screen.
    var onSilhouetteRectChanged: ((CGRect) -> Void)? = nil
    /// Tells the host window what is going on, so it can keep the island
    /// out of sight while nothing is (`IslandVisibility`).
    var onPresenceChanged: ((IslandPresence) -> Void)? = nil

    private let coordinator = IslandCoordinator.shared
    /// Sessions the user put away from under the pointer.
    private let hiddenSessions = HiddenSessions.shared
    @State private var isHovering = false
    /// Whether the pointer is over the island, in either mode: when a hold
    /// on the open panel ends while the pointer is elsewhere, the collapse
    /// the user was owed still happens.
    @State private var pointerIsOverIsland = false
    @State private var store = TaskStore.shared
    /// The checkout each live session runs in, for the live strip's
    /// context line. Rows share the same cache.
    @State private var branchCache = ProjectBranchCache.shared
    /// Intrinsic height the panel content reports through
    /// `PanelContentHeightKey`. Drives `expandedHeight` so the silhouette
    /// morphs to the task list instead of a fixed guess.
    @State private var panelContentHeight: CGFloat = 0
    /// Whether the panel's content is meant to be seen. With motion, what
    /// is drawn follows `mode` through `IslandBloom`, which keeps the full
    /// task layout invisible while the surface is still nearly a bar. Under
    /// Reduce Motion the mode changes without an animation, so this carries
    /// the content's fade instead.
    @State private var panelContentVisible = false
    /// True once a collapse is over. The panel stays in the tree to report
    /// its height, but drops what it retains and carries no blur filter.
    @State private var panelContentHidden = true
    /// Continuous point-matrix loops and row/header clocks start only after
    /// the silhouette morph settles. Keeping this distinct from visibility
    /// avoids installing up to 189 keyframe animations in the critical first
    /// frames of a 20-session expansion.
    @State private var panelEffectsLive = false
    @State private var panelRevealID = UUID()
    /// AppKit hit-testing cannot read SwiftUI's in-flight presentation
    /// frame. This explicit phase keeps it honest: expanding
    /// claims the panel's region at once but its controls stay inert until
    /// the surface turns at the far end of its overshoot
    /// (`Motion.islandMorphInteractiveDelay`); collapsing makes the
    /// disappearing body click-through at once. The panel's shadow is not
    /// part of this: the surface casts it and it follows the morph.
    @State private var visualPhase: VisualPhase = .collapsed
    /// The glow a state lit on the compact island's edge, fading out.
    @State private var edgeFlashColor: Color?
    @State private var edgeFlashStrength: Double = 0
    @State private var edgeFlashID = UUID()
    @State private var visualPhaseID = UUID()
    @State private var reportedPanelHeight = NotchMetrics.panelMinHeight
    @State private var panelHitRegionID = UUID()
    /// Advances only when a recent completion's short foreground window
    /// expires. This avoids a permanent one-second root timeline while still
    /// returning the compact island to live Running work at the exact gate.
    @State private var presentationNow = Date.now
    /// Invalidates a pending completion-expiry callback when the foreground
    /// candidate changes. Keep this scheduling on the main dispatch queue:
    /// older builds repeatedly aborted inside Swift Concurrency task teardown
    /// after sleeping from this root animation view.
    @State private var presentationRefreshID = UUID()
    @State private var nativeQuestionAttention = NativeQuestionAttentionTracker()
    @State private var openClawQuestionAttention = NativeQuestionAttentionTracker()
    @State private var codexApprovalAttention = CodexNativeApprovalAttentionTracker()
    @State private var hermesApprovalAttention = HermesApprovalAttentionTracker()
    @State private var openClawApprovalAttention = OpenClawApprovalPresentationAttentionTracker()
    @State private var observedHookRequestIDs: Set<UUID> = []
    @State private var nativeQuestionReceiptOwner = UUID()
    @State private var pendingRequestHoldOwner = UUID()
    @State private var nativeAppHandoff = NativeAppHandoffState()
    @State private var navigationFailure: IslandNavigationFailure?
    @State private var navigationFailureOwner: UUID?
    @AppStorage(TaskNotificationPreferences.autoExpandQuestionsKey)
    private var autoExpandQuestions = true
    @AppStorage(IslandClickJump.preferenceKey)
    private var clickJumps = IslandClickJump.defaultValue
    @AppStorage(IdleSessionCleanup.preferenceKey)
    private var idleCleanupMinutes = IdleSessionCleanup.defaultMinutes
    @AppStorage(TaskNotificationPreferences.autoExpandAttentionKey)
    private var autoExpandAttention = true
    @AppStorage(IslandOutputSpeed.preferenceKey)
    private var showsOutputSpeed = IslandOutputSpeed.defaultValue
    @AppStorage(IslandHoverOpen.preferenceKey)
    private var hoverOpen = IslandHoverOpen.defaultValue.rawValue
    /// The pending open of a pointer that came to rest on the bar. A new
    /// entry, a departure or any open supersedes it.
    @State private var hoverOpenID: UUID?
    @AppStorage(IslandSessionCardDetails.projectNameKey) private var cardShowsProjectName = true
    @AppStorage(IslandSessionCardDetails.branchKey) private var cardShowsBranch = true
    @AppStorage(IslandSessionCardDetails.modelKey) private var cardShowsModel = true
    @AppStorage(IslandSessionCardDetails.effortKey) private var cardShowsEffort = true
    @AppStorage(IslandSessionCardDetails.subagentsKey) private var cardShowsSubagents = true
    @AppStorage(IslandSessionCardDetails.activityKey) private var cardShowsActivity = true
    @AppStorage(IslandSessionCardDetails.terminalKey) private var cardShowsTerminal = true
    @AppStorage(IslandCompletionCardHeight.key)
    private var completionCardHeight = IslandCompletionCardHeight.defaultHeight
    private var cardDetails: IslandSessionCardDetails {
        IslandSessionCardDetails(
            showsProjectName: cardShowsProjectName, showsBranch: cardShowsBranch, showsModel: cardShowsModel,
            showsEffort: cardShowsEffort, showsSubagents: cardShowsSubagents, showsActivity: cardShowsActivity,
            showsTerminal: cardShowsTerminal)
    }
    /// Display › Show Usage on the Collapsed Island, and what it draws
    /// from: the two opt-in usage controllers, read, never driven.
    @AppStorage(IslandBarUsage.preferenceKey)
    private var showsBarUsage = IslandBarUsage.defaultValue
    @AppStorage(UsagePreferences.alertThresholdKey)
    private var usageAlertThreshold = UsagePreferences.defaultThreshold
    @AppStorage(UsageValueMode.preferenceKey)
    private var usageValueModeRaw = UsageValueMode.defaultValue.rawValue
    @AppStorage(UsagePreferredProvider.preferenceKey)
    private var usagePreferredProviderRaw = UsagePreferredProvider.defaultValue.rawValue
    @State private var codexUsage = AgentUsageController.shared
    @State private var claudeUsage = ClaudeUsageController.shared
    @State private var antigravityUsage = StatusLineUsageController.antigravity
    @AppStorage(IslandPanelLook.preferenceKey)
    private var panelLook = IslandPanelLook.defaultValue.rawValue
    @AppStorage(IslandGlassLevel.preferenceKey)
    private var glassLevel = IslandGlassLevel.defaultValue.rawValue
    @AppStorage(IslandGlassReadability.preferenceKey)
    private var glassReadability = IslandGlassReadability.defaultValue.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.devIslandLanguage) private var language

    private var mode: IslandCoordinator.Mode { coordinator.mode }

    // MARK: - Body

    var body: some View {
        let presentation = IslandPresentationSnapshot(
            tasks: visibleTasks,
            pendingActionRequests: visibleRequests,
            now: presentationNow
        )
        let compact = compactGeometry(presentation)
        // VStack + trailing Spacer rather than a ZStack(.top) wrapper so the
        // shape is glued to the window's top edge by stack semantics, not by
        // an alignment hint. The hint version had a brief frame during the
        // spring expand where the morphing shape would sit a few pt below
        // the menu bar before snapping up — looked like a "gap" above the
        // panel as it popped out.
        VStack(spacing: 0) {
            shapeWithContent(presentation, compact)
            Spacer(minLength: 0)
        }
        .environment(\.islandPanelSize, panelSize)
        .environment(\.islandSessionCardDetails, cardDetails)
        .environment(\.islandCompletionCardHeight,
                     CGFloat(IslandCompletionCardHeight.sanitized(completionCardHeight)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: reportedSilhouetteRect(compact), initial: true) { _, new in
            onSilhouetteRectChanged?(new)
        }
        .onChange(of: presence(presentation), initial: true) { _, new in
            onPresenceChanged?(new)
        }
        .onChange(of: barSnapshot(presentation, compact), initial: true) { _, new in
            IslandBarMirror.shared.snapshot = new
        }
        .onChange(of: hiddenSessions.signature(store.tasks)) { _, _ in
            hiddenSessions.reconcile(store.tasks)
        }
        .onChange(of: presentation.summary) { old, new in
            flashEdge(after: old, new)
        }
        // When the panel collapses back, force the bar to idle. Without
        // this `isHovering` would stay `true` from the click-to-expand
        // moment (because handleHover doesn't update it during expanded
        // mode), and the bar would land in the hover-widened state. The
        // contract the user wants: hover affordance only fires for an
        // actual mouse-over after collapse, not as a leftover from before.
        .onChange(of: mode, initial: true) { _, newMode in
            invalidateNavigationPresentation()
            synchronizeVisualPhase(with: newMode)
            synchronizePanelContent(with: newMode)

            // The idle panel shows today's numbers; refresh them on each
            // expansion instead of polling while the island is collapsed.
            if newMode == .expanded {
                Task {
                    await store.refreshTodayActivity()
                    await store.refreshReportingHealth()
                }
            }

            if newMode == .collapsed, isHovering {
                withAnimation(IslandCoordinator.modeAnimation(expanding: false)) {
                    isHovering = false
                }
            }

        }
        .onChange(of: nextRecentResultExpiry, initial: true) { _, expiry in
            schedulePresentationRefresh(at: expiry)
        }
        .onChange(of: PendingRequestReminderSnapshot.current(), initial: true) { _, _ in
            TaskNotifier.shared.refreshFollowUpReminders()
        }
        .onChange(of: attentionPresentation.currentIDs) { _, _ in
            invalidateNavigationPresentation()
        }
        .onChange(of: coordinator.explicitRevealIntent?.id) { _, newID in
            if newID != nil { invalidateNavigationPresentation() }
        }
        // The session switcher let go on a session: go there as a click on
        // its row would.
        .onChange(of: coordinator.sessionJumpRequest?.id) { _, newID in
            guard newID != nil, let target = coordinator.sessionJumpRequest?.target else { return }
            // Every session, also one put away from the island: the
            // switcher lists those too.
            if let task = (coordinator.tutorialDemo?.tasks ?? store.tasks).first(where: { $0.identity == target }) {
                handleTaskTap(task)
            } else {
                coordinator.collapse()
            }
        }
        .onDisappear {
            invalidateNavigationPresentation()
            coordinator.setAutomaticCollapseSuppressed(false, owner: nativeQuestionReceiptOwner)
            coordinator.setAutomaticCollapseSuppressed(false, owner: pendingRequestHoldOwner)
        }
        .alert(navigationFailure?.title(language: language)
            ?? L10n.string("Unable to open app", language: language), isPresented: Binding(
            get: { navigationFailure != nil },
            set: { if !$0 { dismissNavigationFailure() } }
        )) {
            Button(L10n.string("Close", language: language), role: .cancel) { dismissNavigationFailure() }
        } message: {
            Text(navigationFailure?.message(language: language) ?? "")
        }
    }

    @MainActor
    private func openApprovalApp(named name: String, operation: @escaping @MainActor () async -> Bool) {
        openDestination(failure: .nativeApp(name)) {
            await operation() ? .handoffRequested : .unavailable
        }
    }

    @MainActor
    private func openDestination(failure: IslandNavigationFailure,
                                 operation: @escaping @MainActor () async -> TaskNavigationResult) {
        guard let request = nativeAppHandoff.begin() else { return }
        dismissNavigationFailure()
        coordinator.setAutomaticCollapseSuppressed(true, owner: request.id)
        let operationTask = Task { @MainActor in
            defer { coordinator.clearNavigationCancellation(owner: request.id) }
            guard !Task.isCancelled, nativeAppHandoff.isCurrent(request), coordinator.mode == .expanded else {
                _ = nativeAppHandoff.finish(request)
                coordinator.setAutomaticCollapseSuppressed(false, owner: request.id)
                return
            }
            let result = await operation()
            let outcome = nativeAppHandoff.finish(request, result: Task.isCancelled ? .cancelled : result)
            guard outcome != .ignore, coordinator.mode == .expanded else {
                coordinator.setAutomaticCollapseSuppressed(false, owner: request.id)
                return
            }
            switch outcome {
            case .handOff:
                coordinator.setAutomaticCollapseSuppressed(false, owner: request.id)
                coordinator.clearHighlight()
                NotificationCenter.default.post(name: .islandActivationHandedOff, object: nil)
                coordinator.collapse()
            case .showFailure:
                // Keep the current editor/draft and its island available;
                // dismissing the alert releases this separate collapse hold.
                navigationFailureOwner = request.id
                navigationFailure = failure
            case .ignore: break
            }
        }
        nativeAppHandoff.attach(operationTask, to: request)
        coordinator.setNavigationCancellation(owner: request.id) { operationTask.cancel() }
    }

    private func dismissNavigationFailure() {
        navigationFailure = nil
        if let owner = navigationFailureOwner {
            coordinator.setAutomaticCollapseSuppressed(false, owner: owner)
            navigationFailureOwner = nil
        }
    }

    private func invalidateNavigationPresentation() {
        if let request = nativeAppHandoff.invalidatePresentation() {
            coordinator.clearNavigationCancellation(owner: request.id)
            coordinator.setAutomaticCollapseSuppressed(false, owner: request.id)
        }
        dismissNavigationFailure()
    }

    /// Bounding rect of the visible silhouette in the host's contentView
    /// coordinate space (top-left origin, matching SwiftUI). The
    /// silhouette is centered horizontally inside `containerWidth` and
    /// glued to the top of the VStack, so x = (container - shape) / 2,
    /// y = 0. Used by `ClickThroughHostingView.visibleRegion` to make
    /// clicks outside this rect pass through to the window below.
    private func silhouetteRect(_ compact: CompactGeometry) -> CGRect {
        let w = shapeWidth(compact)
        let h = shapeHeight(compact)
        let x = (containerWidth - w) / 2
        return CGRect(x: x, y: 0, width: w, height: h)
    }

    /// Hit region reported to AppKit while geometry animates. We cannot
    /// observe every interpolated SwiftUI frame, so the region jumps to the
    /// silhouette the morph is heading for: on expand it is the panel from
    /// the first frame (the panel's own controls stay inert until
    /// `.expanded`, so an early click is swallowed rather than misdelivered,
    /// and the Welcome tour's plate can ride the same morph), on collapse it
    /// is the compact bar at once so the disappearing body is click-through.
    private func reportedSilhouetteRect(_ compact: CompactGeometry) -> CGRect {
        switch visualPhase {
        case .collapsed:
            return silhouetteRect(compact)
        case .expanding, .expanded:
            return rect(width: panelWidth, height: reportedPanelHeight)
        case .collapsing:
            // The click that initiated collapse already reached its target.
            // Let subsequent clicks pass through the disappearing panel
            // instead of swallowing them in a now non-interactive region.
            return rect(width: compact.width, height: compact.height)
        }
    }

    private func rect(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: (containerWidth - width) / 2, y: 0, width: width, height: height)
    }

    /// The single morphing shape with all overlaid content. Sized to the
    /// current mode dimensions; SwiftUI interpolates `width`, `height`,
    /// `cornerRadius` between renders that happen inside `withAnimation`.
    private func shapeWithContent(
        _ presentation: IslandPresentationSnapshot,
        _ compact: CompactGeometry
    ) -> some View {
        let spatial = Motion.allowsSpatialFeedback(reduceMotion)
        return IslandMorphSurface(
            surface: IslandOutline(
                width: shapeWidth(compact),
                height: shapeHeight(compact),
                cornerRadius: cornerRadius(compact)
            ),
            compact: IslandOutline(
                width: compact.width,
                height: compact.height,
                cornerRadius: compact.cornerRadius
            ),
            // With motion this is the mode itself, so it is animated by the
            // very transaction that moves the outline. Under Reduce Motion
            // that transaction carries no animation and the fade has its own.
            progress: (spatial ? mode == .expanded : panelContentVisible) ? 1 : 0,
            showsBar: mode == .collapsed,
            moves: spatial,
            panelBlurs: !panelContentHidden,
            borderWidth: InterfaceContrastPolicy.borderWidth(
                increased: InterfaceContrastPolicy.usesIncreasedContrast(accessibilityContrast),
                standard: 0.5
            ),
            shoulderRadius: shoulderRadius,
            compactShoulderRadius: baseLayout.hasNotch ? 0 : NotchMetrics.syntheticShoulderRadius,
            glass: panelGlass,
            // From the moment the panel starts to open until it has closed:
            // the bar's black covers the glass whole at either end.
            drawsGlass: !panelContentHidden,
            edgeGlow: edgeGlow(presentation)
        ) {
            NotchPanelView(
                tasks: presentation.tasks,
                manusConnectionStatus: store.connectionStatus,
                localAgentStatus: store.localHookServiceStatus,
                apiKeyStatus: store.apiKeyStatus,
                layout: baseLayout,
                highlightedTask: coordinator.highlightedTask,
                pendingActionRequests: visibleRequests,
                lapsedActionRequests: coordinator.tutorialDemo == nil ? store.lapsedActionRequests : [],
                onDismissLapsedRequest: { store.dismissLapsedActionRequest($0) },
                nativeQuestions: coordinator.tutorialDemo == nil ? store.codexQuestions : nil,
                openClawQuestions: coordinator.tutorialDemo == nil ? store.openClawQuestions : nil,
                onOpenOpenClawQuestion: { groupID in
                    openApprovalApp(named: "OpenClaw") {
                        await store.openOpenClawApproval(sessionKey: store.openClawQuestionService.sessionKey(groupID: groupID))
                    }
                },
                onOpenNativeQuestion: { conversationID in
                    openApprovalApp(named: "Codex") {
                        store.openCodexQuestion(conversationID: conversationID)
                    }
                },
                hermesApprovals: coordinator.tutorialDemo == nil ? store.hermesApprovals : nil,
                onOpenHermesApproval: { sessionID in
                    openApprovalApp(named: "Hermes") {
                        await store.openHermesApproval(sessionID: sessionID)
                    }
                },
                onHermesApprovalResponse: { entryID, revision, choice in
                    await store.respondToHermesApproval(entryID: entryID, revision: revision, choice: choice)
                },
                openClawApprovals: coordinator.tutorialDemo == nil ? store.openClawApprovals : nil,
                onOpenOpenClawApproval: { sessionKey in
                    openApprovalApp(named: "OpenClaw") {
                        await store.openOpenClawApproval(sessionKey: sessionKey)
                    }
                },
                onOpenClawApprovalResponse: { entryID, revision, choice in
                    await store.respondToOpenClawApproval(entryID: entryID, revision: revision, choice: choice)
                },
                onNavigation: invalidateNavigationPresentation,
                onRequestsHandled: {
                    guard coordinator.mode == .expanded, coordinator.tutorialDemo == nil,
                          nativeQuestionPresentation.pendingCount == 0,
                          openClawQuestionPresentation.pendingCount == 0,
                          codexApprovalEntries.isEmpty,
                          !hermesApprovalEntries.contains(where: { !HermesApprovalPresentation.isReceipt($0) }),
                          !openClawApprovalEntries.contains(where: { !OpenClawApprovalPresentation.isReceipt($0) }),
                          visibleRequests.isEmpty,
                          !visibleTasks.contains(where: { $0.status == .waiting }) else { return false }
                    coordinator.collapse()
                    return true
                },
                onAutomaticCollapseSuppressionChanged: { isVisible in
                    coordinator.setAutomaticCollapseSuppressed(isVisible, owner: nativeQuestionReceiptOwner)
                },
                onPendingRequestHoldChanged: { holds in
                    coordinator.setAutomaticCollapseSuppressed(holds, owner: pendingRequestHoldOwner)
                    // The pointer left while a request held the panel open:
                    // once none does, it folds as it would have. A panel the
                    // island opened by itself was never armed to.
                    if !holds, !pointerIsOverIsland { coordinator.scheduleCollapse() }
                },
                hiddenSessionCount: coordinator.tutorialDemo == nil ? hiddenSessions.hiddenCount(in: store.tasks) : 0,
                onHideSession: coordinator.tutorialDemo == nil ? { hiddenSessions.hide($0) } : nil,
                onShowHiddenSessions: { hiddenSessions.showAll() },
                rowTapJumps: clickJumps,
                onTaskTap: handleTaskTap,
                onActionDecision: decide,
                onActionAcceptRule: acceptSuggestedRule,
                onActionDenyWithReason: denyWithReason,
                onQuestionAnswer: answer,
                onActionDefer: deferToAgent,
                onSettingsTap: handleSettingsTap,
                onConnectTap: handleConnectTap,
                onHistoryTap: handleHistoryTap,
                drawsBackdrop: false,
                presentationState: presentation.state,
                presentationSummary: presentation.summary,
                presentationFamilies: presentation.families,
                codexCompletionRecaps: coordinator.tutorialDemo == nil && store.codexCompletionRecapsEnabled
                    ? store.codexCompletionRecaps : [:],
                codexTaskChecklists: coordinator.tutorialDemo == nil && store.codexTaskChecklistsEnabled
                    ? store.codexTaskChecklists : [:],
                sessionModels: coordinator.tutorialDemo == nil ? store.codexSessionModels : [:],
                sessionOutputSpeeds: showsOutputSpeed && coordinator.tutorialDemo == nil
                    ? store.codexSessionOutputSpeeds : [:],
                focusesAttention: coordinator.focusesAttention && coordinator.tutorialDemo == nil,
                resultFocus: coordinator.tutorialDemo == nil ? coordinator.briefRevealFocus : nil,
                // The panel stays in the tree while collapsed so it can keep
                // reporting the height the silhouette morphs to. Continuous
                // effects remain paused until the surface has settled.
                isLive: panelEffectsLive,
                isPanelHidden: panelContentHidden,
                todaySummary: panelTodaySummary,
                showsUsageInsights: coordinator.tutorialDemo == nil,
                reportingNotice: panelReportingNotice,
                showsFooter: panelGlass?.fades == true
            )
                .allowsHitTesting(panelContentVisible && visualPhase == .expanded)
                // The decision keys belong to this panel alone, and not to
                // the example requests of the Welcome tour.
                .environment(\.islandDecisionKeysLive, coordinator.tutorialDemo == nil)
        } bar: {
            collapsedBarContent(presentation, compact)
        }
        // The island resizes around its words while it is compact, and
        // must never switch the bar ⇄ panel morph off: see the modifier.
        .islandCompactResize(following: compact, isCompact: mode == .collapsed, moves: spatial)
        .contentShape(silhouette(compact))
        .onHover(perform: handleHover)
        .onTapGesture(perform: handleTap)
        .onPreferenceChange(PanelContentHeightKey.self) { height in
            // Sub-point deltas are layout noise; reacting to them would
            // feed the measurement back into the frame it measures.
            guard abs(height - panelContentHeight) > 0.5 else { return }
            // Animate only while the panel is on screen — a task arriving
            // while collapsed should just resize the hidden layout so the
            // next expand lands at the right height in one spring.
            if mode == .expanded {
                synchronizePanelHitRegion(toContentHeight: height)
                if reduceMotion {
                    panelContentHeight = height
                } else {
                    withAnimation(Motion.layout) {
                        panelContentHeight = height
                    }
                }
            } else {
                panelContentHeight = height
                reportedPanelHeight = panelSize.panelHeight(forContentHeight: height)
            }
        }
        .onChange(
            of: store.pendingActionRequests.map(\.id),
            initial: true
        ) { _, requestIDs in
            let currentIDs = Set(requestIDs)
            let newIDs = currentIDs.subtracting(observedHookRequestIDs)
            observedHookRequestIDs = currentIDs
            guard let request = store.pendingActionRequests.first(where: { newIDs.contains($0.id) }),
                  opensByItself(for: request.taskIdentity, isQuestion: request.kind == .question) else { return }
            coordinator.expandForAttention(highlighting: request.taskIdentity)
        }
        .onChange(of: nativeQuestionPresentation, initial: true) { _, snapshot in
            guard let conversationID = nativeQuestionAttention.consume(snapshot) else { return }
            let identity = TaskIdentity(source: "codex", id: conversationID)
            guard opensByItself(for: identity, isQuestion: true) else { return }
            coordinator.expandForAttention(highlighting: identity)
        }
        .onChange(of: openClawQuestionPresentation, initial: true) { _, snapshot in
            guard let session = openClawQuestionAttention.consume(snapshot) else { return }
            let identity = TaskIdentity(source: "openclaw", id: session)
            guard opensByItself(for: identity, isQuestion: true) else { return }
            coordinator.expandForAttention(highlighting: identity)
        }
        .onChange(of: codexApprovalEntries, initial: true) { _, entries in
            guard let identity = codexApprovalAttention.consume(entries), opensByItself(for: identity) else { return }
            coordinator.expandForAttention(highlighting: identity)
        }
        .onChange(of: HermesApprovalAttentionSnapshot(entries: hermesApprovalEntries), initial: true) { _, snapshot in
            guard let identity = hermesApprovalAttention.consume(snapshot), opensByItself(for: identity) else { return }
            coordinator.expandForAttention(highlighting: identity)
        }
        .onChange(of: OpenClawApprovalPresentationAttentionSnapshot(entries: openClawApprovalEntries,
            isConnectionReady: store.openClawApprovals.connectionState == .ready), initial: true) { _, snapshot in
            guard let candidate = openClawApprovalAttention.consume(snapshot),
                  opensByItself(for: candidate.taskIdentity) else { return }
            if let identity = candidate.taskIdentity { coordinator.expandForAttention(highlighting: identity) }
            else { coordinator.expandForAttention() }
        }
    }

    /// Whether a new request may open the panel: the user wants requests to
    /// open it, the session's own app is not already in front
    /// (`SmartSuppression`), and this is not a quiet scene (`QuietScenes`).
    /// The request itself is shown either way.
    private func opensByItself(for identity: TaskIdentity?, isQuestion: Bool = false) -> Bool {
        IslandAutomaticExpansionPolicy.opensForRequest(isQuestion: isQuestion, attention: autoExpandAttention,
                                                       questions: autoExpandQuestions)
            && !QuietScenes.isActive()
            && !SmartSuppression.suppressesAutomaticOpen(for: identity, in: store.tasks, occasion: .request)
    }

    // MARK: - Silhouette

    /// The shape the pointer sees: the one `IslandMorphSurface` draws and
    /// clips with, so hit-testing stays in lockstep with it as it morphs.
    private func silhouette(_ compact: CompactGeometry) -> NotchPanelShape {
        IslandMorphSurface<EmptyView, EmptyView>.silhouette(cornerRadius: cornerRadius(compact))
    }

    // MARK: - Geometry (mode + hover dependent — animated by withAnimation)

    /// The compact island's size and what it says, decided once per render
    /// so the silhouette, its clip, the hit region and the content agree.
    /// With nothing to report it is the bar; with a live session it is the
    /// band plus the two-line strip, sized to the longer line.
    struct CompactGeometry: Equatable {
        var live: IslandLiveActivityPresentation?
        var width: CGFloat
        var height: CGFloat
        var cornerRadius: CGFloat
    }

    private func compactGeometry(_ presentation: IslandPresentationSnapshot) -> CompactGeometry {
        let layout = barLayoutForContent
        let live = liveActivity(for: presentation)
        let radius = baseLayout.hasNotch ? NotchMetrics.cornerRadius : NotchMetrics.syntheticCornerRadius
        let state = barState(presentation)
        let source = barSource(for: presentation)
        let usage = barUsage(state: state, source: source)
        let leading = IslandBarMetrics.leadingWidth(
            showsIdentity: NotchBarView.showsAgentIdentity(state: state,
                attentionCount: attentionPresentation.count, source: source, hasNotch: baseLayout.hasNotch),
            source: source, state: state, usage: usage)
        let trailing = IslandBarMetrics.trailingWidth(total: presentation.summary.total,
            showsBell: NotchBarView.showsBell(state: state),
            showsResultDot: NotchBarView.shownResultMark(resultMark(presentation), state: state,
                                                         usageLeads: usage != nil) != nil,
            waitingCapsuleCount: NotchBarView.waitingCapsuleCount(
                state: state, attentionCount: attentionPresentation.count,
                waitingSessions: presentation.summary.waiting, layout: layout),
            countLabel: NotchBarView.countLabel(total: presentation.summary.total, state: state,
                                                layout: layout, language: language))
        let center = IslandBarMetrics.centerWidth(centerStatus(live, state: state, source: source),
            reservesToolCallWidth: live?.centerIsToolCall == true || waitingLine != nil,
            maximum: IslandBarMetrics.maxCenterWidth(for: layout))
        // Nothing to show: the bar, or on a notched display the notch alone.
        guard leading > 0 || trailing > 0 else {
            return CompactGeometry(live: live,
                                   width: layout.collapsedWidth(showsSession: collapsedShowsSession),
                                   height: layout.barHeight, cornerRadius: radius)
        }
        return CompactGeometry(live: live,
                               width: IslandBarMetrics.width(leading: leading, center: center,
                                                             trailing: trailing, for: layout,
                                                             panelSize: panelSize),
                               height: layout.barHeight, cornerRadius: radius)
    }

    /// The usage window the collapsed island shows in place of the light
    /// and the status line; none while something waits, or in the tour.
    private func barUsage(state: BarState, source: String?) -> IslandBarUsage? {
        guard showsBarUsage, coordinator.tutorialDemo == nil else { return nil }
        return IslandBarUsage.shown(
            isOn: true, state: state,
            showsIdentity: NotchBarView.showsAgentIdentity(state: state,
                attentionCount: attentionPresentation.count, source: source, hasNotch: baseLayout.hasNotch),
            readings: IslandBarUsage.readings(codex: codexUsage, claude: claudeUsage,
                                              antigravity: antigravityUsage),
            threshold: usageAlertThreshold, activeSource: source,
            preferredSource: UsagePreferredProvider.stored(usagePreferredProviderRaw).source,
            mode: UsageValueMode.stored(usageValueModeRaw))
    }

    /// The short status centred in a capsule without a notch; none beside
    /// a notch, beside the waiting Agent's name, beside usage, or while idle.
    private func centerStatus(_ live: IslandLiveActivityPresentation?, state: BarState, source: String?) -> String? {
        guard !baseLayout.hasNotch, state != .idle, barUsage(state: state, source: source) == nil,
              !NotchBarView.showsAgentIdentity(state: state, attentionCount: attentionPresentation.count,
                                               source: source, hasNotch: baseLayout.hasNotch) else { return nil }
        // While something waits, the centre says what: the command to
        // approve, as Vibe Island shows on a display without a notch.
        return waitingLine ?? live?.centerLine
    }

    /// The first pending item in one short line ("Bash: npm test"), when it
    /// has one.
    private var waitingLine: String? {
        attentionPresentation.items.first?.compactLine
    }

    /// The state the bar shows: waiting whenever anything waits on the user.
    private func barState(_ presentation: IslandPresentationSnapshot) -> BarState {
        attentionPresentation.count == 0 ? presentation.state : .waiting
    }

    /// The Agent the bar reports on: the first pending request's, else the
    /// primary session's.
    private func barSource(for presentation: IslandPresentationSnapshot) -> String? {
        attentionPresentation.items.first?.taskIdentity?.source ?? presentation.primaryTask?.source
    }

    /// The lines under the band: about the request the bar names, else
    /// the primary session. Nothing while idle, so the island stays a bar.
    private func liveActivity(for presentation: IslandPresentationSnapshot) -> IslandLiveActivityPresentation? {
        let attention = attentionPresentation
        let reporting = attention.items.first?.taskIdentity
        let task = reporting.flatMap { identity in presentation.tasks.first { $0.identity == identity } }
            ?? presentation.primaryTask
        return IslandLiveActivityPresentation.make(
            task: task,
            state: attention.count == 0 ? presentation.state : .waiting,
            needsYou: attention.count > 0,
            pendingCount: attention.count,
            branch: task.flatMap { branchCache.branch(forTaskURL: $0.taskURL) },
            language: .sessionStatus
        )
    }

    private func shapeWidth(_ compact: CompactGeometry) -> CGFloat {
        switch mode {
        case .collapsed:
            return compact.width
        case .expanded:
            return panelWidth
        }
    }

    private func shapeHeight(_ compact: CompactGeometry) -> CGFloat {
        switch mode {
        case .collapsed:
            return compact.height
        case .expanded:
            return expandedHeight
        }
    }

    private func cornerRadius(_ compact: CompactGeometry) -> CGFloat {
        // Smoothly interpolate corner radius between bar (~11), live island
        // (16) and panel (22) as the morph progresses — `withAnimation`
        // handles the lerp.
        if mode == .expanded {
            return NotchMetrics.panelCornerRadius
        }
        return compact.cornerRadius
    }

    /// The flare of the top corners: the bar's, or the open panel's wider
    /// one. The animation that changes the mode carries it between the two.
    private var shoulderRadius: CGFloat {
        guard !baseLayout.hasNotch else { return 0 }
        return mode == .expanded ? NotchMetrics.panelShoulderRadius : NotchMetrics.syntheticShoulderRadius
    }

    private var panelWidth: CGFloat {
        panelSize.panelWidth(for: baseLayout)
    }

    /// Height of the expanded panel, driven by what the content actually
    /// measures. Clamped on both ends: the floor keeps a transient zero
    /// measurement from collapsing the silhouette mid-morph, the ceiling
    /// keeps the panel inside the host window's container.
    private var expandedHeight: CGFloat {
        panelSize.panelHeight(forContentHeight: panelContentHeight)
    }

    // MARK: - Sub-layouts

    private var barLayoutForContent: NotchMetrics.Layout {
        usesHoverGeometry ? baseLayout.hovered() : baseLayout
    }

    /// Hover remains discoverable through cursor and contrast feedback, but
    /// never changes the capsule's footprint when macOS Reduce Motion is on.
    private var usesHoverGeometry: Bool {
        isHovering && Motion.allowsSpatialFeedback(reduceMotion)
    }

    /// The compact island's two slots: the light, or the waiting Agent,
    /// and the number of sessions. The sprite's loop pauses while the
    /// silhouette is morphing, as the panel's do.
    private func collapsedBarContent(
        _ presentation: IslandPresentationSnapshot,
        _ compact: CompactGeometry
    ) -> some View {
        barSnapshot(presentation, compact).bar(
            drawsBackdrop: false,
            liveIsAnimated: visualPhase == .collapsed,
            liveAccessibilityLabel: compact.live?.accessibilityLabel(language: language)
        )
        // VoiceOver opens the panel as a click does.
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, handleTap)
    }

    /// What the bar is drawn from now. Settings' live preview draws the
    /// same bar from the same values (`IslandBarMirror`).
    private func barSnapshot(
        _ presentation: IslandPresentationSnapshot,
        _ compact: CompactGeometry
    ) -> IslandBarSnapshot {
        IslandBarSnapshot(
            state: barState(presentation),
            summary: presentation.summary,
            title: barTitle(for: presentation),
            attentionCount: attentionPresentation.count,
            source: barSource(for: presentation),
            layout: barLayoutForContent,
            bandWidth: compact.width,
            liveTint: compact.live?.tint ?? .thinking,
            liveIsCompacting: compact.live?.isCompacting ?? false,
            centerStatus: centerStatus(compact.live, state: barState(presentation),
                                       source: barSource(for: presentation)),
            resultMark: resultMark(presentation),
            usage: barUsage(state: barState(presentation), source: barSource(for: presentation))
        )
    }

    /// A result nobody has looked at yet, for the dot before the count.
    private func resultMark(_ presentation: IslandPresentationSnapshot) -> ResultMark? {
        guard coordinator.tutorialDemo == nil else { return nil }
        return CompletionReadMarks.shared.resultMark(in: presentation.families.roots)
    }

    // MARK: - Edge glow

    /// The compact island's halo: steady orange while anything waits on
    /// the user; otherwise a state that appears or finishes lights it once
    /// (blue for a session starting, green for a finish, red for a
    /// failure) and lets it fade.
    private func edgeGlow(_ presentation: IslandPresentationSnapshot) -> IslandEdgeGlow? {
        guard mode == .collapsed else { return nil }
        return IslandEdgeGlow.glow(state: barState(presentation), flashColor: edgeFlashColor,
                                   flashStrength: edgeFlashStrength)
    }

    private func flashEdge(after old: TaskStatusSummary, _ new: TaskStatusSummary) {
        guard let color = IslandEdgeGlow.flashColor(from: old, to: new) else { return }
        let id = UUID()
        edgeFlashID = id
        edgeFlashColor = color
        withAnimation(IslandEdgeGlow.rise) { edgeFlashStrength = 1 }
        // The main-queue scheduler, as the rest of this view's delays: a
        // newer flash replaces this one, so only the latest fades.
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandEdgeGlow.hold) {
            guard edgeFlashID == id else { return }
            withAnimation(IslandEdgeGlow.fade) { edgeFlashStrength = 0 }
        }
    }

    private var collapsedShowsSession: Bool {
        !visibleTasks.isEmpty || attentionPresentation.count > 0
    }

    private func barTitle(
        for presentation: IslandPresentationSnapshot
    ) -> String {
        if attentionPresentation.count > 0 {
            return L10n.string("Needs you", language: .sessionStatus)
        }
        guard let task = presentation.primaryTask else {
            return L10n.string("No sessions")
        }
        return CodexSessionMonitoringPresentation.displayPhase(for: task) ?? task.title
    }

    private var nativeQuestionPresentation: NativeQuestionPresentationSnapshot {
        NativeQuestionPresentationSnapshot(
            entries: coordinator.tutorialDemo == nil ? store.codexQuestions.entries : []
        )
    }

    private var openClawQuestionPresentation: NativeQuestionPresentationSnapshot {
        .init(entries: coordinator.tutorialDemo == nil ? store.openClawQuestions.entries : [])
    }

    private var attentionPresentation: IslandAttentionPresentation {
        IslandAttentionPresentation(tasks: visibleTasks, requests: visibleRequests,
            nativeEntries: coordinator.tutorialDemo == nil
                ? store.codexQuestions.entries + store.openClawQuestions.entries : [],
            hermesEntries: hermesApprovalEntries, openClawEntries: openClawApprovalEntries,
            codexApprovals: codexApprovalEntries, queue: .init())
    }

    private var codexApprovalEntries: [CodexNativeApproval] {
        coordinator.tutorialDemo == nil ? store.codexQuestions.nativeApprovals : []
    }

    private var hermesApprovalEntries: [HermesNativeApprovalEntry] {
        coordinator.tutorialDemo == nil && store.hermesApprovals.isEnabled ? store.hermesApprovals.entries : []
    }

    private var openClawApprovalEntries: [OpenClawApprovalEntry] {
        coordinator.tutorialDemo == nil && store.openClawApprovals.isEnabled ? store.openClawApprovals.entries : []
    }

    private var nextRecentResultExpiry: Date? {
        TaskPresentationPolicy.nextLeadExpiry(in: store.tasks.filter { $0.parentIdentity == nil })
    }

    /// Refresh the ordering exactly when a recent completion stops owning the
    /// compact foreground. A UUID provides cancellation semantics without a
    /// sleeping Swift task: stale callbacks become inert after any state
    /// change and every mutation stays on the main dispatch queue.
    private func schedulePresentationRefresh(at expiry: Date?) {
        let refreshID = UUID()
        presentationRefreshID = refreshID
        guard let expiry else { return }

        let delay = max(0, expiry.timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard presentationRefreshID == refreshID else { return }
            presentationNow = .now
        }
    }

    /// Keep the panel's bookkeeping and its continuous effects in step with
    /// the morph. What the content looks like on the way is not decided
    /// here: with motion it rides the surface (`IslandBloom`), driven by
    /// `mode` on the animation that changed it.
    ///
    /// Collapse stops clocks and loops at once and lets the panel go once
    /// the surface has closed over it and come to rest
    /// (`Motion.islandCollapseDuration`). Expand starts point loops and
    /// duration updates only after the silhouette has come to rest
    /// (`IslandPanelActivityTiming`). The shared token makes rapid
    /// collapse/re-expand sequences interruptible instead of letting an old
    /// delayed callback hide or animate the wrong state.
    private func synchronizePanelContent(with newMode: IslandCoordinator.Mode) {
        let revealID = UUID()
        panelRevealID = revealID

        // These two never ride the morph's animation: one is bookkeeping,
        // and the filter has to be in place while the content is still
        // transparent rather than easing in.
        var immediate = Transaction()
        immediate.animation = nil

        switch newMode {
        case .collapsed:
            panelEffectsLive = false
            let closeDuration: TimeInterval
            if reduceMotion {
                closeDuration = 0.07
                withAnimation(.easeOut(duration: closeDuration)) {
                    panelContentVisible = false
                }
            } else {
                closeDuration = Motion.islandCollapseDuration
                withTransaction(immediate) {
                    panelContentVisible = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + closeDuration) {
                guard panelRevealID == revealID, mode == .collapsed else { return }
                panelContentHidden = true
            }

        case .expanded:
            withTransaction(immediate) {
                panelContentHidden = false
            }
            if reduceMotion {
                panelEffectsLive = true
                withAnimation(.easeOut(duration: 0.12)) {
                    panelContentVisible = true
                }
                return
            }
            withTransaction(immediate) {
                panelContentVisible = true
            }

            DispatchQueue.main.asyncAfter(
                deadline: .now() + IslandPanelActivityTiming.liveEffectsDelay(
                    reduceMotion: false
                )
            ) {
                guard panelRevealID == revealID, mode == .expanded else { return }
                panelEffectsLive = true
            }
        }
    }

    /// Keep AppKit-only effects and the pointer aligned with the SwiftUI
    /// morph. The panel answers when the surface turns at the far end of
    /// its overshoot, not once its spring has stopped: the content is sharp
    /// and what is left is the small return. The change is made there, and
    /// not while the surface is moving, because it re-evaluates the panel.
    /// The bar answers when the surface is nearly its size again, before the
    /// collapse's tail is over (`Motion.islandCollapseInteractiveDelay`).
    /// The UUID makes rapid open/close/open sequences interruptible so an
    /// earlier delayed completion can never publish the wrong hit region.
    private func synchronizeVisualPhase(with newMode: IslandCoordinator.Mode) {
        if newMode == .collapsed, visualPhase == .collapsed { return }
        if newMode == .expanded, visualPhase == .expanded { return }

        let phaseID = UUID()
        visualPhaseID = phaseID

        switch newMode {
        case .collapsed:
            visualPhase = .collapsing
        case .expanded:
            visualPhase = .expanding
        }

        if reduceMotion {
            visualPhase = newMode == .expanded ? .expanded : .collapsed
            return
        }

        let delay = Motion.islandMorphInteractiveDelay(expanding: newMode == .expanded)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard visualPhaseID == phaseID, mode == newMode else { return }
            visualPhase = newMode == .expanded ? .expanded : .collapsed
        }
    }

    /// Preserve the union of old/new panel heights until a dynamic layout
    /// animation settles. This prevents the visible tail of a shrinking list
    /// from becoming click-through before the silhouette reaches its target.
    private func synchronizePanelHitRegion(toContentHeight height: CGFloat) {
        let target = panelSize.panelHeight(forContentHeight: height)
        let regionID = UUID()
        panelHitRegionID = regionID
        reportedPanelHeight = max(reportedPanelHeight, target)

        if reduceMotion {
            reportedPanelHeight = target
            return
        }

        let duration = Motion.layoutDuration
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            guard panelHitRegionID == regionID else { return }
            reportedPanelHeight = target
        }
    }

    /// What the window needs to know to keep the island out of sight.
    private func presence(_ presentation: IslandPresentationSnapshot) -> IslandPresence {
        let open = mode == .expanded || visualPhase != .collapsed
        return IslandPresence(
            // A session resting at its prompt ("Needs input" with no card)
            // is not a reason to cover a full-screen app or to keep an
            // idle island in sight; a request, an approval or a question is.
            needsUser: presentation.tasks.contains(where: {
                    $0.status == .waiting && $0.currentPhase != IslandAutomaticExpansionPolicy.inputPhase
                }) || !visibleRequests.isEmpty
                || nativeQuestionPresentation.pendingCount > 0
                || openClawQuestionPresentation.pendingCount > 0
                || !codexApprovalEntries.isEmpty
                || hermesApprovalEntries.contains(where: { !HermesApprovalPresentation.isReceipt($0) })
                || openClawApprovalEntries.contains(where: { !OpenClawApprovalPresentation.isReceipt($0) }),
            working: presentation.summary.running > 0,
            panelOpen: open,
            briefReveal: open && coordinator.openedAsBriefReveal
        )
    }

    // MARK: - Event handlers

    private func handleHover(_ hovering: Bool) {
        pointerIsOverIsland = hovering
        switch mode {
        case .collapsed:
            guard visualPhase == .collapsed else { return }
            // Hover widens the bar at once (the clickable affordance), and
            // opens it once the pointer has rested there for the chosen
            // time (`IslandHoverOpen`). A pointer passing over on its way to
            // the menu bar leaves before then. The pointing-hand cursor is
            // owned by IslandWindow's mouse poll — NSCursor push/pop from
            // here never worked (AppKit cursorUpdate resets non-key
            // borderless windows to arrow) and leaked stack pushes when a
            // click expanded the panel before the un-hover pop could fire.
            withAnimation(Motion.respectingReducedMotion(reduceMotion, preferred: Motion.hover)) {
                isHovering = hovering
            }
            if hovering {
                scheduleHoverOpen()
            } else {
                hoverOpenID = nil
            }

        case .expanded:
            guard visualPhase == .expanded else { return }
            // Mouse re-entered → cancel pending collapse; mouse left →
            // fold after the short pause (`collapseDelay`).
            if hovering {
                coordinator.armAutomaticCollapse()
                coordinator.cancelCollapse()
            } else {
                coordinator.scheduleCollapse()
            }
        }
    }

    private func handleTap() {
        guard mode == .collapsed,
              visualPhase == .collapsed || visualPhase == .collapsing else {
            // Inner Buttons (TaskCard, gear, connect) consume their own
            // taps; this gesture only fires for the compact bar shell. Keep
            // that shell reversible while the panel is collapsing: AppKit
            // already reports the compact hit region (and its hand cursor),
            // so swallowing this click would make the visible affordance lie.
            return
        }
        // Hand `isHovering` over to the same spring that drives the mode
        // morph. Without this, the hover curve might still be settling when
        // the click fires the mode spring — two curves fight over
        // shapeWidth/Height, and the bar content's
        // layout reflow briefly desyncs from the morphing silhouette,
        // showing as a thin seam at the start of the expand.
        openFromPointer()
    }

    /// A click, or a pointer that came to rest: the panel opens, and may
    /// fold again when the pointer leaves it.
    private func openFromPointer() {
        hoverOpenID = nil
        withAnimation(IslandCoordinator.modeAnimation) {
            isHovering = false
        }
        coordinator.expandFromPointer()
        // With a glass look the island takes the keyboard as it opens, so
        // the system's glass arrives with the panel and not at a later
        // click. Never for an open the island makes by itself.
        if IslandWindowKeyboardFocusPolicy.pointerOpenWantsKeyboard(
            drawsSystemGlass: panelGlass != nil, tutorialIsRunning: coordinator.tutorialDemo != nil
        ) {
            coordinator.onPointerOpenWantsKeyboard?()
        }
    }

    /// The glass under the open panel, or nil for the black island.
    private var panelGlass: IslandGlassStyle? {
        IslandPanelLook.glass(storedLook: panelLook, storedLevel: glassLevel,
                              storedReadability: glassReadability, reduceTransparency: reduceTransparency)
    }

    /// Open once the pointer has rested on the bar. Only a fresh entry
    /// starts this: after the panel folds under a pointer that stayed, the
    /// bar is not hovered again until the pointer leaves and comes back.
    private func scheduleHoverOpen() {
        guard let delay = IslandHoverOpen(storedValue: hoverOpen).delay else { return }
        let id = UUID()
        hoverOpenID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard hoverOpenID == id, isHovering, mode == .collapsed, visualPhase == .collapsed,
                  // The Welcome tour moves the island itself.
                  coordinator.tutorialDemo == nil else { return }
            openFromPointer()
        }
    }

    // MARK: - Visible content

    /// The Welcome tutorial's example content stands in for the store at this
    /// one seam; answers to it are routed back to the tour, never to the
    /// store or an Agent.
    private var visibleTasks: [AgentTask] {
        if let demo = coordinator.tutorialDemo { return demo.tasks }
        // Sessions that went silent while "working" leave the island
        // (`IdleSessionCleanup`), then the ones the user put away.
        // The clock on the wall: `presentationNow` only moves when a recent
        // result stops leading, which can be hours apart.
        return IslandSessionList.shown(store.tasks, now: .now,
                                       idleLimit: IdleSessionCleanup.limit(minutes: idleCleanupMinutes),
                                       hidden: hiddenSessions)
    }

    private var visibleRequests: [AgentActionRequest] {
        coordinator.tutorialDemo?.requests ?? store.pendingActionRequests
    }

    /// Real health lines stay out of the example panel.
    private var panelTodaySummary: String? {
        guard coordinator.tutorialDemo == nil else { return nil }
        return DailyActivityPresentation.summaryLine(store.todayActivity, language: language)
    }

    private var panelReportingNotice: LocalAgentReportingNotice? {
        guard coordinator.tutorialDemo == nil else { return nil }
        return LocalAgentReportingPresentation.notice(
            store.reportingHealth,
            visibleTaskSources: Set(visibleTasks.filter { $0.status == .running || $0.status == .waiting }.map(\.source)),
            language: language
        )
    }

    private func decide(_ requestID: UUID, _ decision: AgentActionDecision) -> Bool {
        if coordinator.recordTutorialDemoResponse(.decision(requestID: requestID, decision)) {
            return true
        }
        return store.respond(to: requestID, decision: decision)
    }

    private func acceptSuggestedRule(_ requestID: UUID, _ rule: AgentPermissionRule) -> Bool {
        // The tour's example requests never carry a rule; should one, it is
        // recorded as the plain allow the tour knows how to follow.
        if coordinator.recordTutorialDemoResponse(.decision(requestID: requestID, .allow)) {
            return true
        }
        return store.respond(to: requestID, acceptingSuggestedRule: rule)
    }

    private func denyWithReason(_ requestID: UUID, _ reason: AgentDenialReason) -> Bool {
        // The tour follows a plain denial; the reason only matters to an Agent.
        if coordinator.recordTutorialDemoResponse(.decision(requestID: requestID, .deny)) {
            return true
        }
        return store.respond(to: requestID, denyingWith: reason)
    }

    private func answer(_ requestID: UUID, _ answers: [AgentQuestionAnswer]) -> Bool {
        if coordinator.recordTutorialDemoResponse(.answers(requestID: requestID, answers)) {
            return true
        }
        return store.respond(to: requestID, answers: answers)
    }

    private func deferToAgent(_ requestID: UUID) {
        if coordinator.recordTutorialDemoResponse(.deferred(requestID: requestID)) {
            return
        }
        _ = store.deferActionRequestToAgent(requestID)
    }

    private func handleTaskTap(_ task: AgentTask) {
        // An example row has nowhere to jump; the tour just learns it was tapped.
        if coordinator.recordTutorialDemoResponse(.taskTapped(task.identity)) {
            return
        }
        invalidateNavigationPresentation()
        CompletionReadMarks.shared.markRead(task.identity)
        openDestination(failure: .session(source: task.source)) {
            await store.navigateToTaskAwaitingHandoff(task)
        }
    }

    private func handleSettingsTap() {
        // Collapse first so the panel doesn't visually compete with the
        // Settings window that's about to open.
        coordinator.collapse()
        // AppDelegate listens for this notification and lazily creates /
        // brings the SettingsWindow to front. Decoupled via Notification
        // so the SwiftUI view doesn't need to know about NSWindow plumbing.
        NotificationCenter.default.post(name: .islandOpenSettingsRequested, object: nil)
    }

    private func handleHistoryTap() {
        coordinator.collapse()
        NotificationCenter.default.post(
            name: .islandOpenSettingsRequested,
            object: nil,
            userInfo: ["showHistory": true]
        )
    }

    private func handleConnectTap() {
        coordinator.collapse()
        NotificationCenter.default.post(name: .islandOpenSettingsRequested, object: nil)
    }
}
