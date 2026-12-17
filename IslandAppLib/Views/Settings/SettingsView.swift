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
        NavigationSplitView {
            // Settings panes are the window's only navigation; a collapsed
            // sidebar would strand the user on one pane.
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 214, max: 260)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollViewReader { proxy in
                paneContent
                    .formStyle(.grouped)
                    .onChange(of: diagnosticsRevealID) { _, _ in
                        withAnimation(reduceMotion ? nil : Motion.contentReveal) {
                            proxy.scrollTo(SettingsPane.topAnchorID, anchor: .top)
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
            // A pane owns its native scroll position.
            .id(selectedPane)
            .navigationTitle(selectedPane.title(language: language))
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 560, idealHeight: 600)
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

    private var sidebarSelection: Binding<SettingsPane?> {
        Binding(
            get: { selectedPane },
            set: { pane in
                guard let pane, pane != selectedPane else { return }
                agentRoute.cancel()
                selectedPane = pane
            }
        )
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            ForEach(SettingsPane.allCases) { pane in
                Label(pane.title(language: language), systemImage: pane.symbolName)
                    .tag(pane)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            SettingsSidebarBrand()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            sidebarFooter
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                presentation.showsHistory = true
            } label: {
                Label(L10n.string("Session History", language: language), systemImage: "clock.arrow.circlepath")
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])

            Button {
                NotificationCenter.default.post(
                    name: .islandOpenOnboardingRequested,
                    object: nil
                )
            } label: {
                Label(L10n.string("Welcome Tour", language: language), systemImage: "sparkles")
            }

            // Quitting preserves settings and history, so it is a neutral
            // application command rather than a destructive red action.
            Button {
                NSApp.terminate(nil)
            } label: {
                Label(L10n.string("Quit Dev Island", language: language), systemImage: "power")
            }
            .keyboardShortcut("q", modifiers: [.command])
        }
        .buttonStyle(SettingsSidebarFooterButtonStyle())
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var paneContent: some View {
        switch selectedPane {
        case .agents:
            ConnectedServicesSection(
                store: store,
                initialLiveReadinessSnapshot: initialLiveReadinessSnapshot,
                presentationSnapshot: $agentPresentation,
                connectionsOperation: $localAgentConnectionsOperation,
                agentRoute: $agentRoute,
                onRevealDiagnostics: { diagnosticsRevealID = UUID() }
            )
        case .general:
            GeneralSection()
        case .notifications:
            NotificationsSection()
        case .display:
            DisplaySection()
        case .usage:
            UsageInsightsSection()
        case .updates:
            UpdatesSection(previewAppVersion: previewAppVersion)
        case .support:
            SupportSection(store: store)
        }
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case agents
    case general
    case notifications
    case display
    case usage
    case updates
    case support

    /// The pane introduction's scroll identity.
    static let topAnchorID = "settings-pane-top"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .agents:        return "cpu"
        case .general:       return "gearshape"
        case .notifications: return "bell"
        case .display:       return "rectangle.topthird.inset.filled"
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
        case .display:       return L10n.string("Display", language: language)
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
        case .display:
            return L10n.string(
                "How the island looks. The preview shows it as it is now.",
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

/// The app's own icon and name above the panes. The icon is the shipped
/// artwork, never redrawn.
private struct SettingsSidebarBrand: View {
    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)

            Text(verbatim: "Dev Island")
                .font(.headline)
                .foregroundStyle(.primary)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Commands below the panes: they open something or quit, so they read as
/// quiet sidebar commands, not as selectable panes.
private struct SettingsSidebarFooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SettingsSidebarFooterButtonBody(configuration: configuration)
    }
}

private struct SettingsSidebarFooterButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(.callout)
            .foregroundStyle(isHovering ? .primary : .secondary)
            .labelStyle(SettingsSidebarFooterLabelStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed ? Palette.Window.pressed : (isHovering ? Palette.Window.hover : .clear))
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

private struct SettingsSidebarFooterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon
                .frame(width: 16)
                .imageScale(.small)
            configuration.title
        }
    }
}

/// A switch with its explanation, laid out by the grouped form.
private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(L10n.string(title, language: language))
            Text(L10n.string(subtitle, language: language))
        }
        .toggleStyle(.switch)
    }
}

/// Which sound a cue plays: its own, or one of the sounds that come with
/// macOS. Choosing one plays it.
private struct CueSoundPicker: View {
    let cue: IslandCue
    let title: String
    @AppStorage private var stored: String
    @Environment(\.devIslandLanguage) private var language

    init(cue: IslandCue, title: String) {
        self.cue = cue
        self.title = title
        _stored = AppStorage(wrappedValue: "", cue.soundKey)
    }

    var body: some View {
        Picker(selection: Binding(
            get: { CueSound(storedValue: stored) },
            set: { choice in
                stored = choice.storedValue
                TaskCuePlayer.shared.play(cue, volume: TaskCuePreferences.volume(), sound: choice)
            }
        )) {
            Text(verbatim: "Dev Island").tag(CueSound.builtIn)
            Divider()
            ForEach(CueSound.systemNames, id: \.self) { name in
                Text(verbatim: name).tag(CueSound.system(name))
            }
        } label: {
            Text(L10n.format("Sound for “%@”", language: language, L10n.string(title, language: language)))
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// The header of a pane's first group: one line on what the pane is for.
/// The window's title already names the pane.
private struct SettingsPaneIntro: View {
    let pane: SettingsPane
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        Text(pane.detail(language: language))
            .font(.body)
            .foregroundStyle(.secondary)
            .textCase(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 6)
            .id(SettingsPane.topAnchorID)
    }
}

/// A notice that leads a pane: a tinted symbol, what happened, what to do.
private struct SettingsNotice<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 20)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            actions
        }
        .accessibilityElement(children: .contain)
    }
}

extension SettingsNotice where Actions == EmptyView {
    init(symbol: String, tint: Color, title: String, detail: String) {
        self.init(symbol: symbol, tint: tint, title: title, detail: detail) { EmptyView() }
    }
}

/// Title and explanation for a row whose control is not a switch.
private struct SettingsRowLabel: View {
    let title: String
    var subtitle: String?
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.string(title, language: language))
            if let subtitle {
                Text(L10n.string(subtitle, language: language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Which windows an alert covers: one box for the 5-hour window and one for
/// windows of 7 days and longer, as Vibe Island's Usage settings have it.
private struct UsageAlertWindowsRow: View {
    @Binding var short: Bool
    @Binding var long: Bool
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        LabeledContent {
            HStack(spacing: 14) {
                Toggle(L10n.string("5 hours", language: language), isOn: $short)
                Toggle(L10n.string("7 days or longer", language: language), isOn: $long)
            }
            .toggleStyle(.checkbox)
        } label: {
            SettingsRowLabel(title: "Windows")
        }
    }
}

// MARK: - Usage insights

/// Usage & Limits › "Provider Shown First" (contract v7.2.115): automatic,
/// or one of the providers whose usage is on. A stored choice whose
/// provider is off reads as automatic and is left as it is stored.
struct UsagePreferredProviderRow: View {
    /// The providers whose usage is on, in the order the strip lists them.
    let sources: [String]
    @AppStorage(UsagePreferredProvider.preferenceKey)
    private var storedRaw = UsagePreferredProvider.defaultValue.rawValue
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        Picker(selection: Binding(
            get: { UsagePreferredProvider.stored(storedRaw).effective(among: sources) },
            set: { storedRaw = $0.rawValue }
        )) {
            ForEach(UsagePreferredProvider.choices(among: sources), id: \.self) { choice in
                Text(choice.providerName ?? L10n.string("Automatic", language: language)).tag(choice)
            }
        } label: {
            SettingsRowLabel(
                title: "Provider Shown First",
                subtitle: "Stands first in the island's usage strip and is the one the collapsed island shows. Automatic keeps the usual order and follows the session the island is showing."
            )
        }
        .pickerStyle(.menu)
    }
}

private struct UsageInsightsSection: View {
    @AppStorage(UsagePreferences.localInsightsEnabledKey)
    private var isEnabled = false
    @AppStorage(UsagePreferences.alertsEnabledKey)
    private var alertsEnabled = false
    @AppStorage(UsagePreferences.alertThresholdKey)
    private var alertThreshold = UsagePreferences.defaultThreshold
    @AppStorage(UsagePreferences.alertShortWindowsKey)
    private var alertShortWindows = true
    @AppStorage(UsagePreferences.alertLongWindowsKey)
    private var alertLongWindows = true
    @AppStorage(UsagePreferences.resetAlertsEnabledKey)
    private var resetAlertsEnabled = true
    @AppStorage(UsagePreferences.resetAlertShortWindowsKey)
    private var resetAlertShortWindows = true
    @AppStorage(UsagePreferences.resetAlertLongWindowsKey)
    private var resetAlertLongWindows = true
    @AppStorage(UsageValueMode.preferenceKey)
    private var valueModeRaw = UsageValueMode.defaultValue.rawValue

    @State private var usage = AgentUsageController.shared
    @State private var claude = ClaudeUsageController.shared
    @State private var antigravity = StatusLineUsageController.antigravity
    @State private var notificationTest = TaskNotifier.shared.usageNotificationTest
    @State private var requestingTestPermission = false
    @State private var authorizationIssue: String?
    @Environment(\.devIslandLanguage) private var language

    private var anyUsageEnabled: Bool { isEnabled || claude.isEnabled || antigravity.isEnabled }
    private var valueMode: UsageValueMode { UsageValueMode.stored(valueModeRaw) }
    /// The providers whose usage is on, in the order the strip lists them.
    private var enabledUsageSources: [String] {
        UsagePreferredProvider.sources(codex: isEnabled, claudeCode: claude.isEnabled,
                                       antigravity: antigravity.isEnabled)
    }

    private var showsAuthorizationIssue: Bool {
        anyUsageEnabled && alertsEnabled && authorizationIssue != nil
    }

    var body: some View {
        Form {
            if showsAuthorizationIssue, let authorizationIssue {
                Section {
                    SettingsNotice(
                        symbol: "bell.slash",
                        tint: Palette.Window.attentionText,
                        title: L10n.string(authorizationIssue, language: language),
                        detail: L10n.string("Usage stays visible in the island. System alerts and sounds need macOS notification permission.", language: language)
                    ) {
                        Button(L10n.string("Open System Settings", language: language)) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                } header: {
                    SettingsPaneIntro(pane: .usage)
                }
            }

            Section {
                SettingsToggleRow(
                    title: "Local Usage Insights",
                    subtitle: "Read provider-authored rate-limit events from recent Codex activity. Off by default and never uploaded.",
                    isOn: $isEnabled
                )
                if isEnabled {
                    usageContent
                }
            } header: {
                if !showsAuthorizationIssue { SettingsPaneIntro(pane: .usage) }
            }

            Section {
                SettingsToggleRow(
                    title: "Claude Code Usage",
                    subtitle: "Makes Dev Island Claude Code's status line command, the one place Claude Code reports its 5-hour and weekly limits. A status line you already have keeps running. Off by default and never uploaded.",
                    isOn: Binding(get: { claude.isEnabled }, set: { claude.setEnabled($0) })
                )
                claudeConnectionRow
                if claude.isEnabled {
                    claudeContent
                }
            }

            Section {
                SettingsToggleRow(
                    title: "Antigravity Usage",
                    subtitle: "Makes Dev Island the status line command of the Antigravity CLI (agy), the one place Antigravity hands over its 5-hour and weekly limits. A status line you already have keeps running. Only sessions in a terminal report; the desktop app does not. Off by default and never uploaded.",
                    isOn: Binding(get: { antigravity.isEnabled }, set: { antigravity.setEnabled($0) })
                )
                statusLineConnectionRow(antigravity, tool: .antigravity)
                if antigravity.isEnabled {
                    antigravityContent
                }
            }

            if anyUsageEnabled {
                // Used or left: the two modes Vibe Island's changelog
                // names for its own menu here (contract v7.2.112).
                Section {
                    Picker(selection: Binding(
                        get: { valueMode },
                        set: { valueModeRaw = $0.rawValue }
                    )) {
                        Text(L10n.string("Used", language: language)).tag(UsageValueMode.used)
                        Text(L10n.string("Left", language: language)).tag(UsageValueMode.remaining)
                    } label: {
                        SettingsRowLabel(
                            title: "Show Percent As",
                            subtitle: "On the island, in the menu bar and here. Alerts and the red warning still follow how much is used."
                        )
                    }
                    .pickerStyle(.menu)
                    // Which provider leads (contract v7.2.115). Nothing to
                    // choose between until two providers are on.
                    if enabledUsageSources.count > 1 {
                        UsagePreferredProviderRow(sources: enabledUsageSources)
                    }
                }

                Section {
                    SettingsToggleRow(
                        title: "Usage Alerts",
                        subtitle: "Notify about new threshold, exhausted-limit and usage-window changes after enabling. Old snapshots never trigger alerts, and alerts that come while you're away wait until you're back.",
                        isOn: $alertsEnabled
                    )
                    if alertsEnabled {
                        Picker(selection: Binding(
                            get: { UsagePreferences.normalizedThreshold(alertThreshold) },
                            set: { alertThreshold = $0 }
                        )) {
                            ForEach(UsagePreferences.allowedThresholds, id: \.self) { threshold in
                                Text(L10n.format("%lld%% used", language: language, Int64(threshold)))
                                    .tag(threshold)
                            }
                        } label: {
                            SettingsRowLabel(
                                title: "Alert threshold",
                                subtitle: "Codex usage updates with Codex task monitoring; use Refresh when monitoring is off. Claude Code and Antigravity usage update with each response. Sounds follow your notification preferences."
                            )
                        }
                        .pickerStyle(.menu)
                        // The two rows Vibe Island has under its threshold:
                        // a used-up window is always announced, and the
                        // threshold alert can be kept to some windows.
                        LabeledContent {
                            Text(L10n.string("Always notifies", language: language))
                                .foregroundStyle(.secondary)
                        } label: {
                            SettingsRowLabel(title: "Limit reached")
                        }
                        UsageAlertWindowsRow(short: $alertShortWindows, long: $alertLongWindows)
                    }
                    notificationTestControls
                }
                if alertsEnabled {
                    Section {
                        SettingsToggleRow(
                            title: "New Window Alerts",
                            subtitle: "Tell you when a window that had reached the alert threshold starts over.",
                            isOn: $resetAlertsEnabled
                        )
                        if resetAlertsEnabled {
                            UsageAlertWindowsRow(short: $resetAlertShortWindows, long: $resetAlertLongWindows)
                        }
                    }
                }
            }
        }
        .onAppear {
            if isEnabled { usage.refresh() }
            claude.refreshConnection(forgettingFailure: true)
            antigravity.refreshConnection(forgettingFailure: true)
            authorizationIssue = TaskNotifier.shared.authorizationIssue
            TaskNotifier.shared.refreshAuthorizationState()
        }
        .onChange(of: isEnabled) { _, enabled in
            if enabled { usage.refresh() }
        }
        .onChange(of: alertsEnabled) { _, enabled in
            if enabled, anyUsageEnabled { TaskNotifier.shared.refreshAuthorizationIfNeeded() }
        }
        // A tool's settings can change while Settings is in the
        // background; what is shown is what the file says now.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            claude.refreshConnection()
            antigravity.refreshConnection()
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
                .buttonStyle(.bordered)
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
                    .buttonStyle(.bordered)
                    .disabled(notificationTest.isInFlight || requestingTestPermission)
                } else if notificationTest.state == .needsSettings {
                    Button(L10n.string("Open System Settings", language: language)) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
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
        providerSnapshot(snapshot, name: "Codex", at: usage.referenceDate) {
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
                .buttonStyle(.bordered)
            }
        }
    }

    /// One provider's windows. Freshness and locality are stated once, in
    /// the footer.
    private func providerSnapshot<Trailing: View>(
        _ snapshot: AgentUsageSnapshot,
        name: String,
        at referenceDate: Date,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(name)
                    .font(Typo.bodyStrong)
                Spacer()
                trailing()
            }

            ForEach(snapshot.windows) { window in
                usageWindow(window, in: snapshot, at: referenceDate)
            }

            Text(snapshotFooter(snapshot, at: referenceDate))
                .font(Typo.caption)
                .foregroundStyle(Palette.Window.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Says what Claude Code's settings hold whenever that differs from, or
    /// explains, the switch above.
    private var claudeConnectionRow: some View {
        statusLineConnectionRow(claude, tool: .claudeCode)
    }

    @ViewBuilder
    private func statusLineConnectionRow(_ controller: StatusLineUsageController,
                                         tool: StatusLineCommandInstaller.Tool) -> some View {
        if let connection = StatusLineUsagePresentation.connection(
            tool: tool, isEnabled: controller.isEnabled, state: controller.connection,
            editFailed: controller.editFailed
        ) {
            HStack(spacing: 12) {
                Text(L10n.string(connection.message, language: language))
                    .font(Typo.caption)
                    .foregroundStyle(connection.needsAttention
                        ? Palette.Window.attentionText : Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let action = connection.action {
                    Button(L10n.string(StatusLineUsagePresentation.actionTitle(action), language: language)) {
                        switch action {
                        case .reconnect: controller.reconnect()
                        case .remove: controller.removeLeftover()
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private var antigravityContent: some View {
        if let snapshot = antigravity.snapshot {
            providerSnapshot(snapshot, name: "Antigravity", at: antigravity.referenceDate) { EmptyView() }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string(
                    StatusLineUsagePresentation.emptyTitle(tool: .antigravity, state: antigravity.connection),
                    language: language))
                    .font(Typo.bodyStrong)
                Text(L10n.string(StatusLineUsagePresentation.emptyDetail(tool: .antigravity), language: language))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var claudeContent: some View {
        if let snapshot = claude.snapshot {
            providerSnapshot(snapshot, name: "Claude Code", at: claude.referenceDate) { EmptyView() }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string(ClaudeUsagePresentation.emptyTitle(state: claude.connection), language: language))
                    .font(Typo.bodyStrong)
                Text(L10n.string(ClaudeUsagePresentation.emptyDetail, language: language))
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func usageWindow(_ window: AgentUsageWindow, in snapshot: AgentUsageSnapshot,
                             at referenceDate: Date) -> some View {
        let reset = resetLabel(window.resetsAt, in: snapshot, at: referenceDate)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(windowLabel(window))
                    .font(Typo.caption.weight(.medium))
                Spacer()
                Text(UsageSnapshotPresentation.valueLabel(window.usedPercent, mode: valueMode, language: language))
                    .font(Typo.numeric)
                    .foregroundStyle(Palette.Window.ink.opacity(0.86))
            }

            // The bar is as full as the number beside it says.
            ProgressView(value: valueMode.fraction(used: window.usedPercent), total: 100)
                .progressViewStyle(.linear)
                .tint(usageTint(window, in: snapshot, at: referenceDate))

            Text(reset)
                .font(Typo.caption)
                .foregroundStyle(Palette.Window.textTertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            L10n.format(
                "%@, %@, %@",
                language: language,
                windowLabel(window),
                UsageSnapshotPresentation.valueLabel(window.usedPercent, mode: valueMode, language: language),
                reset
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
                .buttonStyle(.bordered)
        }
    }

    private func windowLabel(_ window: AgentUsageWindow) -> String {
        UsageSnapshotPresentation.windowLabel(window, language: language)
    }

    private func resetLabel(_ date: Date?, in snapshot: AgentUsageSnapshot, at referenceDate: Date) -> String {
        if snapshot.observedAt > referenceDate {
            return L10n.string("Snapshot time unavailable", language: language)
        }
        guard let date else {
            return L10n.string("Reset time not provided", language: language)
        }
        if date <= referenceDate {
            return L10n.string("Awaiting a fresh provider snapshot", language: language)
        }
        return L10n.format(
            "Resets %@",
            language: language,
            relativeDateLabel(date, relativeTo: referenceDate)
        )
    }

    private func snapshotFooter(_ snapshot: AgentUsageSnapshot, at referenceDate: Date) -> String {
        let age = relativeDateLabel(snapshot.observedAt, relativeTo: referenceDate)
        if snapshot.observedAt > referenceDate {
            return L10n.string("Snapshot time is ahead of this Mac. Values cannot be confirmed and will not trigger alerts.", language: language)
        }
        if snapshot.isStale(at: referenceDate) {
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

    private func relativeDateLabel(_ date: Date, relativeTo referenceDate: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(for: date, relativeTo: referenceDate)
    }

    private func usageTint(_ window: AgentUsageWindow, in snapshot: AgentUsageSnapshot,
                           at referenceDate: Date) -> Color {
        guard UsageSnapshotPresentation.freshness(snapshot, at: referenceDate) == .fresh,
              window.resetsAt.map({ $0 > referenceDate }) ?? true else {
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
    var previewAppVersion: String?
    @State private var updates = AppUpdateController.shared
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button(L10n.string("Check Now", language: language)) {
                        updates.checkForUpdates()
                    }
                    .disabled(!updates.canCheckForUpdates)
                    .accessibilityHint(
                        L10n.string(
                            "Checks the authenticated Dev Island update feed",
                            language: language
                        )
                    )
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Dev Island \(previewAppVersion ?? updates.currentVersion)")
                        Text(L10n.string(
                            "Updates are verified before extraction and installation.",
                            language: language
                        ))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsToggleRow(
                    title: "Check Automatically",
                    subtitle: updateStatusDescription,
                    isOn: Binding(
                        get: { updates.automaticallyChecksForUpdates },
                        set: { updates.setAutomaticallyChecksForUpdates($0) }
                    )
                )
                .disabled(!updates.canChangeAutomaticChecks)
            } header: {
                SettingsPaneIntro(pane: .updates)
            }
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
    @State private var diagnosticsOperation = SupportDiagnosticsOperationState()
    @State private var diagnosticsFeedback = SupportDiagnosticsFeedbackState()
    @State private var showHistory = false
    @State private var showClearHistoryConfirmation = false
    @State private var isClearingHistory = false
    @State private var historyMessage: String?
    @State private var selectedLegalDocument: LegalDocumentKind?
    @Environment(\.devIslandLanguage) private var language

    private var showsLaunchHealthNotice: Bool {
        LaunchHealthTracker.shared.previousLaunchState == .startupInterrupted
    }

    var body: some View {
        Form {
            if showsLaunchHealthNotice {
                Section {
                    LaunchHealthNotice(
                        consecutiveStartupInterruptions:
                            LaunchHealthTracker.shared.consecutiveStartupInterruptions
                    )
                } header: {
                    SettingsPaneIntro(pane: .support)
                }
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button(L10n.string("View History", language: language)) {
                            showHistory = true
                        }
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
                            .accessibilityHint(
                                L10n.string(
                                    "Asks before deleting persisted task and progress records",
                                    language: language
                                )
                            )
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.string("Stored Task History", language: language))
                        Text(historyMessage
                             ?? L10n.string(
                                "Remove persisted task and progress records from this Mac. Active sessions stay visible.",
                                language: language
                             ))
                            .font(.callout)
                            .foregroundStyle(historyMessage == nil ? .secondary : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                LabeledContent {
                    HStack(spacing: 8) {
                        Button {
                            copyDiagnostics()
                        } label: {
                            Text(L10n.string(
                                diagnosticsFeedback.copied ? "Copied" : "Copy",
                                language: language
                            ))
                        }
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
                        .disabled(diagnosticsOperation.isBusy)
                        .accessibilityHint(
                            L10n.string(
                                "Saves a privacy-safe diagnostic text file without uploading it",
                                language: language
                            )
                        )
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.string("Diagnostic Summary", language: language))
                        Text(diagnosticsFeedback.message
                             ?? L10n.string(
                                diagnosticsFeedback.copied
                                    ? "Copied — ready to paste into a support message."
                                    : "Aggregate app and session state only. No keys, prompts, paths, titles, URLs, or session IDs.",
                                language: language
                             ))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                if !showsLaunchHealthNotice { SettingsPaneIntro(pane: .support) }
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        ForEach(LegalDocumentKind.allCases) { kind in
                            Button(kind.buttonTitle(language: language)) {
                                selectedLegalDocument = kind
                            }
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
                } label: {
                    SettingsRowLabel(
                        title: "Legal Documents",
                        subtitle: "Offline review copies bundled with this build. No browser or network is required."
                    )
                }
            }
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
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.Window.stateWaiting)
                .frame(width: 20)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string(
                    "Previous launch did not reach ready state",
                    language: language
                ))
                    .font(.body.weight(.medium))
                Text(L10n.string(
                    "Dev Island ended before its brief startup health check completed. This can follow a quick Force Quit, restart, power loss, or a crash. No crash report was read or sent.",
                    language: language
                ))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if consecutiveStartupInterruptions >= 2 {
                    Text(L10n.string(
                        "This happened repeatedly. Keep this launch open briefly, then relaunch. If it repeats, copy the private diagnostic summary below.",
                        language: language
                    ))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Palette.Window.stateWaiting)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 8)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Notifications

private struct NotificationsSection: View {
    @AppStorage(TaskNotificationPreferences.attentionRequiredKey)
    private var attentionRequired = true

    @AppStorage(TaskNotificationPreferences.completionsKey)
    private var completions = false

    @AppStorage(TaskNotificationPreferences.autoExpandAttentionKey)
    private var autoExpandAttention = true
    @AppStorage(TaskNotificationPreferences.smartSuppressionKey)
    private var smartSuppression = true
    @AppStorage(IslandBriefReveal.completionKey)
    private var autoExpandCompletion = IslandBriefReveal.completionDefault
    @AppStorage(TaskNotificationPreferences.autoExpandQuestionsKey)
    private var autoExpandQuestions = true

    @AppStorage(TaskNotificationPreferences.signalSoundsKey)
    private var signalSounds = true
    @AppStorage(TaskCuePreferences.waitingKey)
    private var cueWaiting = true
    @AppStorage(TaskCuePreferences.failedKey)
    private var cueFailed = true
    @AppStorage(TaskCuePreferences.completedKey)
    private var cueCompleted = true
    @AppStorage(TaskCuePreferences.volumeKey)
    private var cueVolume = TaskCuePreferences.defaultVolume
    @AppStorage(TaskCuePreferences.quietWhenLockedKey)
    private var quietWhenLocked = false
    @AppStorage(TaskCuePreferences.hideFromScreenCaptureKey)
    private var hideFromScreenCapture = false

    /// One event's cue: hear it, and switch it on or off.
    private func cueRow(_ cue: IslandCue, title: String, isOn: Binding<Bool>) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                CueSoundPicker(cue: cue, title: title)
                Button(L10n.string("Preview", language: language)) {
                    TaskNotifier.shared.previewCue(cue)
                }
                Toggle(L10n.string(title, language: language), isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        } label: {
            Text(L10n.string(title, language: language))
        }
    }

    @AppStorage(IslandCue.sessionStart.enabledKey)
    private var cueSessionStart = true
    @AppStorage(QuietHours.enabledKey)
    private var quietHours = false
    @AppStorage(QuietHours.startKey)
    private var quietHoursStart = QuietHours.defaultStart
    @AppStorage(QuietHours.endKey)
    private var quietHoursEnd = QuietHours.defaultEnd

    /// A time of day as the minutes after midnight the preference stores.
    private func clockBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60,
                                      second: 0, of: Calendar.current.startOfDay(for: .now)) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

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
        Form {
            if showsAuthorizationIssue, let authorizationIssue {
                Section {
                    SettingsNotice(
                        symbol: "bell.slash",
                        tint: Palette.Window.attentionText,
                        title: L10n.string(authorizationIssue, language: language),
                        detail: L10n.string("Your notification preferences are saved. System banners and sounds need macOS permission; task activity remains visible in the island.", language: language)
                    ) {
                        Button(L10n.string("Open System Settings", language: language)) {
                            openNotificationSettings()
                        }
                    }
                } header: {
                    SettingsPaneIntro(pane: .notifications)
                }
            }

            Section {
                SettingsToggleRow(
                    title: "Attention Required",
                    subtitle: "Show a system notification when a task needs input or fails.",
                    isOn: $attentionRequired
                )
                SettingsToggleRow(
                    title: "Expand when input is needed",
                    subtitle: "Keep questions and approvals visible without switching apps.",
                    isOn: $autoExpandAttention
                )
                if autoExpandAttention {
                    SettingsToggleRow(
                        title: "Expand when a question is asked",
                        subtitle: "When this is off, a question or a session waiting for your reply does not open the island: it turns orange and waits there. Approvals still open it.",
                        isOn: $autoExpandQuestions
                    )
                }
                SettingsToggleRow(
                    title: "Expand when a task finishes",
                    subtitle: "Open the island on the finished session for a few seconds, then fold it again. When this is off, a finished task leaves its green dot and the island stays shut.",
                    isOn: $autoExpandCompletion
                )
                if autoExpandAttention || autoExpandCompletion {
                    SettingsToggleRow(
                        title: "Smart suppression",
                        subtitle: "Don't open the island while the session's own app is in front. The request still shows on the island; open the panel to answer it there. A request from the Codex app always opens it.",
                        isOn: $smartSuppression
                    )
                }
                SettingsToggleRow(
                    title: "Task Completed",
                    subtitle: "Optionally notify when a task finishes.",
                    isOn: $completions
                )
            } header: {
                if !showsAuthorizationIssue { SettingsPaneIntro(pane: .notifications) }
            }

            Section(L10n.string("Follow-up reminders", language: language)) {
                SettingsToggleRow(
                    title: "Remind once if still waiting",
                    subtitle: "Send one reminder while a request still needs your answer.",
                    isOn: $followUpReminders
                )
                if followUpReminders {
                    Picker(L10n.string("Remind after", language: language), selection: $followUpReminderMinutes) {
                        ForEach(PendingRequestReminderPolicy.allowedMinutes, id: \.self) { minutes in
                            Text(L10n.format("%lld min", language: language, Int64(minutes)))
                                .tag(minutes)
                        }
                    }
                }

                SettingsToggleRow(
                    title: "Unread Codex replies",
                    subtitle: "Remind once when a new completed reply remains unread in Codex. Requires task activity and a supported Codex Desktop.",
                    isOn: $codexCompletionReminders
                )
                if codexCompletionReminders {
                    Picker(selection: $codexCompletionReminderMinutes) {
                        ForEach(TaskNotificationPreferences.codexCompletionReminderAllowedMinutes, id: \.self) { minutes in
                            Text(L10n.format("%lld min", language: language, Int64(minutes)))
                                .tag(minutes)
                        }
                    } label: {
                        Text(L10n.string("Remind after", language: language))
                    }
                    .accessibilityLabel(L10n.string("Codex reminder delay", language: language))
                }

                if followUpReminders || codexCompletionReminders, let reminderIssue {
                    LabeledContent {
                        Button(L10n.string("Retry", language: language)) {
                            TaskNotifier.shared.retryFollowUpReminderSetup()
                        }
                    } label: {
                        Text(L10n.string(reminderIssue, language: language))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Toggle(isOn: $signalSounds) {
                    SettingsRowLabel(
                        title: "Signal Sounds",
                        subtitle: "Short cues that Dev Island plays itself, with or without a banner. They also play while a Focus is on."
                    )
                }
                .toggleStyle(.switch)
                .accessibilityHint(L10n.string("Turns every cue on or off.", language: language))

                if signalSounds {
                    cueRow(.sessionStart, title: "When a Session Starts", isOn: $cueSessionStart)
                    cueRow(.waiting, title: "When Input Is Needed", isOn: $cueWaiting)
                    cueRow(.failed, title: "When a Task Fails", isOn: $cueFailed)
                    cueRow(.completed, title: "When a Task Finishes", isOn: $cueCompleted)

                    LabeledContent {
                        Slider(value: $cueVolume, in: 0...1) { editing in
                            // Hear the level that was just chosen.
                            if !editing { TaskNotifier.shared.previewSignalSound(.completed) }
                        }
                        .frame(width: 180)
                        .accessibilityLabel(L10n.string("Cue Volume", language: language))
                    } label: {
                        Text(L10n.string("Cue Volume", language: language))
                    }

                    SettingsToggleRow(
                        title: "Quiet Hours",
                        subtitle: "No cue plays between these times, on either side of midnight. The island still shows and opens as usual.",
                        isOn: $quietHours
                    )
                    if quietHours {
                        LabeledContent {
                            HStack(spacing: 8) {
                                DatePicker(L10n.string("Quiet hours start", language: language),
                                           selection: clockBinding($quietHoursStart), displayedComponents: .hourAndMinute)
                                    .labelsHidden()
                                Text(verbatim: "–").foregroundStyle(.secondary)
                                DatePicker(L10n.string("Quiet hours end", language: language),
                                           selection: clockBinding($quietHoursEnd), displayedComponents: .hourAndMinute)
                                    .labelsHidden()
                            }
                        } label: {
                            Text(L10n.string("From – to", language: language))
                        }
                    }
                }

            }

            // Vibe Island's "Quiet scenes" (contract v7.2.87).
            Section(L10n.string("Quiet Scenes", language: language)) {
                SettingsToggleRow(
                    title: "When the Screen Is Locked or Asleep",
                    subtitle: "No cue and no automatic opening, requests included. What happened still shows on the island.",
                    isOn: $quietWhenLocked
                )
                SettingsToggleRow(
                    title: "When Recording or Sharing the Screen",
                    subtitle: "The island stays out of recordings, screen sharing and screenshots, so nobody watching sees it or a request's command. You still see it as usual.",
                    isOn: $hideFromScreenCapture
                )
            }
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

    private var showsAuthorizationIssue: Bool {
        notificationsEnabled && authorizationIssue != nil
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
        initialLiveReadinessSnapshot: LocalLiveReadinessSnapshot? = nil,
        presentationSnapshot: Binding<SettingsAgentPresentationSnapshot>,
        connectionsOperation: Binding<LocalAgentConnectionsOperationState>,
        agentRoute: Binding<SettingsAgentRouteState> = .constant(.init()),
        onRevealDiagnostics: @escaping () -> Void = {}
    ) {
        self.store = store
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

    private var reportingNotice: LocalAgentReportingNotice? {
        LocalAgentReportingPresentation.notice(
            store.reportingHealth,
            visibleTaskSources: Set(store.tasks.filter { $0.status == .running || $0.status == .waiting }.map(\.source)),
            language: language
        )
    }

    private var showsHookServiceNotice: Bool {
        switch store.localHookServiceStatus {
        case .retrying, .unavailable, .stopped: return true
        case .starting, .listening: return false
        }
    }

    var body: some View {
        Form {
            Section {
                if showsHookServiceNotice {
                    LocalHookServiceNotice(store: store)
                }
                if let notice = reportingNotice {
                    LocalAgentReportingNoticeView(notice: notice, isChecking: liveReadinessCheckState.isChecking) {
                        expandedSource = notice.source
                        checkLiveReadiness(for: notice.source)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsPaneIntro(pane: .agents)
                    summaryLine
                }
            }

            ForEach(groupedLocalAgents, id: \.group) { entry in
                if entry.group == .notConnected {
                    Section {
                        DisclosureGroup(isExpanded: $showsAvailableAgents) {
                            agentRows(entry.descriptors)
                        } label: {
                            LabeledContent(L10n.string("Add an Agent", language: language)) {
                                Text(verbatim: "\(entry.descriptors.count)")
                                    .monospacedDigit()
                            }
                        }
                    }
                } else if entry.group == .connected {
                    connectedAgentSections(entry.descriptors)
                } else {
                    Section {
                        agentRows(entry.descriptors)
                    } header: {
                        groupLabel(
                            entry.group?.title(language: language) ?? L10n.string("Local Agents", language: language),
                            tone: entry.group == .needsAttention ? .attention : .raised
                        )
                    }
                }
            }

            Section {
                if store.apiKeyStatus == .valid {
                    ManusServiceRow(store: store)
                } else {
                    DisclosureGroup(isExpanded: $showsCloudConnection) {
                        ManusServiceRow(store: store)
                    } label: {
                        Text(L10n.string("Connect Manus cloud", language: language))
                    }
                }
            }

            Section {
                DisclosureGroup(isExpanded: $showsTroubleshooting) {
                    readinessCard
                    localAgentMaintenanceRow
                } label: {
                    Text(L10n.string("Connection help", language: language))
                }
                if showsGatewayRestartAfterBulkDisconnect {
                    GatewayRestartReminder()
                }
                if showsHermesRestartAfterBulkFailure {
                    Text(L10n.string("Hermes connection files may have been restored, but its previous plugin has stopped. Quit and reopen Hermes Desktop to resume observation.", language: language))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: reportingNotice?.source) { await store.refreshReportingHealth() }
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
        return Group {
            Section {
                agentRows(sections.primary)
            } header: {
                groupLabel(L10n.string("Your Agents", language: language), tone: .raised)
            }
            if !sections.other.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsOtherConfiguredAgents) {
                        agentRows(sections.other)
                    } label: {
                        LabeledContent(L10n.string("Other configured Agents", language: language)) {
                            Text(verbatim: "\(sections.other.count)").monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private func agentRows(_ descriptors: [LocalAgentDescriptor]) -> some View {
        ForEach(descriptors, id: \.source) { descriptor in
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

    private var summaryLine: some View {
        Text(LocalAgentRowPresentation.summary(
            descriptors: LocalAgentRegistry.all,
            states: connectionStates,
            language: language,
            awaitingActivitySources: awaitingActivitySources,
            desktopQuestionsReady: store.codexQuestions.desktopConnectionState == .connected
        ))
        .font(.callout)
        .foregroundStyle(.tertiary)
        .textCase(nil)
        .monospacedDigit()
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func groupLabel(_ text: String, tone: WindowSurfaceTone) -> some View {
        Text(text)
            .foregroundStyle(
                tone == .attention ? Palette.Window.attentionText : Palette.Window.textSecondary
            )
    }

    private func toggleExpanded(_ source: String) {
        agentRoute.cancel()
        withAnimation(reduceMotion ? nil : Motion.layout) {
            expandedSource = expandedSource == source ? nil : source
        }
    }

    // MARK: Footer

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
                .font(.callout)
                .foregroundStyle(maintenanceFailed
                                 ? Palette.Window.destructive
                                 : Palette.Window.textSecondary)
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
                .disabled(!hasManagedLocalHooks || isRefreshingManagedHookState)
                .accessibilityHint(
                    L10n.string(
                        "Removes only Dev Island's managed Hooks from every local Agent",
                        language: language
                    )
                )
            }
        }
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
        HStack(spacing: 10) {
            Group {
                if content.tone == .checking {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot == nil && !isChecking
                     ? L10n.string("Island not reacting?", language: language)
                     : content.title)
                Text(content.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
            .disabled(isChecking || isMutationInProgress)
            .accessibilityHint(
                L10n.string(
                    "Checks local CLI versions, managed Hooks, Codex trust, and the private listener without changing configuration.",
                    language: language
                )
            )
        }
        .accessibilityElement(children: .contain)
    }

    private var buttonTitle: String {
        if isChecking { return "Checking…" }
        return snapshot == nil ? "Check this Mac" : "Check again"
    }

    private var tint: Color {
        switch content.tone {
        case .neutral:   return Palette.Window.textSecondary
        case .checking:  return Palette.Window.stateNeutral
        case .retry:     return Palette.Window.stateNeutral
        case .ready:     return Palette.Window.stateCompleted
        case .attention: return Palette.Window.stateWaiting
        }
    }

    private var symbol: String {
        switch content.tone {
        case .neutral, .checking: return "stethoscope"
        case .retry:     return "arrow.clockwise.circle"
        case .ready:     return "checkmark.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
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
        SettingsNotice(
            symbol: "antenna.radiowaves.left.and.right.slash",
            tint: Palette.Window.attentionText,
            title: notice.title,
            detail: notice.hint
        ) {
            Button(L10n.string(isChecking ? "Checking…" : "Check connection", language: language), action: onCheck)
                .disabled(isChecking)
                .accessibilityLabel(L10n.format(
                    isChecking ? "Checking %@ reporting" : "Check %@ reporting",
                    language: language,
                    LocalAgentRegistry.descriptor(for: notice.source)?.displayName ?? notice.source
                ))
                .accessibilityIdentifier("settings-agent-\(notice.source)-check-reporting")
        }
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
        SettingsNotice(
            symbol: isRecovering ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill",
            tint: tint,
            title: L10n.string(title, language: language),
            detail: L10n.string(detail, language: language)
        ) {
            Button(L10n.string("Retry Now", language: language)) {
                store.retryLocalHookService()
            }
            .accessibilityHint(
                L10n.string("Restarts the local Agent listener", language: language)
            )
        }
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
            return Palette.Window.stateNeutral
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
                    Text(verbatim: "Manus").font(Typo.bodyStrong)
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
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.format("Disconnect %@", language: language, "Manus"))
            .accessibilityIdentifier("settings-agent-manus-disconnect")
        } else {
            Button {
                Task { await connect() }
            } label: {
                Text(L10n.string("Connect", language: language))
            }
            .buttonStyle(.bordered)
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
                .textFieldStyle(.roundedBorder)
                .font(Typo.mono)
                .labelsHidden()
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
                // The header swaps layouts when its action changes; a
                // crossfade would overlay the old button on the new chevron.
                .transaction(value: action) { $0.animation = nil }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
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
                        .buttonStyle(.borderless)
                        if codexOpenFailed {
                            Text(L10n.string("Could not open Codex. Open it from Applications.", language: language))
                                .font(Typo.caption)
                        }
                    }
                }
                .foregroundStyle(Palette.Window.textSecondary)
                .padding(.leading, 40)
                .padding(.top, 6)
            }

            if let lastError = feedback.error {
                Text(lastError)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.Window.destructive)
                    .padding(.leading, 40)
                    .padding(.top, 6)
            }

            if let result = openClawRestartResult, !store.hasReceivedCurrentOpenClawPluginActivity {
                Text(L10n.string(OpenClawRestartPresentation.messageKey(result), language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.leading, 40)
                    .padding(.top, 6)
            }

            if let message = openClawConnectionCheckMessage {
                Text(L10n.string(message, language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.leading, 40)
                    .padding(.top, 6)
            }

            if feedback.showsGatewayRestartReminder,
               !restartSession.hasPendingRequest,
               !store.hasReceivedCurrentOpenClawPluginActivity {
                GatewayRestartReminder()
                    .padding(.leading, 40)
                    .padding(.top, 6)
            }

            if feedback.hermesMayNeedRestart, !store.localHookEventSources.contains("hermes") {
                Text(L10n.string("If activity does not appear, quit and reopen Hermes when your current work is finished.", language: language))
                    .font(Typo.callout)
                    .foregroundStyle(Palette.Window.textSecondary)
                    .padding(.leading, 40)
                    .padding(.top, 6)
            }

            if isExpanded, canExpand {
                details
                    .padding(.leading, 40)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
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
                .buttonStyle(.borderedProminent)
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
                .buttonStyle(.borderedProminent)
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
                .buttonStyle(.bordered)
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
                .buttonStyle(.borderedProminent)
                .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)

            case .activate:
                Button {
                    apply(.activateHermes)
                } label: {
                    Text(L10n.string("Connect and enable", language: language))
                }
                .buttonStyle(.borderedProminent)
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
                            .buttonStyle(.bordered)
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
                    }
                    settingsDivider
                    detailLine(
                        title: L10n.string("Tool activity", language: language),
                        subtitle: L10n.string(
                            "Show the step a running Codex turn is on, as Codex records it: a command's first line with obvious secrets masked, a file name, or a tool. Kept in memory only; requires Task activity.",
                            language: language)
                    ) {
                        Toggle(L10n.string("Tool activity", language: language), isOn: Binding(
                            get: { store.codexToolActivityEnabled },
                            set: { store.setCodexToolActivityEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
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
                        .buttonStyle(.borderless)
                        .accessibilityHint(L10n.string(
                            "Review the exact commands before authorizing Dev Island hooks",
                            language: language
                        ))
                    } else if descriptor.source == "codex", connectionState == .disconnected {
                        Button(L10n.string("Connect approvals", language: language)) {
                            apply(.enable)
                        }
                        .buttonStyle(.bordered)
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
                    .buttonStyle(.bordered)
                    .disabled(connectionsOperation.isMutating || configurationState.isBusy || isBusy)
                    .accessibilityLabel(L10n.format("Check %@ connection", language: language, descriptor.displayName))
                    .accessibilityIdentifier("settings-agent-\(descriptor.source)-check-connection")
                    if action != .update {
                        Button(L10n.string("Repair connection", language: language)) { apply(.update) }
                            .buttonStyle(.borderless)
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
                .buttonStyle(.borderless)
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
                    .buttonStyle(.bordered)
                    .disabled(connectionsOperation.isMutating || isCheckingConfiguration || isBusy || pluginStoragePanel != nil)
                    .accessibilityLabel(L10n.string("Move Hermes plugin files to an external disk", language: language))
                    .accessibilityIdentifier("settings-hermes-storage-move")
            }
            if status != .external {
                Button(L10n.string("Recover file operation…", language: language)) { chooseHermesStorage(recovering: true) }
                    .buttonStyle(.bordered)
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
                    .buttonStyle(.bordered)
                    .disabled(connectionsOperation.isMutating || isCheckingConfiguration || isBusy || pluginStoragePanel != nil)
                    .accessibilityLabel(L10n.string("Move OpenClaw plugin files to an external disk", language: language))
                    .accessibilityIdentifier("settings-openclaw-storage-move")
            }
            if status != .external {
                Button(L10n.string("Recover file operation…", language: language)) { chooseOpenClawStorage(recovering: true) }
                    .buttonStyle(.bordered)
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

/// How the island looks: the island itself as it is now, then what the
/// open panel is drawn with. Where Vibe Island has its Display pane.
private struct DisplaySection: View {
    @AppStorage(IslandBarLayoutStyle.preferenceKey)
    private var barLayout = IslandBarLayoutStyle.clean.rawValue
    @AppStorage(IslandBarUsage.preferenceKey)
    private var showsBarUsage = IslandBarUsage.defaultValue
    @AppStorage(IslandExpandedTextSize.preferenceKey)
    private var expandedTextSize = IslandExpandedTextSize.standard.rawValue
    @AppStorage(IslandPanelLook.preferenceKey)
    private var panelLook = IslandPanelLook.defaultValue.rawValue
    @AppStorage(IslandGlassLevel.preferenceKey)
    private var glassLevel = IslandGlassLevel.defaultValue.rawValue
    @AppStorage(IslandGlassReadability.preferenceKey)
    private var glassReadability = IslandGlassReadability.defaultValue.rawValue
    @AppStorage(IslandOutputSpeed.preferenceKey)
    private var showsOutputSpeed = IslandOutputSpeed.defaultValue
    @AppStorage(IslandSessionCardDetails.projectNameKey) private var cardShowsProjectName = true
    @AppStorage(IslandSessionCardDetails.branchKey) private var cardShowsBranch = true
    @AppStorage(IslandSessionCardDetails.modelKey) private var cardShowsModel = true
    @AppStorage(IslandSessionCardDetails.effortKey) private var cardShowsEffort = true
    @AppStorage(IslandSessionCardDetails.subagentsKey) private var cardShowsSubagents = true
    @AppStorage(IslandSessionCardDetails.activityKey) private var cardShowsActivity = true
    @AppStorage(IslandSessionCardDetails.terminalKey) private var cardShowsTerminal = true
    @AppStorage(IslandPanelSize.maxHeightKey)
    private var panelMaxHeight = IslandPanelSize.defaultMaxHeight
    @AppStorage(IslandPanelSize.maxWidthKey)
    private var panelMaxWidth = IslandPanelSize.defaultMaxWidth
    @AppStorage(IslandCompletionCardHeight.key)
    private var completionCardHeight = IslandCompletionCardHeight.defaultHeight
    @Environment(\.devIslandLanguage) private var language

    private var panelSizeIsStandard: Bool {
        IslandPanelSize(maxHeight: panelMaxHeight, maxWidth: panelMaxWidth) == .standard
            && IslandCompletionCardHeight.sanitized(completionCardHeight) == IslandCompletionCardHeight.defaultHeight
    }

    var body: some View {
        Form {
            Section {
                IslandLivePreview()
                    .listRowInsets(EdgeInsets())
                IslandBarLayoutPicker(selection: $barLayout)
            } header: {
                SettingsPaneIntro(pane: .display)
            } footer: {
                Text(L10n.string("The layout applies on a display without a notch.", language: language))
            }

            Section {
                SettingsToggleRow(
                    title: "Show Usage on the Collapsed Island",
                    subtitle: "The window nearest its limit, in place of the light and the status line. A request that waits for you still comes first. Needs a provider turned on in Usage & Limits.",
                    isOn: $showsBarUsage
                )
                IslandDisplayPicker()
                MenuBarUsageSettings()
            }

            Section(L10n.string("Appearance", language: language)) {
                Picker(selection: $expandedTextSize) {
                    Text(L10n.string("Standard", language: language)).tag("standard")
                    Text(L10n.string("Larger", language: language)).tag("larger")
                } label: {
                    SettingsRowLabel(
                        title: "Expanded text size",
                        subtitle: "Make questions and commands easier to read on the island."
                    )
                }

                if IslandPanelLook.isGlassAvailable {
                    Picker(selection: Binding(
                        get: { IslandPanelLook(storedValue: panelLook).rawValue },
                        set: { panelLook = $0 }
                    )) {
                        ForEach(IslandPanelLook.allCases) { option in
                            Text(L10n.string(option.labelKey, language: language)).tag(option.rawValue)
                        }
                    } label: {
                        SettingsRowLabel(
                            title: "Panel look",
                            subtitle: "Liquid Glass lets the desktop show through the open island. Fading Glass keeps the top black and turns to clear glass towards the bottom. The bar stays black, and Reduce Transparency keeps the whole island black."
                        )
                    }

                    if IslandPanelLook(storedValue: panelLook).isGlass {
                        Picker(selection: Binding(
                            get: { IslandGlassLevel(storedValue: glassLevel).rawValue },
                            set: { glassLevel = $0 }
                        )) {
                            ForEach(IslandGlassLevel.allCases) { option in
                                Text(L10n.string(option.labelKey, language: language)).tag(option.rawValue)
                            }
                        } label: {
                            SettingsRowLabel(
                                title: "Glass level",
                                subtitle: "How much of the desktop shows through the glass."
                            )
                        }

                        Picker(selection: Binding(
                            get: { IslandGlassReadability(storedValue: glassReadability).rawValue },
                            set: { glassReadability = $0 }
                        )) {
                            ForEach(IslandGlassReadability.allCases) { option in
                                Text(L10n.string(option.labelKey, language: language)).tag(option.rawValue)
                            }
                        } label: {
                            SettingsRowLabel(
                                title: "Readability",
                                subtitle: "High keeps the glass darker behind text over a bright desktop."
                            )
                        }
                    }
                }
            }

            Section(L10n.string("Panel Size", language: language)) {
                IslandPanelSizeRow(
                    title: "Maximum height",
                    subtitle: "The open island grows with its list up to this height, then the list scrolls.",
                    value: $panelMaxHeight,
                    range: IslandPanelSize.heightRange,
                    fallback: IslandPanelSize.defaultMaxHeight
                )
                IslandPanelSizeRow(
                    title: "Maximum width",
                    subtitle: "How wide the open island is. Beside a camera notch it keeps its own width.",
                    value: $panelMaxWidth,
                    range: IslandPanelSize.widthRange,
                    fallback: IslandPanelSize.defaultMaxWidth
                )
                IslandPanelSizeRow(
                    title: "Completion card height",
                    subtitle: "How tall the final reply under a finished session opens. A longer reply scrolls inside it.",
                    value: $completionCardHeight,
                    range: IslandCompletionCardHeight.range,
                    fallback: IslandCompletionCardHeight.defaultHeight,
                    step: IslandCompletionCardHeight.step
                )
                if !panelSizeIsStandard {
                    Button(L10n.string("Restore Default Size", language: language)) {
                        panelMaxHeight = IslandPanelSize.defaultMaxHeight
                        panelMaxWidth = IslandPanelSize.defaultMaxWidth
                        completionCardHeight = IslandCompletionCardHeight.defaultHeight
                    }
                }
            }

            Section(L10n.string("Session Cards", language: language)) {
                SettingsToggleRow(
                    title: "Show Project Name",
                    subtitle: "Before a session's own title. A session without a title keeps its project's name.",
                    isOn: $cardShowsProjectName
                )
                SettingsToggleRow(
                    title: "Show Branch",
                    subtitle: "The branch of the checkout a session runs in, on its first line.",
                    isOn: $cardShowsBranch
                )
                SettingsToggleRow(
                    title: "Show Model",
                    subtitle: "The model a session runs with, when its Agent reports it.",
                    isOn: $cardShowsModel
                )
                SettingsToggleRow(
                    title: "Show Reasoning Effort",
                    subtitle: "Beside the model, when the Agent reports one.",
                    isOn: $cardShowsEffort
                )
                SettingsToggleRow(
                    title: "Show Output Speed",
                    subtitle: "After the model name on a Codex session, show how fast this turn's replies were written, in tokens per second, waiting for the first token included.",
                    isOn: $showsOutputSpeed
                )
                SettingsToggleRow(
                    title: "Show Subagents",
                    subtitle: "Under a session, the subagents it started and what each is doing.",
                    isOn: $cardShowsSubagents
                )
                SettingsToggleRow(
                    title: "Show Activity Details",
                    subtitle: "While a session works, the tool call in flight on its last line.",
                    isOn: $cardShowsActivity
                )
                SettingsToggleRow(
                    title: "Show Terminal",
                    subtitle: "At a card's right end, the icon of the terminal or app a session runs in, when the session reports it.",
                    isOn: $cardShowsTerminal
                )
                SessionCardPreview(
                    details: IslandSessionCardDetails(
                        showsProjectName: cardShowsProjectName, showsBranch: cardShowsBranch,
                        showsModel: cardShowsModel, showsEffort: cardShowsEffort,
                        showsSubagents: cardShowsSubagents, showsActivity: cardShowsActivity,
                        showsTerminal: cardShowsTerminal),
                    showsOutputSpeed: showsOutputSpeed)
            }
        }
    }
}

/// Display › Display (contract v7.2.110): which display the island sits
/// on. The menu lists the displays connected now and is read again when
/// one is plugged in or out.
struct IslandDisplayPicker: View {
    /// Deterministic displays for tests and snapshots.
    var connectedOverride: [IslandDisplay]? = nil

    @AppStorage(IslandDisplayChoice.key) private var stored = IslandDisplayChoice.mainValue
    @AppStorage(IslandDisplayChoice.nameKey) private var storedName = ""
    @State private var connected: [IslandDisplay] = []
    @Environment(\.devIslandLanguage) private var language

    private var choice: IslandDisplayChoice { IslandDisplayChoice(storedValue: stored) }
    private var displays: [IslandDisplay] { connectedOverride ?? connected }
    private var options: [IslandDisplayOption] {
        IslandDisplayOption.all(connected: displays, choice: choice, storedName: storedName)
    }

    var body: some View {
        Picker(selection: Binding(
            get: { choice.storedValue },
            set: { value in
                // Keep the name for when the display is unplugged. Choosing
                // the unplugged display's own row again changes nothing.
                if let display = displays.first(where: { $0.uuid == value }) {
                    storedName = display.name
                } else if value != choice.storedValue {
                    storedName = ""
                }
                stored = IslandDisplayChoice(storedValue: value).storedValue
            }
        )) {
            ForEach(options) { option in
                Text(verbatim: Self.title(option.title, language: language)).tag(option.value)
            }
        } label: {
            SettingsRowLabel(
                title: "Show on Display",
                subtitle: "Which display the island sits on. While the chosen display is disconnected, the island stays on the main display."
            )
        }
        .onAppear { connected = IslandDisplays.connected() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in
            connected = IslandDisplays.connected()
        }
    }

    static func title(_ title: IslandDisplayOption.Title, language: DevIslandLanguage) -> String {
        switch title {
        case .main:
            L10n.string("Main Display", language: language)
        case .named(let name):
            name
        case .notConnected(let name):
            L10n.format("%@ (not connected)", language: language,
                        name ?? L10n.string("Chosen display", language: language))
        }
    }
}

/// One of Display › Panel Size's sliders, with its value in points
/// beside it. What is stored is always in range and on a step.
private struct IslandPanelSizeRow: View {
    let title: String
    let subtitle: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let fallback: Double
    var step: Double = IslandPanelSize.step
    @Environment(\.devIslandLanguage) private var language

    private var shown: Double { IslandPanelSize.sanitized(value, in: range, fallback: fallback, step: step) }

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(
                    value: Binding(
                        get: { shown },
                        set: { value = IslandPanelSize.sanitized($0, in: range, fallback: fallback, step: step) }
                    ),
                    in: range,
                    step: step
                )
                .frame(width: 180)
                .accessibilityLabel(L10n.string(title, language: language))
                .accessibilityValue(Text(verbatim: "\(Int(shown)) pt"))
                Text(verbatim: "\(Int(shown)) pt")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 50, alignment: .trailing)
            }
        } label: {
            SettingsRowLabel(title: title, subtitle: subtitle)
        }
    }
}

private struct GeneralSection: View {
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var lastError: String?
    @State private var canObserveGlobalKeys = InputPermissions.canObserveGlobalKeys
    @AppStorage(DevIslandLanguage.preferenceKey)
    private var storedLanguage = DevIslandLanguage.system.rawValue
    @AppStorage(GlobalDecisionShortcutPreferences.enabledKey)
    private var globalDecisionShortcutsEnabled = true
    @AppStorage(SessionSwitcherPreferences.enabledKey)
    private var sessionSwitcherEnabled = true
    @AppStorage(IslandHoverOpen.preferenceKey)
    private var hoverOpen = IslandHoverOpen.defaultValue.rawValue
    @AppStorage(IslandHoverOpen.lastDelayKey)
    private var lastHoverDelay = IslandHoverOpen.defaultValue.delay ?? 0.4
    @AppStorage(IslandCollapseOnLeave.preferenceKey)
    private var collapseOnLeave = IslandCollapseOnLeave.defaultValue
    @AppStorage(IslandBriefReveal.dwellKey)
    private var revealDwell = IslandBriefReveal.dwellDefault
    @AppStorage(IslandBriefReveal.closeOnOutsideClickKey)
    private var revealClosesOnOutsideClick = IslandBriefReveal.closeOnOutsideClickDefault
    @AppStorage(IslandVisibility.hideInFullscreenKey)
    private var hideInFullscreen = IslandVisibility.hideInFullscreenDefault
    @AppStorage(IslandClickJump.preferenceKey)
    private var clickJumps = IslandClickJump.defaultValue
    @AppStorage(IdleSessionCleanup.preferenceKey)
    private var idleCleanupMinutes = IdleSessionCleanup.defaultMinutes
    @AppStorage(IslandVisibility.hideWhenIdleKey)
    private var hideWhenIdle = IslandVisibility.hideWhenIdleDefault
    @AppStorage(TerminalAutomation.preferenceKey)
    private var terminalTabAutomationEnabled = false
    @State private var terminalAutomationEntries: [TerminalAutomationPresentation.Entry] = []
    /// Counts the reads of macOS's answer, so a slow one cannot overwrite a
    /// newer one.
    @State private var terminalAutomationRefresh = 0
    @State private var editorTerminals = EditorTerminalJumpModel()
    @Environment(\.devIslandLanguage) private var language

    private var selectedLanguage: DevIslandLanguage {
        DevIslandLanguage(rawValue: storedLanguage) ?? .system
    }

    var body: some View {
        Form {
            Section {
                SettingsToggleRow(
                    title: "Launch at Login",
                    subtitle: "Open Island automatically when you log in.",
                    isOn: $launchAtLogin
                )
                .onChange(of: launchAtLogin) { _, new in
                    apply(launchAtLogin: new)
                }

                if let lastError {
                    Text(lastError)
                        .font(.callout)
                        .foregroundStyle(Palette.Window.stateFailed)
                }

                Picker(selection: Binding(
                    get: { selectedLanguage.rawValue },
                    set: { storedLanguage = $0 }
                )) {
                    ForEach(DevIslandLanguage.allCases) { option in
                        Text(L10n.string(option.displayKey, language: language))
                            .tag(option.rawValue)
                    }
                } label: {
                    SettingsRowLabel(
                        title: "Language",
                        subtitle: "Change Dev Island without changing your Mac language."
                    )
                }
                .accessibilityLabel(L10n.string("Interface Language", language: language))
            } header: {
                SettingsPaneIntro(pane: .general)
            }

            Section(L10n.string("Shortcuts", language: language)) {
                SettingsToggleRow(
                    title: "Decide from Anywhere",
                    subtitle: "While a request’s Allow and Deny buttons are showing on the island, press ⌃Y to allow or ⌃N to deny from any app. The rest of the time the two keys stay with the app you are in. Plan reviews and questions are answered on the island.",
                    isOn: $globalDecisionShortcutsEnabled
                )

                SettingsToggleRow(
                    title: "Switch Sessions from Anywhere",
                    subtitle: "Tap ⌃G to open the list of sessions: ↑ and ↓ choose, Return goes there, Esc closes. Or hold ⌃ and press G again to go through them, then let go of ⌃ to jump. ⌃⇧G goes back. While this is on, ⌃G does not reach the app in front.",
                    isOn: $sessionSwitcherEnabled
                )

                if !canObserveGlobalKeys {
                    escShortcutRow
                }
            }

            Section(L10n.string("Opening", language: language)) {
                SettingsToggleRow(
                    title: "Open on Hover",
                    subtitle: "Open the island when the pointer rests on it. When this is off, only a click opens it.",
                    isOn: Binding(
                        get: { IslandHoverOpen(storedValue: hoverOpen).opensOnHover },
                        set: { on in
                            if on {
                                hoverOpen = IslandHoverOpen(delay: lastHoverDelay).rawValue
                            } else {
                                // Also a delay chosen before the slider existed.
                                if let delay = IslandHoverOpen(storedValue: hoverOpen).delay { lastHoverDelay = delay }
                                hoverOpen = IslandHoverOpen.clickOnly.rawValue
                            }
                        }
                    )
                )

                if IslandHoverOpen(storedValue: hoverOpen).opensOnHover {
                    LabeledContent {
                        HStack(spacing: 10) {
                            Slider(
                                value: Binding(
                                    get: { IslandHoverOpen(storedValue: hoverOpen).delay ?? 0 },
                                    set: { seconds in
                                        let stop = IslandHoverOpen(delay: seconds)
                                        hoverOpen = stop.rawValue
                                        lastHoverDelay = stop.delay ?? 0
                                    }
                                ),
                                in: 0...(IslandHoverOpen.delayStops.last?.delay ?? 0.8),
                                step: 0.2
                            )
                            .frame(width: 160)
                            .accessibilityLabel(L10n.string("Hover Delay", language: language))
                            Text(L10n.string(IslandHoverOpen(storedValue: hoverOpen).labelKey, language: language))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 84, alignment: .leading)
                        }
                    } label: {
                        SettingsRowLabel(
                            title: "Hover Delay",
                            subtitle: "How long the pointer has to rest there. With no delay, a pointer passing over the island opens it too."
                        )
                    }
                }
            }

            Section(L10n.string("Closing", language: language)) {
                SettingsToggleRow(
                    title: "Close When the Pointer Leaves",
                    subtitle: "Fold the open island a moment after the pointer leaves it. When this is off, it stays open until you press Esc or click outside it. A request that waits for you keeps it open either way.",
                    isOn: $collapseOnLeave
                )

                Picker(selection: Binding(
                    get: { Int(IslandBriefReveal.dwellChoices.contains(revealDwell)
                        ? revealDwell : IslandBriefReveal.dwellDefault) },
                    set: { revealDwell = $0 }
                )) {
                    ForEach(IslandBriefReveal.dwellChoices, id: \.self) { seconds in
                        Text(L10n.format("%lld s", language: language, Int64(seconds))).tag(seconds)
                    }
                } label: {
                    SettingsRowLabel(
                        title: "Brief Reveals Stay For",
                        subtitle: "How long the island stays open when it opens by itself for a finished or failed task. Esc closes it sooner, and pointing at it keeps it. A request that waits for you never closes by itself."
                    )
                }

                SettingsToggleRow(
                    title: "A Click Elsewhere Closes a Brief Reveal",
                    subtitle: "When this is off, clicking in another app leaves a brief reveal until its time is up. Any other open panel still closes on a click outside.",
                    isOn: $revealClosesOnOutsideClick
                )
            }

            Section(L10n.string("Showing and Hiding", language: language)) {
                SettingsToggleRow(
                    title: "Hide in Full Screen",
                    subtitle: "Keep the island out of other apps' full-screen spaces. A request that waits for you still shows there, and so does the panel when you open it with a shortcut or from the menu bar.",
                    isOn: $hideInFullscreen
                )

                Picker(selection: Binding(
                    get: { IdleSessionCleanup.choices.contains(idleCleanupMinutes)
                        ? idleCleanupMinutes : IdleSessionCleanup.defaultMinutes },
                    set: { idleCleanupMinutes = $0 }
                )) {
                    ForEach(IdleSessionCleanup.choices, id: \.self) { minutes in
                        Text(IdleSessionCleanup.label(minutes: minutes, language: language)).tag(minutes)
                    }
                } label: {
                    SettingsRowLabel(
                        title: "Drop Silent Sessions After",
                        subtitle: "A session that still says it is working but has reported nothing for this long is taken off the island: its terminal was closed or its Agent stopped without saying so. It comes back if it reports again, and a session that waits for you is never dropped."
                    )
                }

                SettingsToggleRow(
                    title: "Hide When Idle",
                    subtitle: "Fade the island out after 30 seconds with no session working or waiting. It comes back when a session works or needs you, and when the pointer reaches its place.",
                    isOn: $hideWhenIdle
                )
            }

            Section(L10n.string("Clicking a Session", language: language)) {
                SettingsToggleRow(
                    title: "Click a Session to Go There",
                    subtitle: "Clicking a session's row brings its terminal or app to the front. When this is off, a click on a row does nothing; ⌃G still goes to a session.",
                    isOn: $clickJumps
                )

                SettingsToggleRow(
                    title: "Jump to the Exact Terminal Tab",
                    subtitle: "In Terminal and Ghostty, select the tab a session runs in when you click it. macOS asks once for each terminal whether Dev Island may control it. Dev Island only reads each tab's device and folder to find the session's tab, then selects it.",
                    isOn: $terminalTabAutomationEnabled
                )
                .onChange(of: terminalTabAutomationEnabled) { _, enabled in
                    // Turning it on is the moment to let macOS ask, while
                    // the user knows why it is asking.
                    refreshTerminalAutomation(lettingMacOSAsk: enabled)
                }

                if terminalTabAutomationEnabled {
                    terminalAutomationRow
                }
            }

            editorTerminalsSection
        }
        .task {
            refreshTerminalAutomation()
            editorTerminals.refresh()
        }
        // The user grants the permission in System Settings, so re-read it
        // whenever they come back to us rather than caching it for the
        // lifetime of the window.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            canObserveGlobalKeys = InputPermissions.canObserveGlobalKeys
            refreshTerminalAutomation()
            editorTerminals.refresh()
        }
    }

    /// One row for each editor found on this Mac, with what is there and
    /// the one thing that can be done about it. Nothing is installed or
    /// removed except by these buttons.
    private var editorTerminalsSection: some View {
        Section {
            SettingsRowLabel(title: EditorTerminalJumpPresentation.title,
                             subtitle: EditorTerminalJumpPresentation.subtitle)
            if !editorTerminals.socketPathFits {
                Text(L10n.string(EditorTerminalJumpPresentation.pathTooLong, language: language))
                    .font(.callout)
                    .foregroundStyle(Palette.Window.attentionText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if editorTerminals.rows.isEmpty {
                Text(L10n.string(EditorTerminalJumpPresentation.noEditors, language: language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(editorTerminals.rows) { row in
                LabeledContent {
                    if editorTerminals.busy.contains(row.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(L10n.string(EditorTerminalJumpPresentation.actionTitle(row), language: language)) {
                            switch EditorTerminalJumpPresentation.action(row) {
                            case .install, .update: editorTerminals.install(row.id)
                            case .remove: editorTerminals.remove(row.id)
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.editor.name)
                        Text(L10n.string(EditorTerminalJumpPresentation.status(row), language: language))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let failure = editorTerminals.failures[row.id] {
                            Text(L10n.string(EditorTerminalJumpPresentation.message(failure), language: language))
                                .font(.callout)
                                .foregroundStyle(Palette.Window.attentionText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            LabeledContent {
                Button(L10n.string(EditorTerminalJumpPresentation.showPackage, language: language)) {
                    editorTerminals.revealPackage()
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string(EditorTerminalJumpPresentation.manualTitle, language: language))
                    Text(L10n.string(EditorTerminalJumpPresentation.manualSubtitle, language: language))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if editorTerminals.packageFailed {
                        Text(L10n.string(EditorTerminalJumpPresentation.packageFailed, language: language))
                            .font(.callout)
                            .foregroundStyle(Palette.Window.attentionText)
                    }
                }
            }
        }
    }

    /// Reads what macOS decided for each terminal, which it is asked only
    /// while the feature is on. With `lettingMacOSAsk`, macOS then shows
    /// its prompt for each running terminal it has not asked about, and the
    /// row is read again once those are answered.
    private func refreshTerminalAutomation(lettingMacOSAsk: Bool = false) {
        terminalAutomationRefresh += 1
        let refresh = terminalAutomationRefresh
        let enabled = terminalTabAutomationEnabled
        Task { @MainActor in
            let entries = await TerminalAutomationPresentation.currentEntries(isEnabled: enabled)
            if refresh == terminalAutomationRefresh { terminalAutomationEntries = entries }
            guard enabled, lettingMacOSAsk else { return }
            await TerminalAutomation.requestPermissionForRunningTerminals()
            refreshTerminalAutomation()
        }
    }

    /// What macOS has decided for each terminal. A refusal can only be
    /// changed in System Settings, so the way there is offered only then.
    private var terminalAutomationRow: some View {
        LabeledContent {
            if TerminalAutomationPresentation.needsSystemSettings(terminalAutomationEntries),
               let url = TerminalAutomation.systemSettingsURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Text(L10n.string("Open System Settings", language: language))
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("Terminal Access", language: language))
                Text(TerminalAutomationPresentation.summary(terminalAutomationEntries, language: language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var escShortcutRow: some View {
        LabeledContent {
            Button {
                InputPermissions.openAccessibilitySettings()
            } label: {
                Text(L10n.string("Open System Settings", language: language))
            }
        } label: {
            SettingsRowLabel(
                title: "Close the Panel with Esc",
                subtitle: "Needs Accessibility access — Esc is pressed while your editor still has focus. Clicking away always closes the panel."
            )
        }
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

private var settingsDivider: some View {
    WindowDivider()
}

#if PREVIEWS && DEBUG
#Preview("Settings — not configured") {
    SettingsView(previewStore: .presentationFixture())
        .frame(width: 720, height: 520)
}
#endif
