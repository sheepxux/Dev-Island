import IslandCore
import AppKit
import ServiceManagement
import SwiftUI

/// The Welcome coaching card's fixed geometry (`WelcomeTutorialCanvas`): one
/// central column for copy, choices and the primary action. `height` and the
/// island specimen widths stay for the layout tests and offscreen captures
/// that pin them; the specimen itself retired on 2026-09-23 when the tour
/// began showing its example on the real island.
enum OnboardingMetrics {
    static let width: CGFloat = 760
    static let height: CGFloat = 530
    static let windowRadius: CGFloat = 18
    /// Header and footer inset from the window edge.
    static let contentHorizontalPadding: CGFloat = 32
    /// The single column every step's copy, choices and action sit in.
    static let columnWidth: CGFloat = 520
    static let islandCompactWidth: CGFloat = 320
    static let islandRequestWidth: CGFloat = 372
    static let islandCompactHeight: CGFloat = 44
    /// Island radii mirror the real panel: the compact island is a capsule,
    /// the expanded one uses the panel's 22pt corner.
    static let islandRequestRadius: CGFloat = NotchMetrics.panelCornerRadius
}

/// The setup card keeps connection and automatic verification together.
/// Only explicit Agent actions write configuration; optional preferences never
/// block finishing, and activity comes from live Hook receipts rather than history.
struct OnboardingView: View {
    enum Step: Int, CaseIterable, Equatable {
        case connect
    }

    let step: Step
    let onFinish: (_ requestsNotificationAuthorization: Bool) -> Void
    let onExploreIsland: () -> Void
    private let notificationSelection: Binding<Bool>?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language
    @State private var store: TaskStore
    @State private var connectionStates: [String: LocalAgentHookConnectionState]
    @State private var detectedSources: Set<String> = []
    @State private var hasLoadedConnectionStates: Bool
    @State private var connectionErrors: [String: String] = [:]
    @State private var connectionOperation = OnboardingConnectionOperationState()
    @State private var showsOptionalPreferences = false
    @State private var localNotificationSelection = false
    @State private var showsCodexAuthorization = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String?

    @AppStorage(TaskNotificationPreferences.attentionRequiredKey)
    private var attentionRequired = true
    @AppStorage(TaskNotificationPreferences.completionsKey)
    private var completions = false
    @AppStorage(TaskNotificationPreferences.followUpRemindersKey)
    private var followUpReminders = false
    @AppStorage(TaskNotificationPreferences.codexCompletionRemindersKey)
    private var codexCompletionReminders = false

    /// Fixtures bind to an inert store; the App observes the live store.
    init(
        step: Step = .connect,
        onFinish: @escaping (_ requestsNotificationAuthorization: Bool) -> Void,
        onExploreIsland: @escaping () -> Void = {},
        notificationSelection: Binding<Bool>? = nil,
        initialHookSnapshot: LocalAgentHookHealthSnapshot? = nil,
        liveSignalStore: TaskStore? = nil
    ) {
        self.step = step
        self.onFinish = onFinish
        self.onExploreIsland = onExploreIsland
        self.notificationSelection = notificationSelection
        _store = State(initialValue: liveSignalStore ?? TaskStore.shared)
        _connectionStates = State(initialValue: Dictionary(
            uniqueKeysWithValues: initialHookSnapshot?.agents.map {
                ($0.source, $0.state)
            } ?? []
        ))
        _hasLoadedConnectionStates = State(initialValue: initialHookSnapshot != nil)
    }

    private var userSelectedNotifications: Bool {
        get { notificationSelection?.wrappedValue ?? localNotificationSelection }
        nonmutating set {
            if let notificationSelection {
                notificationSelection.wrappedValue = newValue
            } else {
                localNotificationSelection = newValue
            }
        }
    }

    var body: some View {
        connectionsStep
        .frame(width: OnboardingMetrics.columnWidth)
        // The column keeps the card's header/footer insets on both sides so
        // the card reads as one composition (see `WelcomeTutorialCanvas`).
        .padding(.horizontal, OnboardingMetrics.contentHorizontalPadding)
        .foregroundStyle(Palette.Window.ink)
        .onAppear(perform: loadInstalledSources)
        .onChange(of: store.localHookEventSources) { _, _ in loadInstalledSources() }
        .onChange(of: store.hasReceivedCurrentOpenClawPluginActivity) { _, _ in loadInstalledSources() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loadInstalledSources()
        }
        .sheet(isPresented: $showsCodexAuthorization) {
            CodexHookAuthorizationSheet(onAuthorized: loadInstalledSources)
        }
        .onDisappear {
            // Any managed-config write already in progress is allowed to
            // finish atomically, but this departed view no longer owns its
            // result or a late read-only scan.
            connectionOperation.invalidate()
        }
    }

    // MARK: - Connection setup

    /// The brand promise: the logo as drawn, the two-line line from the
    /// installer and the site, and one sentence of what that means.
    private var hero: some View {
        VStack(spacing: 0) {
            BrandLogo(size: 64)

            VStack(spacing: 0) {
                Text(L10n.string("Your agents.", language: language))
                Text(L10n.string("On one island.", language: language))
                    .background(alignment: .bottom) {
                        // The installer's highlighter stroke, behind the
                        // second line only.
                        Capsule()
                            .fill(Palette.Brand.phosphor)
                            .frame(height: 7)
                            .offset(y: -3)
                            .accessibilityHidden(true)
                    }
            }
            .font(Typo.display)
            .foregroundStyle(Palette.Brand.voice)
            .multilineTextAlignment(.center)
            .padding(.top, 14)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text(L10n.string(
                "See every Agent session at the top of your screen, and answer approvals and questions without switching apps.",
                language: language
            ))
                .font(Typo.lead)
                .foregroundStyle(Palette.Window.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                // About 60 characters a line at 14pt.
                .frame(maxWidth: 440)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
    }

    private var connectionsStep: some View {
        VStack(spacing: 0) {
            hero

            VStack(alignment: .leading, spacing: 10) {
                WelcomeSetupStep(number: 1, title: L10n.string("Connect a tool", language: language)) {
                    Button(L10n.string("More tools and connection help", language: language)) {
                        finishTour()
                        NotificationCenter.default.post(name: .islandOpenSettingsRequested, object: nil)
                    }
                    .buttonStyle(.window(.quiet))
                    .disabled(connectionOperation.isBusy || showsCodexAuthorization)
                }
                connectionGrid
                    .padding(.leading, WelcomeSetupStepMetrics.contentInset)
                WelcomeSetupStep(
                    number: 2,
                    title: L10n.string("Use it as usual", language: language),
                    detail: L10n.string("Your first activity confirms the connection.", language: language)
                )
                .padding(.top, 4)
                WelcomeSetupStep(
                    number: 3,
                    title: L10n.string("Answer on the island", language: language),
                    detail: L10n.string("Approvals and questions appear at the top of your screen when an Agent needs you.", language: language)
                )
            }
            .padding(.top, 24)

            optionalPreferences
                .padding(.top, 20)

            VStack(spacing: 8) {
                Button(action: finishTour) {
                    Text(L10n.string("Start Dev Island", language: language))
                }
                .buttonStyle(.window(.primary, size: .large))
                .keyboardShortcut(.defaultAction)

                Button(L10n.string("Explore the island", language: language), action: onExploreIsland)
                    .buttonStyle(.window(.quiet))
            }
            .disabled(connectionOperation.activeMutationID != nil || showsCodexAuthorization)
            .padding(.top, 20)
        }
    }

    /// Two rows are visible at once; a longer registry scrolls instead of
    /// pushing the primary action out of the window.
    private var connectionGrid: some View {
        // The inset keeps the chips' edges clear of the scroll bounds.
        ScrollView(.vertical) {
            connectionChips
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
        }
        .scrollIndicators(.automatic)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 2 * 50 + 8 + 8)
        .padding(.horizontal, -6)
    }

    private var connectionChips: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
            ],
            spacing: 8
        ) {
            ForEach(onboardingAgents, id: \.source) { descriptor in
                WelcomeAgentChip(
                    descriptor: descriptor,
                    connectionState: hasLoadedConnectionStates
                        ? connectionStates[descriptor.source] ?? .disconnected
                        : nil,
                    isWorking: connectionOperation.workingSources.contains(descriptor.source),
                    isInteractionDisabled: connectionOperation.isBusy || showsCodexAuthorization,
                    listenerStatus: store.localHookServiceStatus,
                    hasReceivedActivity: store.localHookEventSources.contains(descriptor.source),
                    hasReceivedCurrentOpenClawPluginActivity: store.hasReceivedCurrentOpenClawPluginActivity,
                    errorMessage: connectionErrors[descriptor.source],
                    isDetected: detectedSources.contains(descriptor.source),
                    onEnable: { enable(descriptor) },
                    onAuthorize: presentCodexAuthorization
                )
            }
        }
    }

    /// The Welcome flow stays intentionally bounded even as the connector
    /// registry grows; Settings remains the complete management surface.
    /// Detected or configured Hermes/OpenClaw appear beside the stable tools;
    /// their explicit action opens the complete native connection flow.
    private var onboardingAgents: [LocalAgentDescriptor] {
        OnboardingAgentSelection.descriptors(from: LocalAgentRegistry.all,
                                             detectedSources: detectedSources, states: connectionStates)
    }

    private var optionalPreferences: some View {
        DisclosureGroup(isExpanded: $showsOptionalPreferences) {
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    WelcomeChoice(
                        title: L10n.string("When I'm needed", language: language),
                        detail: L10n.string("Waiting for input, or failed", language: language),
                        isSelected: attentionRequired && !completions && !codexCompletionReminders
                    ) {
                        userSelectedNotifications = true
                        attentionRequired = true
                        completions = false
                        codexCompletionReminders = false
                        TaskNotifier.shared.refreshCodexCompletionReminders()
                    }

                    WelcomeChoice(
                        title: L10n.string("Also when it finishes", language: language),
                        detail: L10n.string("Plus finished responses", language: language),
                        isSelected: attentionRequired && completions
                    ) {
                        userSelectedNotifications = true
                        attentionRequired = true
                        completions = true
                    }

                    WelcomeChoice(
                        title: L10n.string("Island only", language: language),
                        detail: L10n.string("No system notifications", language: language),
                        isSelected: !attentionRequired && !completions && !followUpReminders && !codexCompletionReminders
                    ) {
                        userSelectedNotifications = false
                        attentionRequired = false
                        completions = false
                        followUpReminders = false
                        codexCompletionReminders = false
                        TaskNotifier.shared.refreshFollowUpReminders()
                        TaskNotifier.shared.refreshCodexCompletionReminders()
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                launchAtLoginToggle
            }
            .padding(.top, 12)
        } label: {
            Text(L10n.string("Notifications and startup (optional)", language: language))
                .font(Typo.callout)
                .foregroundStyle(Palette.Window.textSecondary)
        }
    }

    /// Login startup changes only when the user toggles this optional setting.
    private var launchAtLoginToggle: some View {
        VStack(spacing: 4) {
            Toggle(
                L10n.string("Open Dev Island when you log in", language: language),
                isOn: Binding(
                    get: { launchAtLogin },
                    set: { applyLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.checkbox)
            .font(Typo.callout)
            .foregroundStyle(Palette.Window.textSecondary)

            if let launchAtLoginError {
                Text(launchAtLoginError)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.destructive)
            }
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = L10n.string(
                "Couldn't update Login Items. Review Login Items in System Settings.",
                language: language
            )
        }
        launchAtLogin = service.status == .enabled
    }

    // MARK: - Completion

    private func finishTour() {
        // Authorization is requested by the window owner only after its exit
        // animation completes, so the system sheet never overlaps the tour.
        onFinish(OnboardingCompletionPolicy.requestsNotificationAuthorization(
            userSelectedNotifications: userSelectedNotifications,
            attentionRequired: attentionRequired,
            completions: completions
        ))
    }

    // MARK: - Local connections

    private func loadInstalledSources() {
        guard let refreshID = connectionOperation.beginRefresh() else { return }
        let hookEventSources = store.localHookEventSources
        let pluginActivityRevision = store.openClawPluginActivityRevision
        let hasCurrentPluginActivity = store.hasReceivedCurrentOpenClawPluginActivity
        let applications = LocalAgentDiscovery.applicationSources(from: LocalAgentRegistry.all)

        Task { @MainActor in
            let (snapshot, discovered) = await LocalAgentConfigurationExecutor.run(
                priority: .userInitiated
            ) {
                (OnboardingConnectionWorker.inspect(hookEventSources: hookEventSources,
                    hasReceivedCurrentOpenClawPluginActivity: hasCurrentPluginActivity),
                 LocalAgentDiscovery.sources(from: LocalAgentRegistry.all, applicationSources: applications))
            }
            guard connectionOperation.completeRefresh(id: refreshID) else {
                return
            }
            guard pluginActivityRevision == store.openClawPluginActivityRevision else {
                loadInstalledSources()
                return
            }
            if let state = snapshot.agents.first(where: { $0.source == "openclaw" })?.state,
               state == .updateRequired || state == .disconnected {
                guard store.invalidateOpenClawPluginActivity(ifRevision: pluginActivityRevision) else {
                    loadInstalledSources()
                    return
                }
            }
            connectionStates = Dictionary(uniqueKeysWithValues: snapshot.agents.map {
                ($0.source, $0.state)
            })
            detectedSources = discovered
            hasLoadedConnectionStates = true
        }
    }

    private func enable(_ descriptor: LocalAgentDescriptor) {
        if OnboardingAgentSelection.opensSettings(for: descriptor) {
            finishTour()
            NotificationCenter.default.post(
                name: .islandOpenSettingsRequested,
                object: nil,
                userInfo: ["agentSource": descriptor.source]
            )
            return
        }
        install([descriptor])
    }

    private func presentCodexAuthorization() {
        guard !connectionOperation.isBusy, !showsCodexAuthorization else { return }
        showsCodexAuthorization = true
    }

    private func install(
        _ descriptors: [LocalAgentDescriptor]
    ) {
        let candidates = descriptors
        let sources = Set(candidates.map(\.source))
        guard let mutationID = connectionOperation.beginMutation(
            sources: sources,
            isBulk: false
        ) else { return }

        for source in sources {
            connectionErrors[source] = nil
            if source == "openclaw" { store.resetLocalHookActivationEvidence(for: source) }
        }
        let hookEventSources = store.localHookEventSources
        let hasCurrentPluginActivity = store.hasReceivedCurrentOpenClawPluginActivity

        Task { @MainActor in
            let outcome = await LocalAgentConfigurationExecutor.run(
                priority: .userInitiated
            ) {
                OnboardingConnectionWorker.install(candidates, hookEventSources: hookEventSources,
                    hasReceivedCurrentOpenClawPluginActivity: hasCurrentPluginActivity)
            }
            for source in sources.subtracting(outcome.failedSources) {
                store.resetLocalHookActivationEvidence(for: source)
            }
            guard connectionOperation.completeMutation(id: mutationID) else {
                return
            }
            applyMutationOutcome(outcome, targetSources: sources)
            if outcome.pendingAuthorizationSources.contains("codex") {
                presentCodexAuthorization()
            }
            loadInstalledSources()
        }
    }

    private func applyMutationOutcome(
        _ outcome: OnboardingConnectionMutationOutcome,
        targetSources: Set<String>
    ) {
        if reduceMotion {
            applyMutationOutcomeState(outcome, targetSources: targetSources)
        } else {
            withAnimation(Motion.contentReveal) {
                applyMutationOutcomeState(outcome, targetSources: targetSources)
            }
        }
    }

    private func applyMutationOutcomeState(
        _ outcome: OnboardingConnectionMutationOutcome,
        targetSources: Set<String>
    ) {
        connectionStates = Dictionary(uniqueKeysWithValues: outcome.snapshot.agents.map {
            ($0.source, $0.state)
        })
        hasLoadedConnectionStates = true

        for source in targetSources {
            connectionErrors[source] = outcome.failedSources.contains(source)
                ? L10n.string(
                    "Could not update this agent’s configuration.",
                    language: language
                )
                : nil
        }
    }
}

/// One numbered setup step. The number sits in a hairline circle so the
/// three steps read as a sequence without becoming cards.
private enum WelcomeSetupStepMetrics {
    /// The number circle plus its gap, so step content lines up with titles.
    static let contentInset: CGFloat = 30
}

private struct WelcomeSetupStep<Accessory: View>: View {
    let number: Int
    let title: String
    let detail: String?
    let accessory: Accessory

    init(number: Int, title: String, detail: String? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.number = number
        self.title = title
        self.detail = detail
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number)")
                .font(Typo.numeric)
                .foregroundStyle(Palette.Window.textSecondary)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Palette.Window.hairlineStrong, lineWidth: 1))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
                if let detail {
                    Text(detail)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.Window.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)
            accessory
        }
    }
}

extension WelcomeSetupStep where Accessory == EmptyView {
    init(number: Int, title: String, detail: String? = nil) {
        self.init(number: number, title: title, detail: detail) { EmptyView() }
    }
}

private struct WelcomeChoice: View {
    let title: String
    let detail: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.devIslandLanguage) private var language
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    Circle()
                        .strokeBorder(
                            isSelected ? Palette.Window.ink : Palette.Window.textTertiary,
                            lineWidth: isSelected ? 5 : 1
                        )
                        .frame(width: 16, height: 16)
                }
                .padding(.top, 1)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Typo.bodyStrong)
                        .foregroundStyle(Palette.Window.ink)
                    Text(detail)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.Window.textSecondary)
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(pressedScale: 0.98))
        .windowSurface(radius: Palette.Window.Radius.group, tone: .inset)
        .overlay {
            if isSelected || isHovering {
                RoundedRectangle(cornerRadius: Palette.Window.Radius.group, style: .continuous)
                    .strokeBorder(
                        isSelected ? Palette.Window.ink : Palette.Window.hairlineStrong,
                        lineWidth: isSelected ? 1 : 0.75
                    )
                    .allowsHitTesting(false)
            }
        }
        .onHover { isHovering = $0 }
        .pointingHandCursor()
        .accessibilityLabel(title)
        .accessibilityValue(L10n.string(isSelected ? "Selected" : "Not selected", language: language))
        .accessibilityHint(detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Agent chip

private struct WelcomeAgentChip: View {
    let descriptor: LocalAgentDescriptor
    let connectionState: LocalAgentHookConnectionState?
    let isWorking: Bool
    let isInteractionDisabled: Bool
    let listenerStatus: LocalHookServiceStatus
    let hasReceivedActivity: Bool
    let hasReceivedCurrentOpenClawPluginActivity: Bool
    let errorMessage: String?
    var isDetected = false
    let onEnable: () -> Void
    let onAuthorize: () -> Void

    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        HStack(spacing: 10) {
            AgentStateTile(state: connectionState, isBusy: isWorking, size: 24, source: descriptor.source)

            VStack(alignment: .leading, spacing: 1) {
                Text(compactDisplayName)
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.86)
                    .layoutPriority(1)
                if descriptor.releaseStage == .preview {
                    Text(L10n.string("Preview release", language: language))
                        .font(Typo.caption)
                        .foregroundStyle(Palette.Window.textSecondary)
                        .help(L10n.string(statusLabel, language: language))
                } else if showsStatusLine {
                    Text(L10n.string(statusLabel, language: language))
                        .font(Typo.caption)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // An action label never truncates; the Agent name tightens first.
            trailing
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 50)
        .windowSurface(radius: Palette.Window.Radius.group, tone: .inset)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var trailing: some View {
        if isWorking {
            ProgressView()
                .controlSize(.small)
                .frame(width: 28)
        } else if errorMessage != nil {
            Button(L10n.string("Retry", language: language), action: onEnable)
                .buttonStyle(.window(.secondary))
                .disabled(isInteractionDisabled)
                .accessibilityLabel(L10n.format("Retry %@ connection", language: language, descriptor.displayName))
                .accessibilityIdentifier("onboarding-agent-\(descriptor.source)-retry")
        } else if opensSettings, connectionState != nil {
            Button(L10n.string(settingsActionLabel, language: language), action: onEnable)
                .buttonStyle(.window(.secondary))
                .disabled(isInteractionDisabled)
                .accessibilityLabel("\(descriptor.displayName), \(L10n.string(settingsActionLabel, language: language))")
        } else if connectionState == .connected {
            Image(systemName: verification == .activityReceived ? "checkmark"
                  : verification == .listenerUnavailable ? "exclamationmark.circle" : "clock")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(statusColor)
                .frame(width: 28, height: 24)
                .accessibilityLabel(L10n.string(verification.statusKey, language: language))
        } else if connectionState == .configured, descriptor.source == "codex" {
            Button(L10n.string("Authorize", language: language), action: onAuthorize)
                .buttonStyle(.window(.secondary))
                .disabled(isInteractionDisabled)
                .accessibilityLabel(CodexTrustGuidance.actionTitle(language: language))
                .accessibilityHint(L10n.format(
                    "Configured; confirm Hook trust in %@",
                    language: language,
                    descriptor.displayName
                ))
        } else if connectionState == .configured {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.Window.attentionText)
                .frame(width: 28, height: 24)
                .accessibilityLabel(L10n.format(
                    "Configured; confirm Hook trust in %@",
                    language: language,
                    descriptor.displayName
                ))
        } else if connectionState == nil {
            ProgressView()
                .controlSize(.mini)
                .frame(width: 28)
                .accessibilityLabel(
                    L10n.format(
                        "Checking %@ connection",
                        language: language,
                        descriptor.displayName
                    )
                )
        } else {
            Button(L10n.string(actionLabel, language: language), action: onEnable)
                .buttonStyle(.window(.secondary))
                .disabled(isInteractionDisabled)
                .accessibilityLabel(actionAccessibilityLabel)
                .accessibilityHint(actionAccessibilityHint)
        }
    }

    private var connectionActivityReceived: Bool {
        descriptor.source == "openclaw" ? hasReceivedCurrentOpenClawPluginActivity : hasReceivedActivity
    }

    private var statusLabel: String {
        if opensSettings, connectionState == .configured, errorMessage == nil { return "Configured" }
        if isDetected, connectionState == .disconnected, errorMessage == nil { return "Found on this Mac" }
        return OnboardingConnectionStatusPresentation.compactLabel(
            state: connectionState,
            hasError: errorMessage != nil,
            listener: listenerStatus,
            hasReceivedActivity: connectionActivityReceived
        )
    }

    private var verification: OnboardingConnectionVerification {
        .resolve(state: connectionState, listener: listenerStatus, hasReceivedActivity: connectionActivityReceived)
    }

    private var opensSettings: Bool { OnboardingAgentSelection.opensSettings(for: descriptor) }

    private var settingsActionLabel: String {
        switch connectionState {
        case .configured?, .connected?: return "Check connection"
        case .updateRequired?: return "Repair connection"
        case .disconnected?, nil: return "Connect"
        }
    }

    /// A chip with an action button lets the button carry the state ("Connect",
    /// "Update", "Authorize"); errors always keep their line.
    private var showsStatusLine: Bool {
        if errorMessage != nil { return true }
        switch connectionState {
        case .disconnected?: return isWorking || isDetected
        case .updateRequired?: return isWorking
        case .configured?: return descriptor.source != "codex" || isWorking
        case .connected?, nil: return true
        }
    }

    private var compactDisplayName: String {
        descriptor.source == "copilot-cli" ? "Copilot CLI" : descriptor.displayName
    }

    private var statusColor: Color {
        if errorMessage != nil { return Palette.Window.stateFailed }
        switch verification {
        case .activityReceived: return Palette.Window.stateCompleted
        case .needsAuthorization, .needsUpdate, .listenerUnavailable: return Palette.Window.attentionText
        case .waitingForActivity: return Palette.Window.textSecondary
        case .checking, .notConnected, .listenerStarting: return Palette.Window.textTertiary
        }
    }

    private var actionAccessibilityLabel: String {
        L10n.format(
            connectionState == .updateRequired
                ? "Update %@ connection"
                : "Connect %@",
            language: language,
            descriptor.displayName
        )
    }

    private var actionLabel: String {
        if errorMessage != nil { return "Retry" }
        return connectionState == .updateRequired ? "Repair connection" : "Connect"
    }

    private var actionAccessibilityHint: String {
        L10n.format(
            connectionState == .updateRequired
                ? "Refreshes Dev Island's managed hooks without changing other %@ settings"
                : "Adds Dev Island's managed hooks for %@",
            language: language,
            descriptor.displayName
        )
    }
}

enum OnboardingConnectionStatusPresentation {
    /// Welcome is a compact chip, not a diagnostics screen. Keep the visible
    /// state scannable and leave review commands to the existing
    /// accessibility description and full Settings surface.
    static func compactLabel(
        state: LocalAgentHookConnectionState?,
        hasError: Bool,
        listener: LocalHookServiceStatus = .listening,
        hasReceivedActivity: Bool = false
    ) -> String {
        if hasError { return "Try again" }
        return OnboardingConnectionVerification.resolve(
            state: state,
            listener: listener,
            hasReceivedActivity: hasReceivedActivity
        ).statusKey
    }
}

enum OnboardingAgentSelection {
    static let maximumLocalAgents = 7

    static func descriptors(
        from all: [LocalAgentDescriptor],
        detectedSources: Set<String> = [],
        states: [String: LocalAgentHookConnectionState] = [:]
    ) -> [LocalAgentDescriptor] {
        let relevant = all.filter { ($0.releaseStage == .stable || opensSettings(for: $0))
            && (detectedSources.contains($0.source)
            || (states[$0.source] != nil && states[$0.source] != .disconnected)) }
        let stable = all.filter { $0.releaseStage == .stable }
        let remaining = stable.filter { descriptor in !relevant.contains { $0.source == descriptor.source } }
        return Array((relevant + remaining).prefix(maximumLocalAgents))
    }

    static func opensSettings(for descriptor: LocalAgentDescriptor) -> Bool {
        descriptor.source == "hermes" || descriptor.source == "openclaw"
    }

    static func descriptorsNeedingUpdate(
        from descriptors: [LocalAgentDescriptor],
        states: [String: LocalAgentHookConnectionState]
    ) -> [LocalAgentDescriptor] {
        descriptors.filter { states[$0.source] == .updateRequired }
    }
}

#if PREVIEWS
#Preview("Welcome Tour") {
    OnboardingView(onFinish: { _ in })
}
#endif
