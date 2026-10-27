import AppKit
import SwiftUI
import IslandCore
import ServiceManagement
import UniformTypeIdentifiers

/// Top-level Settings UI (CLAUDE_CLIENT.md §6 task 6). Three sections:
///
/// - **Connected Services** — Manus row with API key entry + connect/
///   disconnect controls; Claude Code, Codex and Cursor rows toggle local
///   hook installation (no API key needed).
/// - **General** — Launch at Login toggle wired through `SMAppService`.
/// - **Support** — copies or saves an aggregate-only diagnostic summary.
/// - **Footer** — Quit button (NSApp.terminate). Closing the window
///   alone won't quit, since we're an `.accessory` activation app.
///
/// Bound directly to `TaskStore.shared` so the Manus row's status dot
/// reflects live `apiKeyStatus` / `connectionStatus` without manual
/// notification plumbing.
public struct SettingsView: View {
    @State private var store = TaskStore.shared
    @State private var selectedPane: SettingsPane = .agents
    @State private var presentation = SettingsPresentation()
    @State private var agentRoute = SettingsAgentRouteState()
    @State private var agentPresentation = SettingsAgentPresentationSnapshot()
    @State private var diagnosticsRevealID = UUID()
    @State private var localAgentConnectionsOperation =
        LocalAgentConnectionsOperationState()
    private let initialLiveReadinessSnapshot: LocalLiveReadinessSnapshot?
    private let previewAppVersion: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    public init() {
        initialLiveReadinessSnapshot = nil
        previewAppVersion = nil
    }

    init(presentation: SettingsPresentation) {
        self.init()
        _presentation = State(initialValue: presentation)
    }

    #if DEBUG
    init(
        previewStore: TaskStore,
        initialPane: SettingsPane = .agents,
        initialLiveReadinessSnapshot: LocalLiveReadinessSnapshot? = nil,
        previewConnectionStates: [String: LocalAgentHookConnectionState] = [:],
        previewAppVersion: String = "0.3.0"
    ) {
        _store = State(initialValue: previewStore)
        _selectedPane = State(initialValue: initialPane)
        self.initialLiveReadinessSnapshot = initialLiveReadinessSnapshot
        _agentPresentation = State(initialValue: .init(connectionStates: previewConnectionStates))
        self.previewAppVersion = previewAppVersion
    }

    static func previewConnectionRow(
        descriptor: LocalAgentDescriptor,
        state: LocalAgentHookConnectionState
    ) -> some View {
        AgentConnectionRow(
            descriptor: descriptor,
            store: TaskStore.presentationFixture(),
            refreshToken: UUID(),
            connectionState: state,
            isExpanded: true,
            onToggleExpanded: {},
            onConnectionChanged: {},
            onAuthorize: {},
            configurationState: .constant(LocalAgentInstallationOperationState()),
            feedback: .constant(LocalAgentConnectionFeedback()),
            connectionsOperation: .constant(LocalAgentConnectionsOperationState()),
            inspectsConfiguration: false
        )
    }
    #endif

    public var body: some View {
        HStack(spacing: 10) {
            sidebar

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        paneHeader
                        paneContent
                            .id(selectedPane)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .offset(y: 4))
                            )
                    }
                    .padding(.leading, 26)
                    .padding(.trailing, 32)
                    .padding(.top, 66)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id("settings-pane-top")
                }
                .onChange(of: diagnosticsRevealID) { _, _ in
                    withAnimation(reduceMotion ? nil : Motion.contentReveal) {
                        proxy.scrollTo("settings-pane-top", anchor: .top)
                    }
                }
                .task(id: agentRoute.ready) {
                    guard let request = agentRoute.ready else { return }
                    await Task.yield()
                    guard !Task.isCancelled, selectedPane == .agents,
                          agentRoute.ready == request else { return }
                    withAnimation(reduceMotion ? nil : Motion.contentReveal) {
                        proxy.scrollTo(request.rowID, anchor: .top)
                    }
                    agentRoute.complete(request)
                }
            }
            // A pane owns its native scroll position. Reset the scroll view,
            // not an inner padded anchor during the outgoing pane's layout.
            .id(selectedPane)
        }
        .padding(.leading, 10)
        .padding(.vertical, 10)
        .frame(minWidth: 740, idealWidth: 800, minHeight: 540, idealHeight: 560)
        .background(WindowCanvas())
        .foregroundStyle(Palette.Window.ink)
        .tint(Palette.Window.ink)
        .preferredColorScheme(.light)
        .onChange(of: selectedPane) { _, pane in
            if pane != .agents { agentRoute.cancel() }
        }
        .onChange(of: presentation.agentRequestID, initial: true) { _, requestID in
            if !presentation.requestedUsage,
               agentRoute.begin(source: presentation.requestedAgentSource, id: requestID) {
                selectedPane = .agents
            }
        }
        .onChange(of: presentation.usageRequestID, initial: true) { _, requestID in
            guard requestID > 0, presentation.requestedUsage else { return }
            agentRoute.cancel()
            selectedPane = .usage
            diagnosticsRevealID = UUID()
        }
        .onChange(of: presentation.showsHistory) { _, showsHistory in
            if showsHistory { agentRoute.cancel() }
        }
        .sheet(isPresented: $presentation.showsHistory) {
            TaskHistoryView(store: store)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)

                Text("Dev Island")
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
            }
            .padding(.horizontal, 14)
            // The pane runs under the transparent title bar; leave the
            // traffic lights their row.
            .padding(.top, 46)
            .padding(.bottom, 16)

            VStack(spacing: 2) {
                Button {
                    presentation.showsHistory = true
                } label: {
                    Label(L10n.string("Session History", language: language), systemImage: "clock.arrow.circlepath")
                        .font(Typo.control)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 4)
                }
                .buttonStyle(SettingsSidebarButtonStyle(isSelected: false))
                .keyboardShortcut("h", modifiers: [.command, .shift])

                settingsDivider.padding(.vertical, 8)

                ForEach(SettingsPane.allCases) { pane in
                    Button {
                        agentRoute.cancel()
                        withAnimation(reduceMotion ? nil : Motion.contentReveal) {
                            selectedPane = pane
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: pane.symbolName)
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(
                                            pane == selectedPane
                                                ? Palette.Window.onInk.opacity(0.16)
                                                : Palette.Window.ink.opacity(0.06)
                                        )
                                )
                                .foregroundStyle(
                                    pane == selectedPane ? Palette.Window.onInk : Palette.Window.inkSoft
                                )
                                .accessibilityHidden(true)

                            Text(pane.title(language: language))
                                .font(Typo.control)
                                .foregroundStyle(
                                    pane == selectedPane ? Palette.Window.onInk : Palette.Window.inkSoft
                                )

                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(SettingsSidebarButtonStyle(
                        isSelected: pane == selectedPane
                    ))
                    .accessibilityValue(
                        pane == selectedPane
                            ? L10n.string("Selected", language: language)
                            : ""
                    )
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 18)

            VStack(alignment: .leading, spacing: 1) {
                Button {
                    NotificationCenter.default.post(
                        name: .islandOpenOnboardingRequested,
                        object: nil
                    )
                } label: {
                    Text(L10n.string("Welcome Tour", language: language))
                }
                .buttonStyle(SettingsSidebarUtilityButtonStyle())

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text(L10n.string("Quit Dev Island", language: language))
                }
                // Quitting preserves settings and history, so it is a neutral
                // application command rather than a destructive red action.
                .buttonStyle(SettingsSidebarUtilityButtonStyle())
                .keyboardShortcut("q", modifiers: [.command])
            }
            .padding(10)
        }
        .frame(width: 214)
        .windowSurface(radius: Palette.Window.Radius.pane, tone: .sidebar)
    }

    private var paneHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(selectedPane.title(language: language))
                .font(Typo.title)
                .tracking(Typo.titleTracking)
                .foregroundStyle(Palette.Window.ink)

            Text(selectedPane.detail(language: language))
                .font(Typo.body)
                .foregroundStyle(Palette.Window.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .id(selectedPane)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var paneContent: some View {
        switch selectedPane {
        case .agents:
            ConnectedServicesSection(
                store: store,
                showsTitle: false,
                initialLiveReadinessSnapshot: initialLiveReadinessSnapshot,
                presentationSnapshot: $agentPresentation,
                connectionsOperation: $localAgentConnectionsOperation,
                agentRoute: $agentRoute,
                onRevealDiagnostics: { diagnosticsRevealID = UUID() }
            )
        case .general:
            GeneralSection(showsTitle: false)
        case .notifications:
            NotificationsSection(showsTitle: false)
        case .usage:
            UsageInsightsSection(showsTitle: false)
        case .updates:
            UpdatesSection(
                showsTitle: false,
                previewAppVersion: previewAppVersion
            )
        case .support:
            SupportSection(store: store, showsTitle: false)
        }
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case agents
    case general
    case notifications
    case usage
    case updates
    case support

    var id: String { rawValue }

    var indexLabel: String {
        String(format: "%02d", Self.allCases.firstIndex(of: self)! + 1)
    }

    var symbolName: String {
        switch self {
        case .agents:        return "cpu"
        case .general:       return "gearshape"
        case .notifications: return "bell"
        case .usage:         return "gauge.with.dots.needle.33percent"
        case .updates:       return "arrow.down.circle"
        case .support:       return "hand.raised"
        }
    }

    func title(language: DevIslandLanguage) -> String {
        switch self {
        case .agents:        return L10n.string("Agents", language: language)
        case .general:       return L10n.string("General", language: language)
        case .notifications: return L10n.string("Notifications", language: language)
        case .usage:         return L10n.string("Usage & Limits", language: language)
        case .updates:       return L10n.string("Updates", language: language)
        case .support:       return L10n.string("Privacy & Support", language: language)
        }
    }

    func detail(language: DevIslandLanguage) -> String {
        switch self {
        case .agents:
            return L10n.string(
                "Connect an Agent. Its activity appears here automatically.",
                language: language
            )
        case .general:
            return L10n.string(
                "What Dev Island does when you sign in to this Mac.",
                language: language
            )
        case .notifications:
            return L10n.string(
                "Interrupt only when a session needs you.",
                language: language
            )
        case .usage:
            return L10n.string(
                "Codex rate limits, read on this Mac. Prompts are never stored.",
                language: language
            )
        case .updates:
            return L10n.string(
                "Signed updates for Dev Island, verified before they install.",
                language: language
            )
        case .support:
            return L10n.string(
                "Local history, legal documents and a redacted diagnostic summary.",
                language: language
            )
        }
    }
}

private struct SettingsSidebarButtonStyle: ButtonStyle {
    let isSelected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        SettingsSidebarButtonBody(
            configuration: configuration,
            isSelected: isSelected,
            reduceMotion: reduceMotion
        )
    }
}

private struct SettingsSidebarButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let isSelected: Bool
    let reduceMotion: Bool

    @State private var isHovering = false

    var body: some View {
        configuration.label
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(background)
            )
            .animation(Motion.hoverHighlight, value: isSelected)
            .animation(Motion.press, value: configuration.isPressed)
            .animation(
                Motion.respectingReducedMotion(
                    reduceMotion,
                    preferred: Motion.hoverHighlight
                ),
                value: isHovering
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .pointingHandCursor()
    }

    private var background: Color {
        if isSelected { return configuration.isPressed ? Palette.Window.inkSoft : Palette.Window.ink }
        if configuration.isPressed { return Palette.Window.pressed }
        return isHovering ? Palette.Window.hover : .clear
    }
}

private struct SettingsSidebarUtilityButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        SettingsSidebarUtilityButtonBody(
            configuration: configuration,
            reduceMotion: reduceMotion
        )
    }
}

private struct SettingsSidebarUtilityButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let reduceMotion: Bool

    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(Typo.calloutStrong)
            .foregroundStyle(isHovering ? Palette.Window.ink : Palette.Window.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                Rectangle()
                    .fill(configuration.isPressed ? Palette.Window.pressed : (isHovering ? Palette.Window.hover : .clear))
            )
            .animation(Motion.press, value: configuration.isPressed)
            .animation(
                Motion.respectingReducedMotion(
                    reduceMotion,
                    preferred: Motion.hoverHighlight
                ),
                value: isHovering
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .pointingHandCursor()
    }
}

/// Keeps every Settings switch on the same two-column rhythm regardless of
/// localization or subtitle length. Native `Toggle` labels size to their
/// content on macOS; using them directly made short rows drift toward the
/// center while longer rows reached the trailing edge.
private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string(title, language: language))
                    .font(Typo.bodyStrong)
                Text(L10n.string(subtitle, language: language))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)

            Spacer(minLength: 20)

            Toggle(
                L10n.string(title, language: language),
                isOn: $isOn
            )
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Palette.Window.ink)
                .accessibilityHint(
                    L10n.string(subtitle, language: language)
                )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }
}

// MARK: - Usage insights

private struct UsageInsightsSection: View {
    var showsTitle = true
    @AppStorage(UsagePreferences.localInsightsEnabledKey)
    private var isEnabled = false
    @AppStorage(UsagePreferences.alertsEnabledKey)
    private var alertsEnabled = false
    @AppStorage(UsagePreferences.alertThresholdKey)
    private var alertThreshold = UsagePreferences.defaultThreshold

    @State private var usage = AgentUsageController.shared
    @State private var notificationTest = TaskNotifier.shared.usageNotificationTest
    @State private var requestingTestPermission = false
    @State private var authorizationIssue: String?
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle { sectionTitle("Usage & Limits") }

            if isEnabled, alertsEnabled, let authorizationIssue {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L10n.string(authorizationIssue, language: language), systemImage: "bell.slash")
                        .font(Typo.bodyStrong)
                    Text(L10n.string("Usage stays visible in the island. System alerts and sounds need macOS notification permission.", language: language))
                        .font(Typo.callout)
                        .foregroundStyle(Palette.Window.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.string("Open System Settings", language: language)) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.window(.secondary))
                }
                .padding(16)
                .windowSurface(radius: Palette.Window.Radius.group, tone: .attention)
            }

            VStack(spacing: 0) {
                SettingsToggleRow(
                    title: "Local Usage Insights",
                    subtitle: "Read provider-authored rate-limit events from recent Codex activity. Off by default and never uploaded.",
                    isOn: $isEnabled
                )

                if isEnabled {
                    settingsDivider.padding(.leading, 16)
                    usageContent
                        .padding(16)
                    settingsDivider.padding(.leading, 16)
                    SettingsToggleRow(
                        title: "Usage Alerts",
                        subtitle: "Codex only. Notify about new threshold, exhausted-limit and usage-window changes after enabling. Old snapshots never trigger alerts.",
                        isOn: $alertsEnabled
                    )
                    if alertsEnabled {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker(L10n.string("Alert threshold", language: language), selection: Binding(
                                get: { UsagePreferences.normalizedThreshold(alertThreshold) },
                                set: { alertThreshold = $0 }
                            )) {
                                ForEach(UsagePreferences.allowedThresholds, id: \.self) { threshold in
                                    Text(L10n.format("%lld%% used", language: language, Int64(threshold)))
                                        .tag(threshold)
                                }
                            }
                            .pickerStyle(.menu)
                            Text(L10n.string("Usage updates with Codex task monitoring; use Refresh when monitoring is off. Sounds follow your notification preferences.", language: language))
                                .font(Typo.caption)
                                .foregroundStyle(Palette.Window.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                    }
                    settingsDivider.padding(.leading, 16)
                    notificationTestControls.padding(16)
                }
            }
            .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
        }
        .onAppear {
            if isEnabled { usage.refresh() }
            authorizationIssue = TaskNotifier.shared.authorizationIssue
            TaskNotifier.shared.refreshAuthorizationState()
        }
        .onChange(of: isEnabled) { _, enabled in
            if enabled { usage.refresh() }
        }
        .onChange(of: alertsEnabled) { _, enabled in
            if enabled, isEnabled { TaskNotifier.shared.refreshAuthorizationIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .islandNotificationAuthorizationChanged)) { _ in
            authorizationIssue = TaskNotifier.shared.authorizationIssue
        }
    }

    private var notificationTestControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("Notification check", language: language))
                .font(Typo.bodyStrong)
            Text(L10n.string("Send one clearly labeled test notification. Your usage-alert preferences stay as they are.", language: language))
                .font(Typo.caption)
                .foregroundStyle(Palette.Window.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(L10n.string("Send test notification", language: language)) {
                    Task { await notificationTest.send() }
                }
                .buttonStyle(.window(.secondary))
                .disabled(notificationTest.isInFlight || requestingTestPermission)
                if notificationTest.isInFlight || requestingTestPermission {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(L10n.string("Checking notifications…", language: language))
                }
                if notificationTest.state == .needsPermission {
                    Button(L10n.string("Allow system notifications", language: language)) {
                        requestingTestPermission = true
                        Task {
                            await TaskNotifier.shared.requestUsageTestAuthorization()
                            requestingTestPermission = false
                        }
                    }
                    .buttonStyle(.window(.secondary))
                    .disabled(notificationTest.isInFlight || requestingTestPermission)
                } else if notificationTest.state == .needsSettings {
                    Button(L10n.string("Open System Settings", language: language)) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.window(.secondary))
                }
            }
            if let message = notificationTestMessage {
                Text(L10n.string(message, language: language))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage-notification-test-result")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var notificationTestMessage: String? {
        switch notificationTest.state {
        case .idle: return nil
        case .checkingPermission: return "Checking macOS notification permission…"
        case .sending: return "Requesting a test notification…"
        case .needsPermission: return "Allow system notifications, then try the test again."
        case .needsSettings: return "Notifications are off. Allow Dev Island notifications in System Settings, then try again."
        case .accepted: return "Passed to macOS. Check for a banner or Notification Center, then click the test notification."
        case .opened: return "Test notification click received."
        case .failed: return "Couldn't request the test notification. Please try again."
        case .unavailable: return "Notification testing is unavailable. Check that local usage is enabled, then try again."
        }
    }

    @ViewBuilder
    private var usageContent: some View {
        if let snapshot = usage.snapshot,
           usage.status == .available || usage.status == .loading {
            snapshotContent(snapshot)
        } else {
            switch usage.status {
            case .idle, .loading:
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.string(
                        "Reading the latest local Codex usage snapshot…",
                        language: language
                    ))
                        .font(Typo.caption)
                        .foregroundStyle(Palette.Window.textSecondary)
                    Spacer()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    L10n.string("Reading local Codex usage", language: language)
                )

            case .available, .unavailable:
                emptyState(
                    title: "No recent Codex limit snapshot",
                    detail: "Run Codex once, then refresh. Dev Island does not estimate missing limits."
                )

            case .failed:
                emptyState(
                    title: "Usage data unavailable",
                    detail: "The local activity file could not be read. Agent monitoring is unaffected."
                )
            }
        }
    }

    private func snapshotContent(_ snapshot: AgentUsageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                // Freshness and locality are stated once, in the footer.
                Text("Codex")
                    .font(Typo.bodyStrong)
                Spacer()
                if usage.status == .loading {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.string("Refreshing…", language: language))
                        .font(Typo.caption)
                        .foregroundStyle(Palette.Window.textSecondary)
                } else {
                    Button(L10n.string("Refresh", language: language)) {
                        usage.refresh()
                    }
                    .buttonStyle(.window(.secondary))
                }
            }

            ForEach(snapshot.windows) { window in
                usageWindow(window)
            }

            Text(snapshotFooter(snapshot))
                .font(Typo.caption)
                .foregroundStyle(Palette.Window.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func usageWindow(_ window: AgentUsageWindow) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(windowLabel(window))
                    .font(Typo.caption.weight(.medium))
                Spacer()
                Text(UsageSnapshotPresentation.usedLabel(window.usedPercent, language: language))
                    .font(Typo.numeric)
                    .foregroundStyle(Palette.Window.ink.opacity(0.86))
            }

            ProgressView(value: window.usedPercent, total: 100)
                .progressViewStyle(.linear)
                .tint(usageTint(window))

            Text(resetLabel(window.resetsAt))
                .font(Typo.caption)
                .foregroundStyle(Palette.Window.textTertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            L10n.format(
                "%@, %@, %@",
                language: language,
                windowLabel(window),
                UsageSnapshotPresentation.usedLabel(window.usedPercent, language: language),
                resetLabel(window.resetsAt)
            )
        )
    }

    private func emptyState(title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string(title, language: language))
                    .font(Typo.bodyStrong)
                Text(L10n.string(detail, language: language))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(L10n.string("Refresh", language: language)) { usage.refresh() }
                .buttonStyle(.window(.secondary))
        }
    }

    private func windowLabel(_ window: AgentUsageWindow) -> String {
        UsageSnapshotPresentation.windowLabel(window, language: language)
    }

    private func resetLabel(_ date: Date?) -> String {
        if let snapshot = usage.snapshot, snapshot.observedAt > usage.referenceDate {
            return L10n.string("Snapshot time unavailable", language: language)
        }
        guard let date else {
            return L10n.string("Reset time not provided", language: language)
        }
        if date <= usage.referenceDate {
            return L10n.string("Awaiting a fresh provider snapshot", language: language)
        }
        return L10n.format(
            "Resets %@",
            language: language,
            relativeDateLabel(date)
        )
    }

    private func snapshotFooter(_ snapshot: AgentUsageSnapshot) -> String {
        let age = relativeDateLabel(snapshot.observedAt)
        if snapshot.observedAt > usage.referenceDate {
            return L10n.string("Snapshot time is ahead of this Mac. Values cannot be confirmed and will not trigger alerts.", language: language)
        }
        if snapshot.isStale(at: usage.referenceDate) {
            return L10n.format(
                "Provider snapshot from %@. Values may be stale; prompts, responses and credentials are never retained.",
                language: language,
                age
            )
        }
        return L10n.format(
            "Provider snapshot from %@. Numeric limits stay on this Mac; prompts, responses and credentials are never retained.",
            language: language,
            age
        )
    }

    private func relativeDateLabel(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(for: date, relativeTo: usage.referenceDate)
    }

    private func usageTint(_ window: AgentUsageWindow) -> Color {
        guard let snapshot = usage.snapshot,
              UsageSnapshotPresentation.freshness(snapshot, at: usage.referenceDate) == .fresh,
              window.resetsAt.map({ $0 > usage.referenceDate }) ?? true else {
            return Palette.Window.textTertiary
        }
        let usedPercent = window.usedPercent
        if usedPercent >= 90 { return Palette.Window.stateFailed }
        if usedPercent >= 75 { return Palette.Window.stateWaiting }
        return Palette.Window.ink.opacity(0.82)
    }
}

// MARK: - Updates

private struct UpdatesSection: View {
    var showsTitle = true
    var previewAppVersion: String?
    @State private var updates = AppUpdateController.shared
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle { sectionTitle("Updates") }

            VStack(spacing: 0) {
                SettingsToggleRow(
                    title: "Check Automatically",
                    subtitle: updateStatusDescription,
                    isOn: Binding(
                        get: { updates.automaticallyChecksForUpdates },
                        set: { updates.setAutomaticallyChecksForUpdates($0) }
                    )
                )
                .disabled(!updates.canChangeAutomaticChecks)

                settingsDivider.padding(.leading, 16)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dev Island \(previewAppVersion ?? updates.currentVersion)")
                            .font(Typo.bodyStrong)
                        Text(L10n.string(
                            "Updates are verified before extraction and installation.",
                            language: language
                        ))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                    }

                    Spacer(minLength: 8)

                    Button(L10n.string("Check Now", language: language)) {
                        updates.checkForUpdates()
                    }
                    .buttonStyle(.window(.secondary))
                    .disabled(!updates.canCheckForUpdates)
                    .accessibilityHint(
                        L10n.string(
                            "Checks the authenticated Dev Island update feed",
                            language: language
                        )
                    )
                }
                .padding(16)
            }
            .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
        }
    }

    private var updateStatusDescription: String {
        switch updates.status {
        case .unavailable:
            return "Available in signed release builds."
        case .starting:
            return "Update service is starting."
        case .ready:
            return "Check the signed Dev Island feed once a day. No system profile is sent."
        case .checking:
            return "Checking for updates…"
        case .failed:
            return "Update service couldn't start. Restart Dev Island to try again."
        }
    }
}

// MARK: - Support

private struct SupportSection: View {
    let store: TaskStore
    var showsTitle = true
    @State private var diagnosticsOperation = SupportDiagnosticsOperationState()
    @State private var diagnosticsFeedback = SupportDiagnosticsFeedbackState()
    @State private var showHistory = false
    @State private var showClearHistoryConfirmation = false
    @State private var isClearingHistory = false
    @State private var historyMessage: String?
    @State private var selectedLegalDocument: LegalDocumentKind?
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle { sectionTitle("Support") }

            if LaunchHealthTracker.shared.previousLaunchState == .startupInterrupted {
                LaunchHealthNotice(
                    consecutiveStartupInterruptions:
                        LaunchHealthTracker.shared.consecutiveStartupInterruptions
                )
            }

            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.string("Legal Documents", language: language))
                            .font(Typo.bodyStrong)
                        Text(L10n.string(
                            "Offline review copies bundled with this build. No browser or network is required.",
                            language: language
                        ))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        ForEach(LegalDocumentKind.allCases) { kind in
                            Button(kind.buttonTitle(language: language)) {
                                selectedLegalDocument = kind
                            }
                            .buttonStyle(.window(.secondary))
                            .accessibilityHint(
                                L10n.string(
                                    kind == .privacy
                                        ? "Opens the exact privacy notice bundled with this app"
                                        : "Opens the exact terms bundled with this app",
                                    language: language
                                )
                            )
                        }
                    }
                }
                .padding(16)

                settingsDivider.padding(.leading, 16)

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.string("Diagnostic Summary", language: language))
                            .font(Typo.bodyStrong)
                        Text(diagnosticsFeedback.message
                             ?? L10n.string(
                                diagnosticsFeedback.copied
                                    ? "Copied — ready to paste into a support message."
                                    : "Aggregate app and session state only. No keys, prompts, paths, titles, URLs, or session IDs.",
                                language: language
                             ))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button {
                            copyDiagnostics()
                        } label: {
                            Text(L10n.string(
                                diagnosticsFeedback.copied ? "Copied" : "Copy",
                                language: language
                            ))
                        }
                        .buttonStyle(.window(.secondary))
                        .disabled(diagnosticsOperation.isBusy)
                        .accessibilityHint(
                            L10n.string(
                                "Copies a privacy-safe diagnostic summary to the clipboard",
                                language: language
                            )
                        )

                        Button(L10n.string("Save…", language: language)) {
                            saveDiagnostics()
                        }
                        .buttonStyle(.window(.secondary))
                        .disabled(diagnosticsOperation.isBusy)
                        .accessibilityHint(
                            L10n.string(
                                "Saves a privacy-safe diagnostic text file without uploading it",
                                language: language
                            )
                        )
                    }
                }
                .padding(16)

                settingsDivider.padding(.leading, 16)

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.string("Stored Task History", language: language))
                            .font(Typo.bodyStrong)
                        Text(historyMessage
                             ?? L10n.string(
                                "Remove persisted task and progress records from this Mac. Active sessions stay visible.",
                                language: language
                             ))
                            .font(Typo.caption)
                            .foregroundStyle(historyMessage == nil
                                             ? Palette.Window.textSecondary
                                             : Palette.Window.ink.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button(L10n.string("View History", language: language)) {
                            showHistory = true
                        }
                        .buttonStyle(.window(.secondary))
                        .accessibilityHint(
                            L10n.string(
                                "Opens private session history stored on this Mac",
                                language: language
                            )
                        )

                        if isClearingHistory {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 28)
                                .accessibilityLabel(
                                    L10n.string(
                                        "Clearing stored task history",
                                        language: language
                                    )
                                )
                        } else {
                            Button(
                                L10n.string("Clear", language: language),
                                role: .destructive
                            ) {
                                showClearHistoryConfirmation = true
                            }
                            .buttonStyle(.window(.secondary))
                            .accessibilityHint(
                                L10n.string(
                                    "Asks before deleting persisted task and progress records",
                                    language: language
                                )
                            )
                        }
                    }
                }
                .padding(16)
            }
            .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
        }
        .alert(
            L10n.string("Clear stored history?", language: language),
            isPresented: $showClearHistoryConfirmation
        ) {
            Button(L10n.string("Cancel", language: language), role: .cancel) {}
            Button(
                L10n.string("Clear History", language: language),
                role: .destructive
            ) {
                clearHistory()
            }
        } message: {
            Text(L10n.string(
                "This permanently removes persisted task and progress records from this Mac. Running and waiting sessions remain visible in the island.",
                language: language
            ))
        }
        .sheet(isPresented: $showHistory) {
            TaskHistoryView(store: store)
        }
        .sheet(item: $selectedLegalDocument) { kind in
            LegalDocumentSheet(kind: kind)
        }
        .onDisappear {
            // Descriptor writes already in progress finish atomically, but a
            // departed Support surface no longer owns any delayed result.
            diagnosticsOperation.invalidate()
            diagnosticsFeedback.invalidate()
        }
    }

    private func copyDiagnostics() {
        guard let operationID = diagnosticsOperation.begin(.copy) else { return }
        diagnosticsFeedback.invalidate()

        Task { @MainActor in
            let report = await diagnosticsReport()
            guard diagnosticsOperation.complete(operationID) else { return }

            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(report, forType: .string)
            let feedbackID = diagnosticsFeedback.showCopied()

            try? await Task.sleep(for: .seconds(2))
            diagnosticsFeedback.clear(feedbackID)
        }
    }

    private func saveDiagnostics() {
        guard let operationID = diagnosticsOperation.begin(.save) else { return }
        diagnosticsFeedback.invalidate()

        Task { @MainActor in
            let report = await diagnosticsReport()
            guard diagnosticsOperation.owns(operationID) else { return }

            let panel = NSSavePanel()
            panel.title = L10n.string(
                "Save Dev Island Diagnostics",
                language: language
            )
            panel.message = L10n.string(
                "Saves aggregate state only. Nothing is uploaded.",
                language: language
            )
            panel.prompt = L10n.string("Save", language: language)
            panel.nameFieldStringValue = SupportDiagnosticsExporter.suggestedFilename()
            panel.allowedContentTypes = [.plainText]
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            panel.showsTagField = false

            let completion: @MainActor (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let destination = panel.url else {
                    diagnosticsOperation.complete(operationID)
                    return
                }

                Task { @MainActor in
                    guard diagnosticsOperation.owns(operationID) else { return }
                    let outcome = await SupportDiagnosticsIOExecutor.run(
                        priority: .userInitiated
                    ) {
                        SupportDiagnosticsExportWorker.write(report, to: destination)
                    }
                    guard diagnosticsOperation.complete(operationID) else { return }

                    switch outcome {
                    case .saved:
                        publishDiagnosticMessage(L10n.string(
                            "Saved privately to your chosen folder.",
                            language: language
                        ))
                    case let .failed(error):
                        publishDiagnosticMessage(L10n.string(
                            error.errorDescription
                                ?? "The diagnostic file couldn’t be saved.",
                            language: language
                        ))
                    }
                }
            }

            if let settingsWindow = NSApp.keyWindow {
                panel.beginSheetModal(for: settingsWindow, completionHandler: completion)
            } else {
                panel.begin(completionHandler: completion)
            }
        }
    }

    private func diagnosticsReport() async -> String {
        let connectionStatus = store.connectionStatus
        let apiKeyStatus = store.apiKeyStatus
        let tasks = store.tasks
        let listenerStatus = store.localHookServiceStatus
        let hookEventSources = store.localHookEventSources
        let pluginActivityRevision = store.openClawPluginActivityRevision
        let hasCurrentPluginActivity = store.hasReceivedCurrentOpenClawPluginActivity
        let previousLaunchState = LaunchHealthTracker.shared.previousLaunchState
        let consecutiveStartupInterruptions =
            LaunchHealthTracker.shared.consecutiveStartupInterruptions
        var localAgentHooks = await SupportDiagnosticsIOExecutor.run(
            priority: .userInitiated
        ) {
            LocalAgentHookDiagnostics.snapshotResolvingVendorActivation(hookEventSources: hookEventSources,
                hasReceivedCurrentOpenClawPluginActivity: hasCurrentPluginActivity)
        }
        if pluginActivityRevision != store.openClawPluginActivityRevision {
            localAgentHooks = await SupportDiagnosticsIOExecutor.run(priority: .userInitiated) {
                LocalAgentHookDiagnostics.snapshotResolvingVendorActivation(hookEventSources: hookEventSources,
                    hasReceivedCurrentOpenClawPluginActivity: false)
            }
        }
        return SupportDiagnostics.report(
            connectionStatus: connectionStatus,
            apiKeyStatus: apiKeyStatus,
            tasks: tasks,
            localHookServiceStatus: listenerStatus,
            localAgentHooks: localAgentHooks,
            previousLaunchState: previousLaunchState,
            consecutiveStartupInterruptions: consecutiveStartupInterruptions
        )
    }

    private func publishDiagnosticMessage(_ message: String) {
        let feedbackID = diagnosticsFeedback.showMessage(message)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            diagnosticsFeedback.clear(feedbackID)
        }
    }

    private func clearHistory() {
        guard !isClearingHistory else { return }
        isClearingHistory = true
        historyMessage = nil

        Task { @MainActor in
            let cleared = await store.clearStoredTaskHistory()
            isClearingHistory = false
            let result = L10n.string(
                cleared
                    ? "Stored history cleared. Active sessions were not interrupted."
                    : "Couldn't clear stored history. Try again after relaunching Dev Island.",
                language: language
            )
            historyMessage = result
            try? await Task.sleep(for: .seconds(4))
            if historyMessage == result {
                historyMessage = nil
            }
        }
    }
}

/// Quiet Support-only notice for a prior process that did not survive the
/// short startup-health window. It stays out of the island's attention queue
/// because the evidence cannot distinguish a quick Force Quit, power loss, an
/// OS restart, and a crash. No automatic safe mode can disrupt Agent listening.
struct LaunchHealthNotice: View {
    var consecutiveStartupInterruptions = 1
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            DotMatrixMark(
                color: Palette.Window.stateWaiting,
                size: 11,
                pattern: .ring,
                intensity: 0.92
            )
            .padding(.top, 3)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string(
                    "Previous launch did not reach ready state",
                    language: language
                ))
                    .font(Typo.bodyStrong)
                Text(L10n.string(
                    "Dev Island ended before its brief startup health check completed. This can follow a quick Force Quit, restart, power loss, or a crash. No crash report was read or sent.",
                    language: language
                ))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if consecutiveStartupInterruptions >= 2 {
                    Text(L10n.string(
                        "This happened repeatedly. Keep this launch open briefly, then relaunch. If it repeats, copy the private diagnostic summary below.",
                        language: language
                    ))
                        .font(Typo.caption.weight(.medium))
                        .foregroundStyle(Palette.Window.stateWaiting.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Palette.Window.stateWaiting.opacity(0.045))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Palette.Window.stateWaiting.opacity(0.20), lineWidth: 0.75)
                }
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Notifications

private struct NotificationsSection: View {
    var showsTitle = true
    @AppStorage(TaskNotificationPreferences.attentionRequiredKey)
    private var attentionRequired = true

    @AppStorage(TaskNotificationPreferences.completionsKey)
    private var completions = false

    @AppStorage(TaskNotificationPreferences.autoExpandAttentionKey)
    private var autoExpandAttention = true

    @AppStorage(TaskNotificationPreferences.signalSoundsKey)
    private var signalSounds = true

    @AppStorage(TaskNotificationPreferences.followUpRemindersKey)
    private var followUpReminders = false

    @AppStorage(TaskNotificationPreferences.followUpReminderMinutesKey)
    private var followUpReminderMinutes = 1

    @AppStorage(TaskNotificationPreferences.codexCompletionRemindersKey)
    private var codexCompletionReminders = false

    @AppStorage(TaskNotificationPreferences.codexCompletionReminderMinutesKey)
    private var codexCompletionReminderMinutes = 1

    @State private var authorizationIssue: String?
    @State private var reminderIssue: String?
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle { sectionTitle("Notifications") }

            if notificationsEnabled, let authorizationIssue {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L10n.string(authorizationIssue, language: language), systemImage: "bell.slash")
                        .font(Typo.bodyStrong)
                    Text(L10n.string("Your notification preferences are saved. System banners and sounds need macOS permission; task activity remains visible in the island.", language: language))
                        .font(Typo.callout)
                        .foregroundStyle(Palette.Window.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.string("Open System Settings", language: language)) {
                        openNotificationSettings()
                    }
                    .buttonStyle(.window(.secondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .windowSurface(radius: Palette.Window.Radius.group, tone: .attention)
            }

            VStack(spacing: 0) {
                SettingsToggleRow(
                    title: "Attention Required",
                    subtitle: "Show a system notification when a task needs input or fails.",
                    isOn: $attentionRequired
                )

                settingsDivider.padding(.leading, 16)

                SettingsToggleRow(
                    title: "Expand when input is needed",
                    subtitle: "Keep questions and approvals visible without switching apps.",
                    isOn: $autoExpandAttention
                )

                settingsDivider.padding(.leading, 16)

                SettingsToggleRow(
                    title: "Task Completed",
                    subtitle: "Optionally notify when a task finishes.",
                    isOn: $completions
                )

                settingsDivider.padding(.leading, 16)

                SettingsToggleRow(
                    title: "Remind once if still waiting",
                    subtitle: "Send one reminder while a request still needs your answer.",
                    isOn: $followUpReminders
                )

                if followUpReminders {
                    HStack {
                        Text(L10n.string("Remind after", language: language))
                            .font(Typo.callout)
                        Spacer()
                        Picker(L10n.string("Remind after", language: language), selection: $followUpReminderMinutes) {
                            ForEach(PendingRequestReminderPolicy.allowedMinutes, id: \.self) { minutes in
                                Text(L10n.format("%lld min", language: language, Int64(minutes)))
                                    .tag(minutes)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }

                settingsDivider.padding(.leading, 16)

                SettingsToggleRow(
                    title: "Unread Codex replies",
                    subtitle: "Remind once when a new completed reply remains unread in Codex. Requires task activity and a supported Codex Desktop.",
                    isOn: $codexCompletionReminders
                )

                if codexCompletionReminders {
                    HStack {
                        Text(L10n.string("Remind after", language: language))
                            .font(Typo.callout)
                        Spacer()
                        Picker(L10n.string("Codex reminder delay", language: language), selection: $codexCompletionReminderMinutes) {
                            ForEach(TaskNotificationPreferences.codexCompletionReminderAllowedMinutes, id: \.self) { minutes in
                                Text(L10n.format("%lld min", language: language, Int64(minutes)))
                                    .tag(minutes)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }

                if followUpReminders || codexCompletionReminders {
                    if let reminderIssue {
                        HStack(spacing: 12) {
                            Text(L10n.string(reminderIssue, language: language))
                                .font(Typo.caption)
                                .foregroundStyle(Palette.Window.textSecondary)
                            Spacer(minLength: 8)
                            Button(L10n.string("Retry", language: language)) {
                                TaskNotifier.shared.retryFollowUpReminderSetup()
                            }
                            .buttonStyle(.window(.secondary))
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                }

                settingsDivider.padding(.leading, 16)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.string("Signal Sounds", language: language))
                            .font(Typo.bodyStrong)
                        Text(L10n.string(
                            "Brief, distinct cues for input, failure, and completion.",
                            language: language
                        ))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                    }

                    Spacer(minLength: 12)

                    Button(L10n.string("Preview", language: language)) {
                        TaskNotifier.shared.previewSignalSound()
                    }
                    .buttonStyle(.window(.secondary))
                    .disabled(!signalSounds)

                    Toggle(
                        L10n.string("Signal Sounds", language: language),
                        isOn: $signalSounds
                    )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(Palette.Window.ink)
                        .accessibilityHint(
                            L10n.string(
                                "Plays short cues through macOS notifications.",
                                language: language
                            )
                        )
                }
                .padding(16)


            }
            .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
        }
        .onChange(of: attentionRequired) { _, enabled in
            if enabled { TaskNotifier.shared.refreshAuthorizationIfNeeded() }
        }
        .onChange(of: completions) { _, enabled in
            if enabled { TaskNotifier.shared.refreshAuthorizationIfNeeded() }
        }
        .onChange(of: followUpReminders) { _, enabled in
            if enabled { TaskNotifier.shared.refreshAuthorizationIfNeeded() }
            if enabled { TaskNotifier.shared.retryFollowUpReminderSetup() }
            else { TaskNotifier.shared.refreshFollowUpReminders() }
        }
        .onChange(of: followUpReminderMinutes) { _, _ in
            TaskNotifier.shared.retryFollowUpReminderSetup()
        }
        .onChange(of: codexCompletionReminders) { _, enabled in
            TaskNotifier.shared.refreshCodexCompletionReminders()
            if enabled {
                TaskNotifier.shared.refreshAuthorizationIfNeeded()
                TaskNotifier.shared.retryFollowUpReminderSetup()
            }
        }
        .onChange(of: codexCompletionReminderMinutes) { _, _ in
            TaskNotifier.shared.refreshCodexCompletionReminders()
        }
        .onAppear {
            authorizationIssue = TaskNotifier.shared.authorizationIssue
            reminderIssue = TaskNotifier.shared.followUpReminderIssue
            TaskNotifier.shared.refreshAuthorizationState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .islandNotificationAuthorizationChanged)) { _ in
            authorizationIssue = TaskNotifier.shared.authorizationIssue
        }
        .onReceive(NotificationCenter.default.publisher(for: .islandReminderAvailabilityChanged)) { _ in
            reminderIssue = TaskNotifier.shared.followUpReminderIssue
        }
    }

    private var notificationsEnabled: Bool {
        attentionRequired || completions || followUpReminders || codexCompletionReminders
    }

    private func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

}

// MARK: - Connected Services

enum SettingsAgentGroup: Hashable {
    case local
    case cloud

    /// Local integrations are the primary setup path; optional Manus cloud
    /// configuration follows them when both groups are visible.
    static func ordered(hasLocalAgents: Bool, showsManus: Bool) -> [Self] {
        var groups: [Self] = []
        if hasLocalAgents { groups.append(.local) }
        if showsManus { groups.append(.cloud) }
        return groups
    }
}

/// Existing connections stay visible. Additional Agents and troubleshooting
/// are disclosed on demand; Preview is a property of each Agent, not a drawer.
private struct ConnectedServicesSection: View {
    let store: TaskStore
    let showsTitle: Bool
    let onRevealDiagnostics: () -> Void
    @Binding private var connectionsOperation: LocalAgentConnectionsOperationState
    @Binding private var agentRoute: SettingsAgentRouteState
    @Binding private var presentationSnapshot: SettingsAgentPresentationSnapshot
    @State private var installationRefreshToken = UUID()
    @State private var hasManagedLocalHooks = false
    @State private var isRefreshingManagedHookState = true
    @State private var managedHookRefreshID = UUID()
    @State private var showDisconnectAllConfirmation = false
    @State private var showsGatewayRestartAfterBulkDisconnect = false
    @State private var showsHermesRestartAfterBulkFailure = false
    @State private var liveReadinessCheckState: LocalLiveReadinessCheckState
    @State private var connectionSnapshotToken = UUID()
    @State private var isRefreshingConnectionStates = true
    @State private var isVisible = false
    @State private var expandedSource: String?
    @State private var showsAvailableAgents = false
    @State private var showsOtherConfiguredAgents = false
    @State private var showsCloudConnection = false
    @State private var showsTroubleshooting = false
    @State private var showsCodexAuthorization = false
    @State private var rowInstallationStates: [String: LocalAgentInstallationOperationState] = [:]
    @State private var openClawRestartSession = OpenClawRestartSessionState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    init(
        store: TaskStore,
        showsTitle: Bool = true,
        initialLiveReadinessSnapshot: LocalLiveReadinessSnapshot? = nil,
        presentationSnapshot: Binding<SettingsAgentPresentationSnapshot>,
        connectionsOperation: Binding<LocalAgentConnectionsOperationState>,
        agentRoute: Binding<SettingsAgentRouteState> = .constant(.init()),
        onRevealDiagnostics: @escaping () -> Void = {}
    ) {
        self.store = store
        self.showsTitle = showsTitle
        self.onRevealDiagnostics = onRevealDiagnostics
        _connectionsOperation = connectionsOperation
        _agentRoute = agentRoute
        _presentationSnapshot = presentationSnapshot
        let initialStates = presentationSnapshot.wrappedValue.connectionStates
        _showsAvailableAgents = State(initialValue: !initialStates.isEmpty
            && presentationSnapshot.wrappedValue.detectedSources.isEmpty
            && initialStates.values.allSatisfy { $0 == .disconnected })
        _showsTroubleshooting = State(initialValue: initialLiveReadinessSnapshot != nil)
        _liveReadinessCheckState = State(
            initialValue: LocalLiveReadinessCheckState(
                snapshot: initialLiveReadinessSnapshot
            )
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showsTitle { sectionTitle("Agent Connections") }

            summaryLine

            switch store.localHookServiceStatus {
            case .retrying, .unavailable, .stopped:
                LocalHookServiceNotice(store: store)
            case .starting, .listening:
                EmptyView()
            }

            if let notice = LocalAgentReportingPresentation.notice(
                store.reportingHealth,
                visibleTaskSources: Set(store.tasks.filter { $0.status == .running || $0.status == .waiting }.map(\.source)),
                language: language
            ) {
                LocalAgentReportingNoticeView(notice: notice, isChecking: liveReadinessCheckState.isChecking) {
                    expandedSource = notice.source
                    checkLiveReadiness(for: notice.source)
                }
                    .task { await store.refreshReportingHealth() }
            } else {
                Color.clear
                    .frame(height: 0)
                    .task { await store.refreshReportingHealth() }
            }

            ForEach(groupedLocalAgents, id: \.group) { entry in
                if entry.group == .notConnected {
                    DisclosureGroup(isExpanded: $showsAvailableAgents) {
                        VStack(alignment: .leading, spacing: 12) {
                            agentRows(entry.descriptors)
                        }
                        .padding(.top, 10)
                    } label: {
                        HStack {
                            Text(L10n.string("Add an Agent", language: language))
                            Spacer()
                            Text("\(entry.descriptors.count)")
                                .monospacedDigit()
                        }
                        .font(Typo.calloutStrong)
                        .foregroundStyle(Palette.Window.textSecondary)
                    }
                    .padding(14)
                    .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
                } else if entry.group == .connected {
                    connectedAgentSections(entry.descriptors)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        groupLabel(
                            entry.group?.title(language: language) ?? L10n.string("Local Agents", language: language),
                            tone: entry.group == .needsAttention ? .attention : .raised
                        )
                        agentRows(entry.descriptors)
                            .windowSurface(
                                radius: Palette.Window.Radius.group,
                                tone: entry.group == .needsAttention ? .attention : .raised
                            )
                    }
                }
            }

            if store.apiKeyStatus == .valid {
                ManusServiceRow(store: store)
                    .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
            } else {
                DisclosureGroup(isExpanded: $showsCloudConnection) {
                    ManusServiceRow(store: store)
                        .padding(.top, 10)
                } label: {
                    Text(L10n.string("Connect Manus cloud", language: language))
                        .font(Typo.calloutStrong)
                }
                .padding(14)
                .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
            }

            DisclosureGroup(isExpanded: $showsTroubleshooting) {
                footer.padding(.top, 10)
            } label: {
                Text(L10n.string("Connection help", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
            }
            if showsGatewayRestartAfterBulkDisconnect {
                GatewayRestartReminder()
                    .padding(.horizontal, 14)
            }
            if showsHermesRestartAfterBulkFailure {
                Text(L10n.string("Hermes connection files may have been restored, but its previous plugin has stopped. Quit and reopen Hermes Desktop to resume observation.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.horizontal, 14)
            }
        }
        .onAppear {
            isVisible = true
            refreshManagedHookState()
            refreshConnectionStates()
        }
        .onChange(of: agentRoute.pending, initial: true) { _, _ in
            revealRequestedAgent()
        }
        .onChange(of: connectionStates) { _, _ in
            revealRequestedAgent()
        }
        .onChange(of: showsAvailableAgents) { _, isExpanded in
            if !isExpanded, let source = agentRoute.pending?.source,
               connectionStates[source] == .disconnected,
               !detectedSources.contains(source) { agentRoute.cancel() }
        }
        .task(id: readyAgentRoute) {
            guard let request = readyAgentRoute else { return }
            await Task.yield()
            guard !Task.isCancelled, readyAgentRoute == request else { return }
            agentRoute.markReady(request)
        }
        .sheet(isPresented: $showsCodexAuthorization) {
            CodexHookAuthorizationSheet(onAuthorized: refreshConnectionStates)
        }
        .onDisappear {
            isVisible = false
            managedHookRefreshID = UUID()
            connectionSnapshotToken = UUID()
            liveReadinessCheckState.invalidate()
            agentRoute.cancel()
        }
        // Manual CLI authorization can happen outside this window.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            installationRefreshToken = UUID()
            refreshConnectionStates()
        }
        .onChange(of: store.localHookServiceStatus) { _, _ in
            liveReadinessCheckState.invalidate()
        }
        .onChange(of: store.localHookEventSources) { _, _ in
            refreshConnectionStates()
        }
        .onChange(of: store.hasReceivedCurrentOpenClawPluginActivity) { _, _ in
            refreshConnectionStates()
        }
        .onChange(of: connectionsOperation.activeOperationID) { _, operationID in
            if operationID != nil {
                liveReadinessCheckState.invalidate()
            }
        }
        .onChange(of: connectionsOperation.completionGeneration) { _, _ in
            installationRefreshToken = UUID()
            refreshManagedHookState()
            refreshConnectionStates()
            liveReadinessCheckState.invalidate()
        }
        .alert(
            L10n.string("Disconnect all local agents?", language: language),
            isPresented: $showDisconnectAllConfirmation
        ) {
            Button(L10n.string("Cancel", language: language), role: .cancel) {}
            Button(
                L10n.string("Disconnect All", language: language),
                role: .destructive
            ) {
                disconnectAllLocalAgents()
            }
        } message: {
            Text(L10n.string(
                "This removes only Dev Island's managed Hook commands from every local Agent configuration. Your other settings and Hooks stay in place. Manus is not affected.",
                language: language
            ))
        }
    }

    // MARK: Grouping

    private var connectionStates: [String: LocalAgentHookConnectionState] {
        presentationSnapshot.connectionStates
    }

    private var detectedSources: Set<String> { presentationSnapshot.detectedSources }

    private func presentedInstallationState(for source: String) -> LocalAgentInstallationState {
        presentationSnapshot.installationState(
            for: source,
            current: rowInstallationStates[source]?.installationState ?? .checking
        )
    }

    private func revealRequestedAgent() {
        guard let source = agentRoute.pending?.source else { return }
        expandedSource = source
        // Explicitly opened connected rows already move into the primary
        // section. Only an undetected, disconnected tool needs a drawer.
        if connectionStates[source] == .disconnected, !detectedSources.contains(source) {
            showsAvailableAgents = true
        }
    }

    private var readyAgentRoute: SettingsAgentRouteRequest? {
        guard let request = agentRoute.pending,
              !isRefreshingConnectionStates,
              LocalAgentRegistry.all.allSatisfy({ connectionStates[$0.source] != nil }),
              let installation = rowInstallationStates[request.source]?.installationState,
              installation != .checking else { return nil }
        return request
    }

    private var awaitingActivitySources: Set<String> {
        Set(LocalAgentRegistry.all.compactMap { descriptor in
            LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: descriptor.source,
                installationState: presentedInstallationState(for: descriptor.source),
                feedback: presentationSnapshot.feedback[descriptor.source] ?? .init(),
                openClawRestartResult: openClawRestartSession.result
            ) ? descriptor.source : nil
        })
    }

    private var groupedLocalAgents: [(group: LocalAgentConnectionGroup?, descriptors: [LocalAgentDescriptor])] {
        LocalAgentRowPresentation.grouped(
            LocalAgentDirectoryPresentation.ordered(LocalAgentRegistry.all),
            states: connectionStates, detectedSources: detectedSources,
            awaitingActivitySources: awaitingActivitySources,
            desktopQuestionsReady: store.codexQuestions.desktopConnectionState == .connected
        )
    }

    private func connectedAgentSections(_ descriptors: [LocalAgentDescriptor]) -> some View {
        let sections = LocalAgentDirectoryPresentation.connectedSections(
            descriptors,
            activeSources: Set(store.tasks.filter { $0.status == .running || $0.status == .waiting }.map(\.source)),
            expandedSource: expandedSource
        )
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                groupLabel(L10n.string("Your Agents", language: language), tone: .raised)
                agentRows(sections.primary)
                    .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
            }
            if !sections.other.isEmpty {
                DisclosureGroup(isExpanded: $showsOtherConfiguredAgents) {
                    agentRows(sections.other).padding(.top, 10)
                } label: {
                    HStack {
                        Text(L10n.string("Other configured Agents", language: language))
                        Spacer()
                        Text("\(sections.other.count)").monospacedDigit()
                    }
                    .font(Typo.calloutStrong)
                    .foregroundStyle(Palette.Window.textSecondary)
                }
                .padding(14)
                .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
            }
        }
    }

    private func agentRows(_ descriptors: [LocalAgentDescriptor]) -> some View {
        VStack(spacing: 0) {
            ForEach(descriptors, id: \.source) { descriptor in
                if descriptor.source != descriptors.first?.source { rowDivider }
                AgentConnectionRow(
                    descriptor: descriptor,
                    store: store,
                    refreshToken: installationRefreshToken,
                    connectionState: connectionStates[descriptor.source],
                    presentedInstallationState: presentedInstallationState(for: descriptor.source),
                    isExpanded: expandedSource == descriptor.source,
                    onToggleExpanded: { toggleExpanded(descriptor.source) },
                    onConnectionChanged: refreshConnectionStates,
                    onAuthorize: { showsCodexAuthorization = true },
                    configurationState: Binding(
                        get: { rowInstallationStates[descriptor.source] ?? LocalAgentInstallationOperationState() },
                        set: {
                            rowInstallationStates[descriptor.source] = $0
                            if isVisible {
                                presentationSnapshot.recordInstallation($0.installationState, for: descriptor.source)
                            }
                        }
                    ),
                    feedback: Binding(
                        get: { presentationSnapshot.feedback[descriptor.source] ?? LocalAgentConnectionFeedback() },
                        set: {
                            // Mutation outcomes are accepted by the shared
                            // operation ID before writing recovery feedback.
                            // Keep that result if the user has left this pane.
                            presentationSnapshot.feedback[descriptor.source] = $0
                            if isVisible, $0.error != nil || $0.showsGatewayRestartReminder {
                                showsAvailableAgents = true
                            }
                        }
                    ),
                    connectionsOperation: $connectionsOperation
                )
                .id(SettingsAgentRouteRequest(source: descriptor.source, id: 0).rowID)
            }
        }
    }

    private var summaryLine: some View {
        Text(LocalAgentRowPresentation.summary(
            descriptors: LocalAgentRegistry.all,
            states: connectionStates,
            language: language,
            awaitingActivitySources: awaitingActivitySources,
            desktopQuestionsReady: store.codexQuestions.desktopConnectionState == .connected
        ))
        .font(Typo.calloutStrong)
        .foregroundStyle(Palette.Window.textSecondary)
        .monospacedDigit()
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func groupLabel(_ text: String, tone: WindowSurfaceTone) -> some View {
        Text(text)
            .font(Typo.calloutStrong)
            .foregroundStyle(
                tone == .attention ? Palette.Window.attentionText : Palette.Window.textSecondary
            )
            .padding(.leading, 14)
    }

    private var rowDivider: some View {
        settingsDivider.padding(.leading, 54)
    }

    private func toggleExpanded(_ source: String) {
        agentRoute.cancel()
        withAnimation(reduceMotion ? nil : Motion.layout) {
            expandedSource = expandedSource == source ? nil : source
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            readinessCard
            localAgentMaintenanceRow
        }
        .padding(.top, 6)
    }

    private var readinessCard: some View {
        LocalLiveReadinessCard(
            snapshot: liveReadinessCheckState.snapshot,
            isChecking: liveReadinessCheckState.isChecking,
            isMutationInProgress: connectionsOperation.isMutating,
            onCheck: checkLiveReadiness
        )
    }

    private var localAgentMaintenanceRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(maintenanceMessage ?? maintenanceStatusMessage)
                .font(Typo.caption)
                .foregroundStyle(maintenanceFailed
                                 ? Palette.Window.destructive
                                 : Palette.Window.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if connectionsOperation.isMutating || isRefreshingManagedHookState {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(
                        maintenanceProgressAccessibilityLabel
                    )
            } else {
                Button(role: .destructive) {
                    showDisconnectAllConfirmation = true
                } label: {
                    Text(L10n.string(
                        hasManagedLocalHooks ? "Disconnect all local Agents…" : "All Disconnected",
                        language: language
                    ))
                }
                .buttonStyle(.window(.quiet))
                .disabled(!hasManagedLocalHooks || isRefreshingManagedHookState)
                .accessibilityHint(
                    L10n.string(
                        "Removes only Dev Island's managed Hooks from every local Agent",
                        language: language
                    )
                )
            }
        }
        .padding(.horizontal, 14)
    }

    // MARK: Data

    /// One read-only diagnostics pass classifies every row and resolves the
    /// Codex authorization gate through the signed CLI. It never writes.
    private func refreshConnectionStates() {
        let token = UUID()
        connectionSnapshotToken = token
        isRefreshingConnectionStates = true
        agentRoute.deferReveal()
        let hookEventSources = store.localHookEventSources
        let pluginActivityRevision = store.openClawPluginActivityRevision
        let hasCurrentPluginActivity = store.hasReceivedCurrentOpenClawPluginActivity
        let applications = LocalAgentDiscovery.applicationSources(from: LocalAgentRegistry.all)

        Task { @MainActor in
            let (snapshot, discovered) = await Task.detached(priority: .utility) {
                (LocalAgentHookDiagnostics.snapshotResolvingVendorActivation(hookEventSources: hookEventSources,
                hasReceivedCurrentOpenClawPluginActivity: hasCurrentPluginActivity),
                 LocalAgentDiscovery.sources(from: LocalAgentRegistry.all, applicationSources: applications))
            }.value
            guard connectionSnapshotToken == token else { return }
            guard pluginActivityRevision == store.openClawPluginActivityRevision else {
                refreshConnectionStates()
                return
            }
            isRefreshingConnectionStates = false
            let states = Dictionary(
                snapshot.agents.map { ($0.source, $0.state) },
                uniquingKeysWith: { first, _ in first }
            )
            guard states != connectionStates || discovered != detectedSources else { return }
            if connectionStates.isEmpty, !states.isEmpty,
               discovered.isEmpty, states.values.allSatisfy({ $0 == .disconnected }) {
                showsAvailableAgents = true
            }
            withAnimation(reduceMotion ? nil : Motion.layout) {
                presentationSnapshot.connectionStates = states
                presentationSnapshot.detectedSources = discovered
            }
        }
    }

    private func refreshManagedHookState() {
        let refreshID = UUID()
        managedHookRefreshID = refreshID
        isRefreshingManagedHookState = true

        Task { @MainActor in
            let hasManagedHooks = await LocalAgentConfigurationExecutor.run(
                priority: .utility
            ) {
                LocalAgentHookMaintenance.hasManagedHooks()
            }
            guard managedHookRefreshID == refreshID else { return }
            hasManagedLocalHooks = hasManagedHooks
            isRefreshingManagedHookState = false
        }
    }

    private func checkLiveReadiness() {
        checkLiveReadiness(for: liveReadinessCheckState.source)
    }

    private func checkLiveReadiness(for source: String?) {
        guard let checkID = liveReadinessCheckState.begin(source: source) else { return }
        showsTroubleshooting = true
        onRevealDiagnostics()

        Task { @MainActor in
            let snapshot = await Task.detached(priority: .userInitiated) {
                await LocalLiveReadinessProbe().snapshot()
            }.value
            liveReadinessCheckState.accept(snapshot, for: checkID)
        }
    }

    private func disconnectAllLocalAgents() {
        guard !OpenClawRestartSessionState.shared.isBusy else { return }
        guard let operationID = connectionsOperation.beginDisconnectAll() else { return }
        store.setHermesNativeApprovalsEnabled(false)
        store.setOpenClawNativeApprovalsEnabled(false)
        let hadOpenClawConnection = connectionStates["openclaw"] != .disconnected
        let hadHermesConnection = connectionStates["hermes"] != .disconnected
        showsHermesRestartAfterBulkFailure = false
        store.resetLocalHookActivationEvidence()
        managedHookRefreshID = UUID()
        isRefreshingManagedHookState = false
        liveReadinessCheckState.invalidate()

        Task { @MainActor in
            let outcome = await LocalAgentConfigurationExecutor.run(
                priority: .userInitiated
            ) {
                LocalAgentMaintenanceWorker.disconnectAll()
            }
            if outcome != .failed { OpenClawRestartSessionState.shared.configurationChanged() }
            guard connectionsOperation.completeDisconnectAll(outcome, for: operationID) else { return }
            // Rollback restores bytes, not the identity of a revoked runtime marker.
            store.resetLocalHookActivationEvidence()
            showsHermesRestartAfterBulkFailure = outcome == .failed && hadHermesConnection
            if outcome != .failed {
                showsGatewayRestartAfterBulkDisconnect = hadOpenClawConnection
            }
        }
    }

    private var maintenanceFailed: Bool {
        connectionsOperation.maintenanceOutcome == .failed
    }

    private var maintenanceStatusMessage: String {
        let key: String
        if connectionsOperation.isDisconnectingAll {
            key = "Disconnecting local Agents…"
        } else if connectionsOperation.isMutating {
            key = "Finishing the current Agent change…"
        } else if isRefreshingManagedHookState {
            key = "Checking managed Hooks…"
        } else if hasManagedLocalHooks {
            key = "Remove every Dev Island Hook while preserving user-owned configuration."
        } else {
            key = "No Dev Island Hooks are installed."
        }
        return L10n.string(key, language: language)
    }

    private var maintenanceProgressAccessibilityLabel: String {
        let key: String
        if connectionsOperation.isDisconnectingAll {
            key = "Disconnecting all local agents"
        } else if connectionsOperation.isMutating {
            key = "Updating local Agent Hooks"
        } else {
            key = "Checking managed Hooks"
        }
        return L10n.string(key, language: language)
    }

    private var maintenanceMessage: String? {
        switch connectionsOperation.maintenanceOutcome {
        case nil:
            return nil
        case .noChanges?:
            return L10n.string(
                "No Dev Island Hooks were installed.",
                language: language
            )
        case let .disconnected(count)?:
            return L10n.format(
                count == 1
                    ? "Disconnected %lld local Agent. User settings were preserved."
                    : "Disconnected %lld local Agents. User settings were preserved.",
                language: language,
                Int64(count)
            )
        case .failed?:
            return L10n.string(
                "Couldn't disconnect local Agents. User settings were preserved.",
                language: language
            )
        }
    }
}

/// One calm preflight surface for the two shipping bidirectional Agents. It
/// deliberately shows only the next useful action; individual rows remain the
/// place where the user chooses to modify managed Hook configuration.
private struct LocalLiveReadinessCard: View {
    let snapshot: LocalLiveReadinessSnapshot?
    let isChecking: Bool
    let isMutationInProgress: Bool
    let onCheck: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    private var content: LocalLiveReadinessPresentation.Content {
        LocalLiveReadinessPresentation.content(
            snapshot: snapshot,
            isChecking: isChecking,
            language: language
        )
    }

    var body: some View {
        HStack(spacing: 12) {
            AnimatedDotMatrixMark(
                color: tint,
                size: 18,
                motion: content.tone == .checking ? .orbiting : .still,
                pattern: pattern,
                intensity: intensity,
                isAnimated: content.tone == .checking && !reduceMotion
            )
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot == nil && !isChecking
                     ? L10n.string("Island not reacting?", language: language)
                     : content.title)
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
                Text(content.detail)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Button(action: onCheck) {
                HStack(spacing: 6) {
                    if isChecking {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityHidden(true)
                    }
                    Text(L10n.string(buttonTitle, language: language))
                }
            }
            .buttonStyle(.window(.secondary))
            .disabled(isChecking || isMutationInProgress)
            .accessibilityHint(
                L10n.string(
                    "Checks local CLI versions, managed Hooks, Codex trust, and the private listener without changing configuration.",
                    language: language
                )
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .windowSurface(radius: Palette.Window.Radius.group, tone: surfaceTone)
        .accessibilityElement(children: .contain)
    }

    private var buttonTitle: String {
        if isChecking { return "Checking…" }
        return snapshot == nil ? "Check this Mac" : "Check again"
    }

    private var tint: Color {
        switch content.tone {
        case .neutral:   return Palette.Window.textSecondary
        case .checking:  return Palette.Window.stateRunning
        case .retry:     return Palette.Window.stateRunning
        case .ready:     return Palette.Window.stateCompleted
        case .attention: return Palette.Window.stateWaiting
        }
    }

    private var pattern: DotMatrixMark.Pattern {
        switch content.tone {
        case .neutral:   return .field
        case .checking:  return .orbit
        case .retry:     return .ring
        case .ready:     return .plus
        case .attention: return .ring
        }
    }

    private var intensity: Double {
        switch content.tone {
        case .neutral: return 0.78
        case .retry: return 0.90
        case .checking, .ready, .attention: return 0.96
        }
    }

    private var surfaceTone: WindowSurfaceTone {
        switch content.tone {
        case .attention: return .attention
        case .neutral, .checking, .retry, .ready: return .raised
        }
    }
}

/// Quiet Agents-page notice for a vendor that is working while its Hooks
/// deliver nothing: the one situation where a blank island is a bug, not a
/// quiet day.
private struct LocalAgentReportingNoticeView: View {
    let notice: LocalAgentReportingNotice
    let isChecking: Bool
    let onCheck: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AnimatedDotMatrixMark(
                color: Palette.Window.attention,
                size: 16,
                motion: .attention,
                pattern: .ring,
                intensity: 0.96,
                isAnimated: !reduceMotion
            )
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
                Text(notice.hint)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(L10n.string(isChecking ? "Checking…" : "Check connection", language: language), action: onCheck)
                .buttonStyle(.window(.secondary))
                .disabled(isChecking)
                .accessibilityLabel(L10n.format(
                    isChecking ? "Checking %@ reporting" : "Check %@ reporting",
                    language: language,
                    LocalAgentRegistry.descriptor(for: notice.source)?.displayName ?? notice.source
                ))
                .accessibilityIdentifier("settings-agent-\(notice.source)-check-reporting")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .windowSurface(radius: Palette.Window.Radius.group, tone: .attention)
        .accessibilityElement(children: .contain)
    }
}

/// Appears only when the shared loopback listener needs attention. Healthy
/// operation stays quiet; failed delivery must not masquerade as a connected
/// integration whose events are silently disappearing.
private struct LocalHookServiceNotice: View {
    let store: TaskStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AnimatedDotMatrixMark(
                color: tint,
                size: 16,
                motion: isRecovering ? .orbiting : .attention,
                pattern: isRecovering ? .orbit : .ring,
                intensity: 0.96,
                isAnimated: !reduceMotion
            )
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string(title, language: language))
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
                Text(L10n.string(detail, language: language))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(L10n.string("Retry Now", language: language)) {
                store.retryLocalHookService()
            }
            .buttonStyle(.window(.secondary))
            .accessibilityHint(
                L10n.string("Restarts the local Agent listener", language: language)
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .windowSurface(radius: Palette.Window.Radius.group, tone: .attention)
        .accessibilityElement(children: .contain)
    }

    private var isRecovering: Bool {
        switch store.localHookServiceStatus {
        case .retrying, .starting: return true
        case .unavailable, .stopped, .listening: return false
        }
    }

    private var title: String {
        switch store.localHookServiceStatus {
        case .retrying:
            return "Agent listener is reconnecting"
        case .unavailable:
            return "Agent listener is offline"
        case .stopped:
            return "Agent listener is stopped"
        case .starting:
            return "Agent listener is starting"
        case .listening:
            return "Agent listener is ready"
        }
    }

    private var detail: String {
        switch store.localHookServiceStatus {
        case .retrying(let attempt, let limit):
            return L10n.format(
                "Couldn't open the local port. Retrying automatically (%lld of %lld).",
                language: language,
                Int64(attempt),
                Int64(limit)
            )
        case .unavailable:
            return "Local Agent sessions cannot update until Dev Island can use port 7824."
        case .stopped:
            return "Restart the local listener to resume Agent session updates."
        case .starting:
            return "Preparing the private loopback connection."
        case .listening:
            return "Local Agent events are arriving through this Mac only."
        }
    }

    private var tint: Color {
        switch store.localHookServiceStatus {
        case .retrying:
            return Palette.Window.attention
        case .unavailable, .stopped:
            return Palette.Window.stateFailed
        case .starting, .listening:
            return Palette.Window.stateRunning
        }
    }
}

// MARK: - Manus row

private struct ManusServiceRow: View {
    let store: TaskStore

    @State private var apiKeyDraft: String = ""
    @State private var isSubmitting = false
    @State private var lastError: String?
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AgentStateTile(
                    state: store.apiKeyStatus == .valid ? .connected : .disconnected,
                    isBusy: isSubmitting,
                    source: "manus"
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Manus").font(Typo.bodyStrong)
                    Text(L10n.string(statusLine, language: language))
                        .font(Typo.callout)
                        .foregroundStyle(Palette.Window.textSecondary)
                }
                Spacer()
                trailingControl
            }

            // Show key entry when not configured / invalid. When valid,
            // show a "Disconnect" button only — no need to expose the key.
            if store.apiKeyStatus != .valid {
                keyField
                    .padding(.leading, 40)
            }

            if let lastError {
                Text(lastError)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.destructive)
                    .padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var statusLine: String {
        ManusConnectionStatusPresentation.message(
            apiKeyStatus: store.apiKeyStatus,
            connectionStatus: store.connectionStatus,
            language: language
        )
    }

    @ViewBuilder
    private var trailingControl: some View {
        if isSubmitting {
            ProgressView().controlSize(.small)
        } else if store.apiKeyStatus == .valid {
            Button(role: .destructive) {
                Task { await disconnect() }
            } label: {
                Text(L10n.string("Disconnect", language: language))
            }
            .buttonStyle(.window(.quiet))
            .accessibilityLabel(L10n.format("Disconnect %@", language: language, "Manus"))
            .accessibilityIdentifier("settings-agent-manus-disconnect")
        } else {
            Button {
                Task { await connect() }
            } label: {
                Text(L10n.string("Connect", language: language))
            }
            .buttonStyle(.window(.secondary))
            .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel(L10n.format("Connect %@", language: language, "Manus"))
            .accessibilityIdentifier("settings-agent-manus-connect")
        }
    }

    /// A persistent label above the field: the `sk-…` format hint is a
    /// placeholder and disappears the moment typing starts.
    private var keyField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.string("Manus API key", language: language))
                .font(Typo.caption.weight(.medium))
                .foregroundStyle(Palette.Window.textSecondary)
                .accessibilityHidden(true)

            // Per S's docs/manus-api-field-notes.md, the real API key
            // format is `sk-…` (not the `mk_live_…` from the public docs
            // example). Placeholder updated to match what users actually
            // get from manus.im.
            SecureField(
                L10n.string("Manus API key", language: language),
                text: $apiKeyDraft,
                prompt: Text(verbatim: "sk-…")
            )
                .textFieldStyle(.plain)
                .font(Typo.mono)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    Capsule()
                        .fill(Palette.Window.field)
                        .overlay {
                            Capsule()
                                .strokeBorder(Palette.Window.hairlineStrong, lineWidth: 0.75)
                        }
                )
                .onSubmit {
                    guard !apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    Task { await connect() }
                }
        }
    }

    @MainActor
    private func connect() async {
        let key = apiKeyDraft.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        isSubmitting = true
        lastError = nil
        defer { isSubmitting = false }
        do {
            try await store.configureAPIKey(key)
            apiKeyDraft = ""
        } catch {
            lastError = ManusConnectionErrorPresentation.message(
                for: error,
                language: language
            )
        }
    }

    @MainActor
    private func disconnect() async {
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await store.clearAPIKey()
            apiKeyDraft = ""
            lastError = nil
        } catch {
            lastError = L10n.string(
                "Disconnected, but the saved key couldn’t be removed. Retry Disconnect before uninstalling.",
                language: language
            )
        }
    }

}

// MARK: - Local agent row (registry-driven)

/// One Agent, one sentence, one control. Connected rows expand into an inset
/// panel that explains what arrives and lets the user disconnect; the Codex
/// authorization sheet and the monitoring toggle live there too. Row
/// identity (name, subtitle, config path) comes entirely from the Agent's
/// `LocalAgentDescriptor`; enabling installs Hook entries through the
/// generic `LocalHooksInstaller` and sessions report to `LocalHookServer`.
private struct AgentConnectionRow: View {
    let descriptor: LocalAgentDescriptor
    let store: TaskStore
    let refreshToken: UUID
    let connectionState: LocalAgentHookConnectionState?
    var presentedInstallationState: LocalAgentInstallationState = .checking
    let isExpanded: Bool
    let onToggleExpanded: () -> Void
    let onConnectionChanged: () -> Void
    let onAuthorize: () -> Void
    @Binding var configurationState: LocalAgentInstallationOperationState
    @Binding var feedback: LocalAgentConnectionFeedback
    @Binding var connectionsOperation: LocalAgentConnectionsOperationState
    var inspectsConfiguration = true

    @State private var restartSession = OpenClawRestartSessionState.shared
    @State private var showsOpenClawAccessApproval = false
    @State private var showsHermesApprovalAccess = false
    @State private var showsOpenClawApprovalAccess = false
    @State private var showsManualConnectionHelp = false
    @State private var codexOpenFailed = false
    @State private var pendingOpenClawAccessApproval: PendingOpenClawAccessApproval?
    @State private var pluginStoragePanel: NSOpenPanel?
    @State private var pluginStorageAnchor = PluginStoragePanelAnchorView(frame: .zero)
    @State private var isHovering = false
    @State private var copiedActivationCommand = false
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    private var installer: LocalHooksInstaller { .init(descriptor) }
    private var action: LocalAgentRowAction {
        LocalAgentRowPresentation.action(
            for: connectionState, descriptor: descriptor,
            hermesPluginEnabled: displayedInstallationState == .checking
                ? nil : displayedInstallationState == .current,
            openClawRestartPending: inspectsConfiguration && restartSession.hasPendingRequest,
            desktopQuestionsReady: store.codexQuestions.desktopConnectionState == .connected
        )
    }
    /// Only a user-initiated change replaces the row's control with progress;
    /// the quiet background re-inspection keeps the section's known state.
    private var isBusy: Bool {
        configurationState.activeMutation != nil || (descriptor.source == "openclaw"
            && inspectsConfiguration && restartSession.isBusy)
    }

    private var displayedInstallationState: LocalAgentInstallationState {
        configurationState.installationState == .checking
            ? presentedInstallationState : configurationState.installationState
    }

    /// Cached labels never stand in for the mounted row's current inspection.
    private var isCheckingConfiguration: Bool {
        inspectsConfiguration && (configurationState.installationState == .checking
            || configurationState.isBusy)
    }

    private var canExpand: Bool {
        descriptor.source == "codex" || (connectionState != nil && connectionState != .disconnected)
            || (descriptor.source == "hermes" && feedback.hermesStorageStatus != nil)
            || (descriptor.source == "openclaw" && feedback.openClawStorageStatus != nil)
    }

    private var openClawRestartResult: OpenClawGatewayRestartResult? {
        descriptor.source == "openclaw" && inspectsConfiguration ? restartSession.result : nil
    }

    private var openClawConnectionCheckMessage: String? {
        guard descriptor.source == "openclaw", inspectsConfiguration else { return nil }
        if restartSession.isCheckingConnection { return "Checking Gateway…" }
        return restartSession.connectionCheckResult.map(OpenClawConnectionCheckPresentation.messageKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            connectionHeader
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .background(rowHighlight)
                .onHover { isHovering = $0 }
                .accessibilityElement(children: .contain)
                .accessibilityHint(
                    action == .expand
                        ? L10n.string(isExpanded ? "Hide details" : "Show details", language: language)
                        : ""
                )

            if descriptor.source == "codex" {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.string("Desktop questions", language: language)).font(Typo.caption.weight(.medium))
                    Text(L10n.string(CodexDesktopQuestionConnectionPresentation.statusKey(
                        store.codexQuestions.desktopConnectionState), language: language))
                        .font(Typo.callout)
                    if CodexDesktopQuestionConnectionPresentation.offersNativeFallback(
                        store.codexQuestions.desktopConnectionState) {
                        Button(L10n.string("Open Codex", language: language)) {
                            openCodexDesktop()
                        }
                        .buttonStyle(.window(.quiet))
                        if codexOpenFailed {
                            Text(L10n.string("Could not open Codex. Open it from Applications.", language: language))
                                .font(Typo.caption)
                        }
                    }
                }
                .foregroundStyle(Palette.Window.textSecondary)
                .padding(.horizontal, 14)
                .padding(.leading, 40)
                .padding(.bottom, 10)
            }

            if let lastError = feedback.error {
                Text(lastError)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.destructive)
                    .padding(.horizontal, 14)
                    .padding(.leading, 40)
                    .padding(.bottom, 10)
            }

            if let result = openClawRestartResult, !store.hasReceivedCurrentOpenClawPluginActivity {
                Text(L10n.string(OpenClawRestartPresentation.messageKey(result), language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.leading, 40)
                    .padding(.bottom, 10)
            }

            if let message = openClawConnectionCheckMessage {
                Text(L10n.string(message, language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.leading, 40)
                    .padding(.bottom, 10)
            }

            if feedback.showsGatewayRestartReminder,
               !restartSession.hasPendingRequest,
               !store.hasReceivedCurrentOpenClawPluginActivity {
                GatewayRestartReminder()
                    .padding(.horizontal, 14)
                    .padding(.leading, 40)
                    .padding(.bottom, 10)
            }

            if feedback.hermesMayNeedRestart, !store.localHookEventSources.contains("hermes") {
                Text(L10n.string("If activity does not appear, quit and reopen Hermes when your current work is finished.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.leading, 40)
                    .padding(.bottom, 10)
            }

            if isExpanded, canExpand {
                details
                    .padding(.horizontal, 14)
                    .padding(.leading, 40)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(PluginStoragePanelAnchor(view: pluginStorageAnchor).allowsHitTesting(false))
        .onAppear {
            isVisible = true
            refreshInstallationState()
        }
        .onChange(of: refreshToken) { _, _ in refreshInstallationState() }
        .onChange(of: store.hasReceivedCurrentOpenClawPluginActivity, initial: true) { _, _ in
            guard descriptor.source == "openclaw", inspectsConfiguration else { return }
            restartSession.observeCurrentPluginActivity(
                hasCurrentPluginActivityAfterReset: store.hasReceivedCurrentOpenClawPluginActivity)
        }
        .onDisappear {
            isVisible = false
            showsHermesApprovalAccess = false
            showsOpenClawApprovalAccess = false
            cancelOpenClawAccessApproval()
            pluginStoragePanel?.cancel(nil)
            pluginStoragePanel = nil
        }
        .alert(L10n.string("Handle Hermes approvals on the island?", language: language),
               isPresented: $showsHermesApprovalAccess) {
            Button(L10n.string("Cancel", language: language), role: .cancel) {}
            Button(L10n.string("Enable approvals", language: language)) {
                guard isVisible, !isCheckingConfiguration, configurationState.installationState == .current,
                      !connectionsOperation.isMutating else { return }
                store.setHermesNativeApprovalsEnabled(true)
            }
        } message: {
            Text(L10n.string("Show Hermes approval commands and descriptions on this Mac. Choosing Allow once or Deny on the island sends that decision to the exact pending request in Hermes. No decision is made automatically.", language: language))
        }
        .alert(L10n.string("Handle OpenClaw approvals on the island?", language: language),
               isPresented: $showsOpenClawApprovalAccess) {
            Button(L10n.string("Cancel", language: language), role: .cancel) {}
            Button(L10n.string("Enable approvals", language: language)) {
                guard isVisible, !isCheckingConfiguration, configurationState.installationState == .current,
                      !connectionsOperation.isMutating else { return }
                store.setOpenClawNativeApprovalsEnabled(true)
            }
        } message: {
            Text(L10n.string("Show OpenClaw command and plugin approval details on this Mac. The existing Gateway plugin sends only your explicit Allow once or Deny to the exact pending request. Decisions are never automatic. A safe Gateway restart may be needed to load the updated connection.", language: language))
        }
        .alert(
            L10n.string("Allow OpenClaw conversation access?", language: language),
            isPresented: $showsOpenClawAccessApproval
        ) {
            Button(L10n.string("Cancel", language: language), role: .cancel) {
                cancelOpenClawAccessApproval()
            }
            Button(L10n.string("Allow and connect", language: language)) {
                approveOpenClawAccess()
            }
        } message: {
            Text(L10n.string(
                "OpenClaw requires conversation access for this observer, so its hooks can receive prompts and conversation history. Dev Island reads only run IDs, session metadata and the run trigger; it does not read or send conversation content. It sends activity only to this Mac. Cancel leaves your configuration unchanged.",
                language: language
            ))
        }
        .onChange(of: showsOpenClawAccessApproval) { _, isPresented in
            guard !isPresented else { return }
            // Let an alert button consume the pending review first. Other
            // dismissals cancel it and release both mutation owners.
            Task { @MainActor in
                await Task.yield()
                guard !showsOpenClawAccessApproval else { return }
                cancelOpenClawAccessApproval()
            }
        }
    }

    private func openCodexDesktop() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") else {
            codexOpenFailed = true
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            Task { @MainActor in codexOpenFailed = error != nil }
        }
    }

    @ViewBuilder
    private var connectionHeader: some View {
        if action == .expand {
            Button(action: onToggleExpanded) {
                HStack(spacing: 12) {
                    headline
                    Spacer(minLength: 8)
                    trailingControl
                }
                .contentShape(Rectangle())
            }
                .buttonStyle(.plain)
                .disabled(isBusy)
        } else {
            HStack(spacing: 12) {
                if canExpand {
                    Button(action: onToggleExpanded) {
                        HStack(spacing: 8) {
                            headline
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Palette.Window.textTertiary)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                        .buttonStyle(.plain)
                        .disabled(isBusy)
                        .help(L10n.string(isExpanded ? "Hide details" : "Show details", language: language))
                } else {
                    headline
                }
                Spacer(minLength: 8)
                trailingControl
            }
        }
    }

    private var rowHighlight: some View {
        Rectangle()
            .fill(
                isExpanded
                    ? Palette.Window.ink.opacity(0.035)
                    : (isHovering && action == .expand ? Palette.Window.hover : .clear)
            )
    }

    private var headline: some View {
        HStack(spacing: 12) {
            AgentStateTile(state: desktopQuestionsOnly ? .connected : connectionState,
                           isBusy: isBusy, source: descriptor.source)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(descriptor.displayName)
                        .font(Typo.bodyStrong)
                        .foregroundStyle(Palette.Window.ink)
                    if descriptor.releaseStage == .preview {
                        Text(L10n.string("Preview release", language: language))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                            .help(L10n.string("Preview connection. Some activity and approval behavior is still being verified.", language: language))
                    }
                }
                Text(statusLine)
                    .font(Typo.callout)
                    .foregroundStyle(
                        action == .authorize || action == .update || action == .activate || action == .restartGateway
                            ? Palette.Window.attentionText
                            : Palette.Window.textSecondary
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

        }
    }

    @ViewBuilder
    private var trailingControl: some View {
        if isBusy {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityHidden(true)
                Text(L10n.string(
                    configurationState.activeMutation?.progressLocalizationKey
                        ?? (descriptor.source == "openclaw" && restartSession.isRequesting
                            ? "Requesting safe restart…" : "Checking…"),
                    language: language
                ))
            }
            .font(Typo.caption.weight(.medium))
            .foregroundStyle(Palette.Window.textSecondary)
            .accessibilityElement(children: .combine)
        } else {
            switch action {
            case .expand:
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.Window.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(reduceMotion ? nil : Motion.layout, value: isExpanded)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)

            case .authorize:
                Button {
                    onAuthorize()
                } label: {
                    Text(CodexTrustGuidance.actionTitle(language: language))
                }
                .buttonStyle(.window(.primary))
                .disabled(connectionsOperation.isMutating || isBusy || isCheckingConfiguration)
                .accessibilityHint(L10n.string(
                    "Review the exact commands before authorizing Dev Island hooks",
                    language: language
                ))

            case .update:
                Button {
                    apply(.update)
                } label: {
                    Text(L10n.string("Repair connection", language: language))
                }
                .buttonStyle(.window(.primary))
                .disabled(connectionsOperation.isMutating || isBusy || isCheckingConfiguration)
                .accessibilityLabel(L10n.format("Repair %@ connection", language: language, descriptor.displayName))
                .accessibilityIdentifier("settings-agent-\(descriptor.source)-repair")

            case .connect:
                Button {
                    apply(.enable)
                } label: {
                    Text(L10n.string(descriptor.source == "hermes" ? "Connect and enable"
                         : descriptor.source == "codex" ? "Connect approvals" : "Connect", language: language))
                }
                .buttonStyle(.window(.secondary))
                .disabled(connectionsOperation.isMutating || configurationState.isBusy || connectionState == nil)
                .accessibilityLabel(L10n.format(
                    descriptor.source == "hermes" ? "Connect and enable %@"
                        : descriptor.source == "codex" ? "Connect %@ approvals" : "Connect %@",
                    language: language,
                    descriptor.displayName
                ))
                .accessibilityIdentifier("settings-agent-\(descriptor.source)-connect")

            case .restartGateway:
                Button(L10n.string("Safely restart and connect", language: language)) {
                    apply(.restartOpenClaw)
                }
                .buttonStyle(.window(.primary))
                .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)

            case .activate:
                Button {
                    apply(.activateHermes)
                } label: {
                    Text(L10n.string("Connect and enable", language: language))
                }
                .buttonStyle(.window(.primary))
                .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)
                .accessibilityLabel(L10n.format("Connect and enable %@", language: language, descriptor.displayName))
                .accessibilityIdentifier("settings-agent-\(descriptor.source)-activate")
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if descriptor.source == "hermes", let status = feedback.hermesStorageStatus {
                hermesStorageDetails(status)
            }
            if descriptor.source == "openclaw", let status = feedback.openClawStorageStatus {
                openClawStorageDetails(status)
            }
            if descriptor.releaseStage == .preview {
                Text(L10n.string("Preview connection. Some activity and approval behavior is still being verified.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let guidance = LocalAgentRowPresentation.activationGuidance(
                for: descriptor, state: connectionState, language: language,
                hermesPluginEnabled: displayedInstallationState == .current,
                openClawRestartResult: openClawRestartResult
            ) {
                Text(guidance)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if descriptor.source != "hermes", let command = descriptor.hookActivationRequirement.reviewCommand {
                    DisclosureGroup(isExpanded: $showsManualConnectionHelp) {
                        HStack(alignment: .top, spacing: 12) {
                            Text(command)
                                .font(Typo.mono)
                                .foregroundStyle(Palette.Window.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button {
                                NSPasteboard.general.clearContents()
                                copiedActivationCommand = NSPasteboard.general.setString(command, forType: .string)
                            } label: {
                                Text(L10n.string(copiedActivationCommand ? "Copied" : "Copy command", language: language))
                            }
                            .buttonStyle(.window(.secondary))
                        }
                        .padding(.top, 6)
                    } label: {
                        Text(L10n.string("Manual connection help", language: language))
                            .font(Typo.callout)
                    }
                }
            }
            VStack(spacing: 0) {
                if descriptor.source == "codex" {
                    detailLine(
                        title: L10n.string("Task activity", language: language),
                        subtitle: L10n.string(
                            "Reads local session logs. Data stays on this Mac.",
                            language: language
                        )
                    ) {
                        Toggle(
                            L10n.string("Task activity", language: language),
                            isOn: Binding(
                                get: { store.codexSessionMonitoringEnabled },
                                set: { store.setCodexSessionMonitoringEnabled($0) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Palette.Window.ink)
                    }
                    Text(CodexSessionMonitoringPresentation.status(
                        store.codexSessionMonitorStatus, language: language
                    ))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
                    settingsDivider
                    detailLine(
                        title: L10n.string("Task checklists", language: language),
                        subtitle: L10n.string(
                            "Show confirmed steps from the current Codex turn. Turning this off clears them; turning it back on shows subsequent plan updates. Kept in memory only; requires Task activity.",
                            language: language)
                    ) {
                        Toggle(L10n.string("Task checklists", language: language), isOn: Binding(
                            get: { store.codexTaskChecklistsEnabled },
                            set: { store.setCodexTaskChecklistsEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Palette.Window.ink)
                    }
                    settingsDivider
                    detailLine(
                        title: L10n.string("Final reply previews", language: language),
                        subtitle: L10n.string(
                            "Shows new final replies from local session logs for five minutes after completion. Kept in memory only; never saved. Requires Task activity.",
                            language: language)
                    ) {
                        Toggle(L10n.string("Final reply previews", language: language), isOn: Binding(
                            get: { store.codexCompletionRecapsEnabled },
                            set: { store.setCodexCompletionRecapsEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Palette.Window.ink)
                    }
                    settingsDivider
                }

                detailLine(
                    title: L10n.string("Approvals", language: language),
                    subtitle: connectionState == .disconnected
                        ? L10n.string("Connect approvals to answer permission requests on the island.", language: language)
                        : approvalsSubtitle
                ) {
                    if descriptor.source == "codex", connectionState != .disconnected, connectionState != nil {
                        Button {
                            onAuthorize()
                        } label: {
                            Text(L10n.string("View commands", language: language))
                        }
                        .buttonStyle(.window(.quiet))
                        .accessibilityHint(L10n.string(
                            "Review the exact commands before authorizing Dev Island hooks",
                            language: language
                        ))
                    } else if descriptor.source == "codex", connectionState == .disconnected {
                        Button(L10n.string("Connect approvals", language: language)) {
                            apply(.enable)
                        }
                        .buttonStyle(.window(.secondary))
                        .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)
                        .accessibilityLabel(L10n.format("Connect %@ approvals from details", language: language, descriptor.displayName))
                        .accessibilityIdentifier("settings-agent-\(descriptor.source)-details-connect-approvals")
                    } else if descriptor.source == "hermes" {
                        Toggle(L10n.string("Handle approvals on the island", language: language),
                               isOn: Binding(get: { store.hermesNativeApprovalsEnabled }, set: { enabled in
                            if enabled { showsHermesApprovalAccess = true }
                            else { store.setHermesNativeApprovalsEnabled(false) }
                        }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Palette.Window.ink)
                        .disabled(connectionsOperation.isMutating || isBusy
                            || (!store.hermesNativeApprovalsEnabled
                                && (isCheckingConfiguration || configurationState.installationState != .current)))
                    } else if descriptor.source == "openclaw" {
                        Toggle(L10n.string("Handle approvals on the island", language: language),
                               isOn: Binding(get: { store.openClawNativeApprovalsEnabled }, set: { enabled in
                            if enabled { showsOpenClawApprovalAccess = true }
                            else { store.setOpenClawNativeApprovalsEnabled(false) }
                        }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Palette.Window.ink)
                        .disabled(connectionsOperation.isMutating || isBusy
                            || (!store.openClawNativeApprovalsEnabled
                                && (isCheckingConfiguration || configurationState.installationState != .current)))
                    }
                }
                if descriptor.source == "codex" {
                    Text(L10n.string("Use a connected tool as usual. Your first activity confirms the connection here.", language: language))
                        .font(Typo.callout)
                        .foregroundStyle(Palette.Window.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                }
            }
            .windowSurface(radius: Palette.Window.Radius.inset, tone: .inset)

            if connectionState != .disconnected, connectionState != nil {
                HStack(spacing: 12) {
                    Button(L10n.string("Check connection", language: language)) {
                        checkConnection()
                    }
                    .buttonStyle(.window(.secondary))
                    .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)
                    .accessibilityLabel(L10n.format("Check %@ connection", language: language, descriptor.displayName))
                    .accessibilityIdentifier("settings-agent-\(descriptor.source)-check-connection")
                    if action != .update {
                        Button(L10n.string("Repair connection", language: language)) { apply(.update) }
                            .buttonStyle(.window(.quiet))
                            .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)
                            .accessibilityLabel(L10n.format("Repair %@ connection", language: language, descriptor.displayName))
                            .accessibilityIdentifier("settings-agent-\(descriptor.source)-repair")
                    }
                }

                Button(role: .destructive) {
                    apply(.disable)
                } label: {
                    Text(L10n.string("Disconnect", language: language))
                }
                .buttonStyle(.window(.quiet))
                .disabled(connectionsOperation.isMutating || isBusy)
                .padding(.leading, 2)
                .accessibilityLabel(L10n.format("Disconnect %@", language: language, descriptor.displayName))
                .accessibilityIdentifier("settings-agent-\(descriptor.source)-disconnect")
            }
        }
    }

    private func hermesStorageDetails(_ status: HermesPluginStorageMigration.Status) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("Plugin file location", language: language))
                .font(Typo.bodyStrong)
                .foregroundStyle(Palette.Window.ink)
            Text(L10n.string(status == .local && displayedInstallationState == .absent
                ? "No managed plugin files were found here. To recover an unfinished file operation, select its original destination."
                : HermesPluginStoragePresentation.messageKey(status), language: language))
                .font(Typo.callout)
                .foregroundStyle(Palette.Window.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if feedback.hermesStorageResult == .recovered {
                Text(L10n.string("Original plugin files recovered. Quit and reopen Hermes before using this connection.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if feedback.hermesStorageResult == .removed {
                Text(L10n.string("Interrupted plugin removal finished. Your Hermes configuration stays as it was after disconnecting.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if status == .local, displayedInstallationState != .absent {
                Button(L10n.string("Move plugin files…", language: language)) { chooseHermesStorage(recovering: false) }
                    .buttonStyle(.window(.secondary))
                    .disabled(connectionsOperation.isMutating || isCheckingConfiguration || isBusy || pluginStoragePanel != nil)
                    .accessibilityLabel(L10n.string("Move Hermes plugin files to an external disk", language: language))
                    .accessibilityIdentifier("settings-hermes-storage-move")
            }
            if status != .external {
                Button(L10n.string("Recover file operation…", language: language)) { chooseHermesStorage(recovering: true) }
                    .buttonStyle(.window(.secondary))
                    .disabled(connectionsOperation.isMutating || isCheckingConfiguration || isBusy || pluginStoragePanel != nil)
                    .accessibilityLabel(L10n.string("Recover an unfinished Hermes plugin file operation", language: language))
                    .accessibilityIdentifier("settings-hermes-storage-recover")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .windowSurface(radius: Palette.Window.Radius.inset, tone: .inset)
    }

    private func chooseHermesStorage(recovering: Bool) {
        guard descriptor.source == "hermes", isVisible, pluginStoragePanel == nil,
              !connectionsOperation.isMutating, !isCheckingConfiguration, !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.string(recovering ? "Recover Hermes file operation" : "Move Hermes plugin files", language: language)
        panel.message = L10n.string(recovering
            ? "Choose the original destination. Recovery restores an interrupted move or finishes a removal already started. It does not enable Hermes."
            : "Choose an existing private folder on an external disk. The plugin’s enabled state stays unchanged. Reopen Hermes after the move.", language: language)
        panel.prompt = L10n.string(recovering ? "Recover" : "Move files", language: language)
        panel.directoryURL = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        pluginStoragePanel = panel
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard pluginStoragePanel === panel else { return }
            pluginStoragePanel = nil
            guard response == .OK, isVisible, let destination = panel.url else { return }
            performHermesStorage(destination: destination, recovering: recovering)
        }
        guard let window = pluginStorageAnchor.window, window.isVisible, window.attachedSheet == nil else {
            completion(.cancel)
            return
        }
        panel.beginSheetModal(for: window, completionHandler: completion)
    }

    private func performHermesStorage(destination: URL, recovering: Bool) {
        let operation: LocalAgentConfigurationOperation = recovering ? .recoverHermesPlugin : .moveHermesPlugin
        guard isVisible, !isCheckingConfiguration, !configurationState.isBusy,
              let surfaceID = connectionsOperation.beginAgentMutation(source: "hermes", operation: operation) else { return }
        guard let rowID = configurationState.beginMutation(operation) else {
            _ = connectionsOperation.cancel(surfaceID)
            return
        }
        feedback.error = nil
        let installer = installer
        Task { @MainActor in
            let outcome = await HermesPluginStorageTransaction.run(
                prepare: { HermesPluginStorageWorker.prepare(destination: destination, recovering: recovering) },
                isCurrent: { isVisible && connectionsOperation.activeOperationID == surfaceID
                    && configurationState.activeOperationID == rowID },
                begin: { await store.beginHermesPluginStorageMutation() },
                finish: { store.finishHermesPluginStorageMutation($0) },
                commit: { HermesPluginStorageWorker.commit($0) }
            )
            let (state, storage) = await LocalAgentConfigurationExecutor.run(priority: .utility) {
                (LocalAgentConfigurationWorker.inspect(installer: installer), HermesPluginStorageMigration.inspect())
            }
            // Both operation owners live above pane switching. An in-flight
            // transaction remains exclusive even after this row disappears.
            let accepted = connectionsOperation.completeAgentMutation(surfaceID)
            let rowAccepted = configurationState.accept(state, for: rowID)
            guard accepted, rowAccepted else { return }
            feedback.hermesStorageStatus = storage
            switch outcome {
            case .cancelled: break
            case let .failed(error):
                feedback.error = L10n.string(HermesPluginStoragePresentation.errorKey(error), language: language)
            case let .succeeded(result):
                feedback.hermesStorageResult = result
                feedback.hermesMayNeedRestart = false
            }
            onConnectionChanged()
        }
    }

    private func openClawStorageDetails(_ status: OpenClawPluginStorageMigration.Status) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("Plugin file location", language: language))
                .font(Typo.bodyStrong)
                .foregroundStyle(Palette.Window.ink)
            Text(L10n.string(status == .local && displayedInstallationState == .absent
                ? "No managed plugin files were found here. To recover an unfinished file operation, select its original destination."
                : OpenClawPluginStoragePresentation.messageKey(status,
                    restartPending: restartSession.hasPendingRequest,
                    hasCurrentScopedActivity: store.hasReceivedCurrentOpenClawPluginActivity), language: language))
                .font(Typo.callout)
                .foregroundStyle(Palette.Window.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if feedback.openClawStorageResult == .restoredLocal {
                Text(L10n.string("Unfinished staging removed. Original plugin files remain in the OpenClaw profile.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if feedback.openClawStorageResult == .removed {
                Text(L10n.string("Interrupted plugin removal finished. Your OpenClaw configuration stays as it was after disconnecting.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if status == .local, displayedInstallationState != .absent {
                Button(L10n.string("Move plugin files…", language: language)) { chooseOpenClawStorage(recovering: false) }
                    .buttonStyle(.window(.secondary))
                    .disabled(connectionsOperation.isMutating || isCheckingConfiguration || isBusy || pluginStoragePanel != nil)
                    .accessibilityLabel(L10n.string("Move OpenClaw plugin files to an external disk", language: language))
                    .accessibilityIdentifier("settings-openclaw-storage-move")
            }
            if status != .external {
                Button(L10n.string("Recover file operation…", language: language)) { chooseOpenClawStorage(recovering: true) }
                    .buttonStyle(.window(.secondary))
                    .disabled(connectionsOperation.isMutating || isCheckingConfiguration || isBusy || pluginStoragePanel != nil)
                    .accessibilityLabel(L10n.string("Recover an unfinished OpenClaw plugin file operation", language: language))
                    .accessibilityIdentifier("settings-openclaw-storage-recover")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .windowSurface(radius: Palette.Window.Radius.inset, tone: .inset)
    }

    private func chooseOpenClawStorage(recovering: Bool) {
        guard descriptor.source == "openclaw", isVisible, pluginStoragePanel == nil,
              !connectionsOperation.isMutating, !isCheckingConfiguration, !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.string(recovering ? "Recover OpenClaw file operation" : "Move OpenClaw plugin files", language: language)
        panel.message = L10n.string(recovering
            ? "Choose the original destination. Recovery finishes a move or removal already started. It preserves your OpenClaw permissions."
            : "Choose an existing private folder on an external disk. Your plugin permissions stay unchanged. Restart the Gateway after the move, when your work is finished.", language: language)
        panel.prompt = L10n.string(recovering ? "Recover" : "Move files", language: language)
        panel.directoryURL = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        pluginStoragePanel = panel
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard pluginStoragePanel === panel else { return }
            pluginStoragePanel = nil
            guard response == .OK, isVisible, let destination = panel.url else { return }
            performOpenClawStorage(destination: destination, recovering: recovering)
        }
        guard let window = pluginStorageAnchor.window, window.isVisible, window.attachedSheet == nil else {
            completion(.cancel)
            return
        }
        panel.beginSheetModal(for: window, completionHandler: completion)
    }

    private func performOpenClawStorage(destination: URL, recovering: Bool) {
        let operation: LocalAgentConfigurationOperation = recovering ? .recoverOpenClawPlugin : .moveOpenClawPlugin
        guard isVisible, !isCheckingConfiguration, !configurationState.isBusy,
              let surfaceID = connectionsOperation.beginAgentMutation(source: "openclaw", operation: operation) else { return }
        guard let rowID = configurationState.beginMutation(operation) else {
            _ = connectionsOperation.cancel(surfaceID)
            return
        }
        feedback.error = nil
        let installer = installer
        Task { @MainActor in
            let outcome = await OpenClawPluginStorageTransaction.run(
                prepare: { OpenClawPluginStorageWorker.prepare(destination: destination, recovering: recovering) },
                isCurrent: { isVisible && connectionsOperation.activeOperationID == surfaceID
                    && configurationState.activeOperationID == rowID },
                begin: { await store.beginOpenClawPluginStorageMutation() },
                finish: { store.finishOpenClawPluginStorageMutation($0) },
                commit: { OpenClawPluginStorageWorker.commit($0) }
            )
            let (state, storage) = await LocalAgentConfigurationExecutor.run(priority: .utility) {
                (LocalAgentConfigurationWorker.inspect(installer: installer), OpenClawPluginStorageMigration.inspect())
            }
            // Both operation owners live above pane switching. An in-flight
            // transaction remains exclusive even after this row disappears.
            let accepted = connectionsOperation.completeAgentMutation(surfaceID)
            let rowAccepted = configurationState.accept(state, for: rowID)
            guard accepted, rowAccepted else { return }
            feedback.openClawStorageStatus = storage
            switch outcome {
            case .cancelled: break
            case let .failed(error):
                feedback.error = L10n.string(OpenClawPluginStoragePresentation.errorKey(error), language: language)
            case let .succeeded(result):
                feedback.openClawStorageResult = result
                restartSession.configurationChanged()
                feedback.showsGatewayRestartReminder = result == .moved
            }
            onConnectionChanged()
        }
    }

    private func detailLine<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Typo.bodyStrong)
                    .foregroundStyle(Palette.Window.ink)
                Text(subtitle)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var approvalsSubtitle: String {
        if descriptor.source == "openclaw" {
            return L10n.string(OpenClawApprovalSettingsPresentation.messageKey(
                store.openClawApprovals.connectionState), language: language)
        }
        if descriptor.source == "hermes" {
            return L10n.string(HermesApprovalSettingsPresentation.messageKey(
                store.hermesApprovals.connectionState), language: language)
        }
        if descriptor.source == "codex" {
            guard connectionState == .connected else {
                return L10n.string("Approval access needs authorization", language: language)
            }
            return L10n.format(
                "Authorized · %lld commands",
                language: language,
                Int64(descriptor.hookEvents.count)
            )
        }
        let capabilities = descriptor.capabilities
        if capabilities.permissionRequests == .bidirectional
            || capabilities.questionRequests == .bidirectional
            || capabilities.planReviews == .bidirectional {
            if descriptor.releaseStage == .preview {
                return L10n.string("Preview · approval behavior awaits real CLI verification", language: language)
            }
            return L10n.string("Hooks installed · verify delivery with a real request", language: language)
        }
        if capabilities.permissionRequests == .observeOnly
            || capabilities.questionRequests == .observeOnly
            || capabilities.planReviews == .observeOnly {
            return L10n.string("Attention monitoring only · respond in the Agent", language: language)
        }
        return L10n.string("Task activity only · approvals stay in the Agent", language: language)
    }

    private var statusLine: String {
        if configurationState.awaitsConversationAccessApproval {
            return L10n.string("Waiting for access confirmation", language: language)
        }
        if let operation = configurationState.activeMutation {
            return L10n.string(operation.progressLocalizationKey, language: language)
        }
        if desktopQuestionsOnly {
            return L10n.string("Desktop questions are ready · approvals are optional", language: language)
        }
        if descriptor.source == "codex", connectionState == .connected,
           store.codexQuestions.desktopConnectionState == .connected,
           !store.localHookEventSources.contains("codex") {
            return L10n.string("Desktop questions are ready", language: language)
        }
        if descriptor.source == "codex", connectionState == .disconnected {
            return L10n.string("Desktop activity works independently. Connect for approvals.", language: language)
        }
        if connectionState == .configured, let result = openClawRestartResult,
           OpenClawRestartPresentation.waitsForActivity(result) {
            return L10n.string(OpenClawRestartPresentation.requestWasAccepted(result)
                               ? "Waiting for activity from the updated plugin" : "Result not yet confirmed", language: language)
        }
        return LocalAgentRowPresentation.statusLine(
            state: connectionState,
            descriptor: descriptor,
            language: language,
            hermesPluginEnabled: displayedInstallationState == .current,
            hasReceivedActivity: store.localHookEventSources.contains(descriptor.source),
            hasReceivedCurrentOpenClawPluginActivity: store.hasReceivedCurrentOpenClawPluginActivity
        )
    }

    private var desktopQuestionsOnly: Bool {
        descriptor.source == "codex" && store.codexQuestions.desktopConnectionState == .connected
            && connectionState != .connected && connectionState != .updateRequired
    }

    private func apply(_ operation: LocalAgentConfigurationOperation) {
        if descriptor.source == "openclaw", restartSession.isBusy { return }
        if operation == .restartOpenClaw, restartSession.hasPendingRequest { return }
        guard !isCheckingConfiguration, !configurationState.isBusy,
              let surfaceOperationID = connectionsOperation.beginAgentMutation(
                source: descriptor.source,
                operation: operation
              ) else {
            return
        }
        guard let operationID = configurationState.beginMutation(operation) else {
            connectionsOperation.cancel(surfaceOperationID)
            return
        }
        if descriptor.source == "hermes", operation == .disable {
            store.setHermesNativeApprovalsEnabled(false)
        }
        if descriptor.source == "openclaw", operation == .disable {
            store.setOpenClawNativeApprovalsEnabled(false)
        }
        feedback = LocalAgentConnectionFeedback()
        if descriptor.source == "hermes" || descriptor.source == "openclaw" {
            // The official enable command may deliver its first callback before
            // returning. Clear old receipts before dispatch, preserving new ones.
            store.resetLocalHookActivationEvidence(for: descriptor.source)
        }
        if operation == .restartOpenClaw,
           !restartSession.begin(id: operationID,
                hasCurrentPluginActivityAfterReset: store.hasReceivedCurrentOpenClawPluginActivity) {
            _ = configurationState.accept(configurationState.installationState, for: operationID)
            _ = connectionsOperation.cancel(surfaceOperationID)
            return
        }
        perform(
            operation,
            operationID: operationID,
            surfaceOperationID: surfaceOperationID
        )
    }

    private struct PendingOpenClawAccessApproval {
        let operation: LocalAgentConfigurationOperation
        let operationID: UUID
        let surfaceOperationID: UUID
        let installationState: LocalAgentInstallationState
    }

    private func perform(
        _ operation: LocalAgentConfigurationOperation,
        operationID: UUID,
        surfaceOperationID: UUID,
        allowOpenClawConversationAccess: Bool = false
    ) {
        let installer = installer

        Task { @MainActor in
            let outcome = await LocalAgentConfigurationExecutor.run(
                priority: .userInitiated
            ) {
                LocalAgentConfigurationWorker.perform(
                    operation,
                    installer: installer,
                    allowOpenClawConversationAccess: allowOpenClawConversationAccess
                )
            }
            // The request outlives this row/window. Record it before accepting
            // view-local bindings, which may have disappeared during the CLI call.
            if descriptor.source == "openclaw" {
                if let result = outcome.openClawRestartResult {
                    restartSession.finish(id: operationID, result: result,
                        hasCurrentPluginActivityAfterReset: store.hasReceivedCurrentOpenClawPluginActivity)
                } else if outcome.succeeded || outcome.configurationWriteFailed {
                    store.resetLocalHookActivationEvidence(for: "openclaw")
                    restartSession.configurationChanged()
                }
            }
            if outcome.needsAccessApproval,
               descriptor.source == "openclaw",
               !allowOpenClawConversationAccess,
               connectionsOperation.activeOperationID == surfaceOperationID,
               configurationState.requestConversationAccessApproval(for: operationID) {
                guard isVisible else {
                    // No files changed before this grant. A collapsed or
                    // departed row must not hold an invisible permission review.
                    _ = configurationState.accept(outcome.installationState, for: operationID)
                    _ = connectionsOperation.cancel(surfaceOperationID)
                    return
                }
                pendingOpenClawAccessApproval = PendingOpenClawAccessApproval(
                    operation: operation,
                    operationID: operationID,
                    surfaceOperationID: surfaceOperationID,
                    installationState: outcome.installationState
                )
                showsOpenClawAccessApproval = true
                return
            }
            let surfaceAccepted = connectionsOperation.completeAgentMutation(
                surfaceOperationID
            )
            let rowAccepted = configurationState.accept(
                outcome.installationState,
                for: operationID
            )
            if surfaceAccepted, descriptor.source == "hermes", outcome.configurationWriteFailed {
                // Failed file transactions may already have revoked a loaded
                // observer, even if rollback restored identical config bytes.
                // This store invariant survives a row disappearing mid-operation.
                store.resetLocalHookActivationEvidence(for: descriptor.source)
            }
            guard surfaceAccepted, rowAccepted else { return }
            feedback.hermesMayNeedRestart = outcome.hermesMayNeedRestart
            if outcome.succeeded {
                if descriptor.source != "hermes", descriptor.source != "openclaw", operation != .restartOpenClaw {
                    store.resetLocalHookActivationEvidence(for: descriptor.source)
                }
                feedback.showsGatewayRestartReminder = descriptor.source == "openclaw" && operation == .disable
            }

            if isVisible, outcome.succeeded, operation != .disable,
               descriptor.source == "hermes" || descriptor.source == "openclaw", !isExpanded {
                onToggleExpanded()
            }

            if isVisible, outcome.needsCodexAuthorization {
                // Continue the connection flow with the actual command review.
                // The sheet still requires the user's own authorization.
                onAuthorize()
            }

            feedback.error = outcome.succeeded || outcome.openClawRestartResult != nil
                ? nil
                : L10n.string(
                    outcome.hermesActivationFailed
                        ? "Hermes activation did not finish. Check that Hermes is installed and available, then reopen these settings. If the plugin is enabled, start a new Hermes session to verify activity."
                        : descriptor.source == "hermes"
                        ? "Could not update the Hermes connection. Reopen these settings to check its state. If files were restored, quit and reopen Hermes Desktop before verifying activity."
                        : outcome.nativePluginPolicyBlocked
                        ? "OpenClaw’s plugin policy blocks this connection. Review its plugin settings before trying again."
                        : outcome.openClawRuntimeUpdateRequired
                        ? "This connection requires OpenClaw 2026.9.8. Your existing connection has been kept."
                        : "Could not update this agent’s configuration.",
                    language: language
                )
        }
    }

    private func approveOpenClawAccess() {
        guard let pending = pendingOpenClawAccessApproval,
              connectionsOperation.activeOperationID == pending.surfaceOperationID,
              configurationState.approveConversationAccess(for: pending.operationID) else {
            cancelOpenClawAccessApproval()
            return
        }
        pendingOpenClawAccessApproval = nil
        showsOpenClawAccessApproval = false
        // A current-build event could arrive while the access sheet was open.
        // Revoke that scope immediately before the authorized write begins.
        store.resetLocalHookActivationEvidence(for: "openclaw")
        perform(
            pending.operation,
            operationID: pending.operationID,
            surfaceOperationID: pending.surfaceOperationID,
            allowOpenClawConversationAccess: true
        )
    }

    private func cancelOpenClawAccessApproval() {
        guard let pending = pendingOpenClawAccessApproval else { return }
        pendingOpenClawAccessApproval = nil
        showsOpenClawAccessApproval = false
        _ = configurationState.accept(pending.installationState, for: pending.operationID)
        _ = connectionsOperation.cancel(pending.surfaceOperationID)
    }

    private func checkConnection() {
        guard !connectionsOperation.isMutating, !configurationState.isBusy, !isBusy else { return }
        refreshInstallationState()
        onConnectionChanged()
        if descriptor.source == "hermes" { store.refreshHermesNativeApprovals() }
        if descriptor.source == "openclaw" { store.refreshOpenClawNativeApprovals() }
        guard descriptor.source == "openclaw", inspectsConfiguration else { return }
        let id = UUID()
        guard restartSession.beginConnectionCheck(id: id) else { return }
        Task { @MainActor in
            let result = await LocalAgentConfigurationExecutor.run(priority: .userInitiated) {
                OpenClawGatewayRestart.checkDefaultProfile()
            }
            restartSession.finishConnectionCheck(id: id, result: result)
        }
    }

    private func refreshInstallationState() {
        guard inspectsConfiguration else { return }
        guard let refreshID = configurationState.beginRefresh() else { return }
        let installer = installer
        let isOpenClaw = descriptor.source == "openclaw"
        let isHermes = descriptor.source == "hermes"
        let pluginActivityRevision = store.openClawPluginActivityRevision
        let receiptRefreshID = isOpenClaw ? restartSession.beginReceiptRefresh() : nil

        Task { @MainActor in
            if isOpenClaw { await store.revalidateOpenClawPluginActivity() }
            let (state, receipt, storage, openClawStorage) = await LocalAgentConfigurationExecutor.run(
                priority: .utility
            ) {
                let state = LocalAgentConfigurationWorker.inspect(installer: installer)
                let receipt = isOpenClaw ? OpenClawRestartReceipts.restoreDefaultProfile() : nil
                let storage = isHermes ? HermesPluginStorageMigration.inspect() : nil
                let openClawStorage = isOpenClaw ? OpenClawPluginStorageMigration.inspect() : nil
                return (state, receipt, storage, openClawStorage)
            }
            guard configurationState.activeOperationID == refreshID else { return }
            if isOpenClaw {
                guard pluginActivityRevision == store.openClawPluginActivityRevision else {
                    refreshInstallationState()
                    return
                }
                if state != .current {
                    // Compare and revoke under the authority's lock: a newer
                    // serve cannot be revoked between a comparison and reset.
                    guard store.invalidateOpenClawPluginActivity(ifRevision: pluginActivityRevision) else {
                        refreshInstallationState()
                        return
                    }
                }
            }
            guard configurationState.accept(state, for: refreshID) else { return }
            if isHermes { feedback.hermesStorageStatus = storage }
            if isOpenClaw {
                feedback.openClawStorageStatus = openClawStorage
                if state != .current { restartSession.connectionSetupUnavailable() }
                if let receiptRefreshID {
                    restartSession.restoreReceipt(receipt, for: receiptRefreshID,
                        hasCurrentPluginActivity: store.hasReceivedCurrentOpenClawPluginActivity)
                }
            }
        }
    }
}

// MARK: - General section (Launch at Login)

private struct GatewayRestartReminder: View {
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.string("Restart the OpenClaw Gateway to unload its previously loaded Dev Island connection.", language: language))
                .font(Typo.callout)
                .foregroundStyle(Palette.Window.textSecondary)
            if let command = LocalAgentRegistry.descriptor(for: "openclaw")?.hookActivationRequirement.reviewCommand {
                Text(command)
                    .font(Typo.mono)
                    .foregroundStyle(Palette.Window.ink)
                    .textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSection: View {
    var showsTitle = true
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var lastError: String?
    @State private var canObserveGlobalKeys = InputPermissions.canObserveGlobalKeys
    @AppStorage(DevIslandLanguage.preferenceKey)
    private var storedLanguage = DevIslandLanguage.system.rawValue
    @AppStorage(GlobalDecisionShortcutPreferences.enabledKey)
    private var globalDecisionShortcutsEnabled = true
    @AppStorage(IslandExpandedTextSize.preferenceKey)
    private var expandedTextSize = IslandExpandedTextSize.standard.rawValue
    @Environment(\.devIslandLanguage) private var language

    private var selectedLanguage: DevIslandLanguage {
        DevIslandLanguage(rawValue: storedLanguage) ?? .system
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsTitle { sectionTitle("General") }

            VStack(alignment: .leading, spacing: 0) {
                SettingsToggleRow(
                    title: "Launch at Login",
                    subtitle: "Open Island automatically when you log in.",
                    isOn: $launchAtLogin
                )
                .onChange(of: launchAtLogin) { _, new in
                    apply(launchAtLogin: new)
                }

                settingsDivider.padding(.leading, 16)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.string("Language", language: language))
                            .font(Typo.bodyStrong)
                        Text(L10n.string(
                            "Change Dev Island without changing your Mac language.",
                            language: language
                        ))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                    }

                    Spacer(minLength: 12)

                    Menu {
                        ForEach(DevIslandLanguage.allCases) { option in
                            Button {
                                storedLanguage = option.rawValue
                            } label: {
                                if option == selectedLanguage {
                                    Label(
                                        L10n.string(option.displayKey, language: language),
                                        systemImage: "checkmark"
                                    )
                                } else {
                                    Text(L10n.string(
                                        option.displayKey,
                                        language: language
                                    ))
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(L10n.string(
                                selectedLanguage.displayKey,
                                language: language
                            ))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Palette.Window.textTertiary)
                        }
                        .font(Typo.caption.weight(.medium))
                        .foregroundStyle(Palette.Window.ink.opacity(0.82))
                        .padding(.horizontal, 10)
                        .frame(width: 150, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Palette.Window.ink.opacity(0.025))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(Palette.Window.hairline, lineWidth: 0.75)
                                }
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(L10n.string(
                        "Interface Language",
                        language: language
                    ))
                    .accessibilityValue(L10n.string(
                        selectedLanguage.displayKey,
                        language: language
                    ))
                }
                .padding(16)

                settingsDivider.padding(.leading, 16)

                SettingsToggleRow(
                    title: "Decide from Anywhere",
                    subtitle: "Press ⌃⌥⌘Y to allow or ⌃⌥⌘N to deny the request at the front of the island while any app is active. Questions and plan reviews open the island instead.",
                    isOn: $globalDecisionShortcutsEnabled
                )

                settingsDivider.padding(.leading, 16)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.string("Expanded text size", language: language))
                            .font(Typo.bodyStrong)
                        Text(L10n.string("Make questions and commands easier to read on the island.", language: language))
                            .font(Typo.caption)
                            .foregroundStyle(Palette.Window.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Picker(L10n.string("Expanded text size", language: language), selection: $expandedTextSize) {
                        Text(L10n.string("Standard", language: language)).tag("standard")
                        Text(L10n.string("Larger", language: language)).tag("larger")
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                .padding(16)

                if let lastError {
                    Text(lastError)
                        .font(Typo.caption)
                        .foregroundStyle(Palette.Window.stateFailed)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }

                if !canObserveGlobalKeys {
                    settingsDivider.padding(.leading, 16)
                    escShortcutRow
                }
            }
            .windowSurface(radius: Palette.Window.Radius.group, tone: .raised)
        }
        // The user grants the permission in System Settings, so re-read it
        // whenever they come back to us rather than caching it for the
        // lifetime of the window.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            canObserveGlobalKeys = InputPermissions.canObserveGlobalKeys
        }
    }

    private var escShortcutRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard")
                .foregroundStyle(Palette.Window.textTertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("Close the Panel with Esc", language: language))
                    .font(Typo.bodyStrong)
                Text(L10n.string(
                    "Needs Accessibility access — Esc is pressed while your editor still has focus. Clicking away always closes the panel.",
                    language: language
                ))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                InputPermissions.openAccessibilitySettings()
            } label: {
                Text(L10n.string("Open System Settings", language: language))
            }
            .buttonStyle(.window(.secondary))
        }
        .padding(16)
    }

    private func apply(launchAtLogin: Bool) {
        let service = SMAppService.mainApp
        do {
            if launchAtLogin {
                try service.register()
            } else {
                try service.unregister()
            }
            lastError = nil
        } catch {
            // SMAppService.register() can throw `notAuthorized` if the
            // user disabled the helper in System Settings. Surface the
            // message and revert the toggle to actual state.
            lastError = L10n.string(
                "Couldn't update Login Items. Review Login Items in System Settings.",
                language: language
            )
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }
}

// MARK: - Helpers

@ViewBuilder
private func sectionTitle(_ text: LocalizedStringKey) -> some View {
    Text(text)
        .font(Typo.calloutStrong)
        .foregroundStyle(Palette.Window.ink.opacity(0.72))
}

private var settingsDivider: some View {
    WindowDivider()
}

#if PREVIEWS && DEBUG
#Preview("Settings — not configured") {
    SettingsView(previewStore: .presentationFixture())
        .frame(width: 720, height: 520)
}
#endif
