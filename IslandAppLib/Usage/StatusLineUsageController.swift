import AppKit
import Foundation
import IslandCore
import Observation

/// What one status line's controller works with. Claude Code's and the
/// Antigravity CLI's differ only in these: the switch, the store, the
/// settings file and the provider the alerts are sent for.
@MainActor
struct StatusLineUsageDependencies {
    var defaults: UserDefaults
    var notifications: NotificationCenter
    var workspaceNotifications: NotificationCenter
    var now: () -> Date
    var sleep: (TimeInterval) async throws -> Void
    var store: StatusLineUsageStore
    var connection: () -> StatusLineCommandInstaller.State
    var install: () throws -> Void
    var uninstall: () throws -> Void
    var deliver: ([UsageAlertPolicy.Alert]) -> Void
    /// Every reading, alert or not, so a waiting alert can be brought up to date.
    var noteReading: (AgentUsageSnapshot?) -> Void = { _ in }
    var clearNotifications: () -> Void
    /// The preference that holds this status line's switch.
    var enabledKey = UsagePreferences.claudeEnabledKey

    /// Claude Code's.
    static var live: Self {
        Self(defaults: .standard, notifications: .default,
             workspaceNotifications: NSWorkspace.shared.notificationCenter,
             now: { .now },
             sleep: { seconds in try await Task.sleep(for: .seconds(seconds)) },
             store: ClaudeStatusLineUsageStore.shared,
             connection: { ClaudeStatusLineInstaller.state() },
             // The setting is worth nothing without the launcher it names.
             install: {
                 try LocalHookLauncher.ensureInstalled()
                 try ClaudeStatusLineInstaller.install()
             },
             uninstall: { try ClaudeStatusLineInstaller.uninstall() },
             deliver: { TaskNotifier.shared.deliverUsageAlerts($0) },
             noteReading: { TaskNotifier.shared.noteUsageReading($0, provider: .claudeCode) },
             clearNotifications: { TaskNotifier.shared.clearUsageNotifications(for: .claudeCode) })
    }

    /// The Antigravity CLI's.
    static var antigravityLive: Self {
        let installer = StatusLineCommandInstaller(.antigravity)
        return Self(defaults: .standard, notifications: .default,
             workspaceNotifications: NSWorkspace.shared.notificationCenter,
             now: { .now },
             sleep: { seconds in try await Task.sleep(for: .seconds(seconds)) },
             store: AntigravityStatusLineUsageStore.shared,
             connection: { installer.state() },
             // The setting is worth nothing without the launcher it names.
             // Where the CLI was never set up nothing is installed at all.
             install: {
                 guard installer.state() != .toolMissing else {
                     throw StatusLineCommandInstaller.EditError.toolMissing
                 }
                 try LocalHookLauncher.ensureInstalled()
                 try installer.install()
             },
             uninstall: { try installer.uninstall() },
             deliver: { TaskNotifier.shared.deliverUsageAlerts($0) },
             noteReading: { TaskNotifier.shared.noteUsageReading($0, provider: .antigravity) },
             clearNotifications: { TaskNotifier.shared.clearUsageNotifications(for: .antigravity) },
             enabledKey: UsagePreferences.antigravityEnabledKey)
    }
}

typealias ClaudeUsageDependencies = StatusLineUsageDependencies

/// A tool's limits, as its status line reports them: Claude Code's, and the
/// Antigravity CLI's. Opt-in and held in memory only: the tool pushes a
/// report after each response, nothing is polled, read from disk or
/// uploaded, and no credential is involved.
///
/// Turning it on makes Dev Island the tool's status line command; turning
/// it off puts the setting back. Dev Island changes that setting only when
/// the user asks: a status line that later points elsewhere is reported as
/// not connected and is never taken back on its own.
///
/// Each tool has its own controller, switch and store. One being on never
/// turns on, reads or changes anything of the other's.
@MainActor
@Observable
public final class StatusLineUsageController {
    /// Claude Code's, under the name it had when it was the only one.
    public static let shared = StatusLineUsageController(dependencies: .live)
    public static let antigravity = StatusLineUsageController(dependencies: .antigravityLive)

    public private(set) var isEnabled = false
    public private(set) var snapshot: AgentUsageSnapshot?
    /// What the tool's settings say. Read at launch and after wake while
    /// the feature is on, and whenever Settings asks; never on a timer.
    public private(set) var connection: StatusLineCommandInstaller.State = .absent
    /// The last change the user asked for could not be made.
    public private(set) var editFailed = false
    public private(set) var referenceDate: Date

    @ObservationIgnored private let dependencies: StatusLineUsageDependencies
    @ObservationIgnored private var started = false
    @ObservationIgnored private var configuration: Configuration?
    @ObservationIgnored private var policy = UsageAlertPolicy()
    @ObservationIgnored private var seenUnconfirmedChanges = 0
    @ObservationIgnored private var presentationTimer: Task<Void, Never>?
    @ObservationIgnored private var presentationTimerID: UUID?
    @ObservationIgnored private var observers: [ClaudeUsageObservationToken] = []

    private struct Configuration: Equatable {
        let enabled: Bool
        let alerts: Bool
        let threshold: Int

        init(_ defaults: UserDefaults, enabledKey: String) {
            enabled = defaults.bool(forKey: enabledKey)
            alerts = enabled && defaults.bool(forKey: UsagePreferences.alertsEnabledKey)
            threshold = UsagePreferences.normalizedThreshold(defaults.integer(forKey: UsagePreferences.alertThresholdKey))
        }
    }

    init(dependencies: StatusLineUsageDependencies) {
        self.dependencies = dependencies
        referenceDate = dependencies.now()
    }

    deinit {
        presentationTimer?.cancel()
    }

    public func start() {
        guard !started else { return }
        started = true
        UsagePreferences.registerDefaults(in: dependencies.defaults)
        observe(dependencies.notifications, name: UserDefaults.didChangeNotification,
                object: dependencies.defaults) { $0.preferencesChanged() }
        observe(dependencies.workspaceNotifications, name: NSWorkspace.willSleepNotification) { $0.quiet() }
        observe(dependencies.workspaceNotifications, name: NSWorkspace.didWakeNotification) { $0.quiet() }
        dependencies.store.setChangeHandler { [weak self] in
            Task { @MainActor [weak self] in self?.storeChanged() }
        }
        preferencesChanged()
        // The island says "waiting" or "not connected" from this, long
        // before anyone opens Settings. Nothing of the tool's is read
        // while the feature is off.
        if isEnabled { connection = dependencies.connection() }
    }

    public func stop() {
        guard started else { return }
        started = false
        dependencies.store.setChangeHandler(nil)
        dependencies.store.setEnabled(false)
        observers.removeAll()
        presentationTimer?.cancel(); presentationTimer = nil; presentationTimerID = nil
        configuration = nil
        isEnabled = false
        snapshot = nil
        policy.reset()
        dependencies.clearNotifications()
    }

    /// The Settings switch. On: put Dev Island in the tool's status line,
    /// and only then start listening. Off: stop listening at once, then put
    /// the setting back.
    public func setEnabled(_ enabled: Bool) {
        guard started else { return }
        if enabled {
            // A line edited by hand still calls Dev Island. It is left as
            // it is, and listening to it is the user's to turn on and off.
            guard edit(dependencies.install) || connection == .modified else { return }
            editFailed = false
            dependencies.defaults.set(true, forKey: dependencies.enabledKey)
        } else {
            dependencies.defaults.set(false, forKey: dependencies.enabledKey)
            edit(dependencies.uninstall)
        }
        preferencesChanged()
    }

    /// The user asked to connect again after the status line was changed.
    public func reconnect() {
        guard started, isEnabled else { return }
        edit(dependencies.install)
    }

    /// The user asked to take out a status line command left behind.
    public func removeLeftover() {
        guard started, !isEnabled else { return }
        edit(dependencies.uninstall)
    }

    /// Settings calls this when it appears or the app comes forward. A
    /// failure is about one attempt: it is forgotten when Settings is opened
    /// again, and what the file says now is shown instead.
    public func refreshConnection(forgettingFailure: Bool = false) {
        if forgettingFailure { editFailed = false }
        connection = dependencies.connection()
        refreshPresentationClock()
    }

    /// Refresh relative labels when a view opens.
    public func refreshPresentationClock() {
        referenceDate = dependencies.now()
        schedulePresentationDeadline()
    }

    @discardableResult
    private func edit(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            editFailed = false
        } catch {
            editFailed = true
        }
        connection = dependencies.connection()
        return !editFailed
    }

    private func preferencesChanged() {
        guard started else { return }
        let next = Configuration(dependencies.defaults, enabledKey: dependencies.enabledKey)
        guard next != configuration else { return }
        configuration = next
        isEnabled = next.enabled
        referenceDate = dependencies.now()
        // A changed opt-in or threshold starts a new baseline: nothing that
        // was already above the line is announced after the fact.
        policy.reset()
        dependencies.clearNotifications()
        dependencies.store.setEnabled(next.enabled)
        storeChanged()
    }

    private func storeChanged() {
        guard started else { return }
        referenceDate = dependencies.now()
        let reading = dependencies.store.reading
        snapshot = isEnabled ? reading.snapshot : nil
        // A change no new response confirmed may be old news: a session that
        // was already running when listening began reports what it learned
        // long ago. Alerts start over from it instead of announcing it.
        if reading.unconfirmedChanges != seenUnconfirmedChanges {
            seenUnconfirmedChanges = reading.unconfirmedChanges
            policy.reset()
        }
        let alerts = policy.reconcile(snapshot,
            enabled: configuration?.alerts == true,
            threshold: configuration?.threshold ?? UsagePreferences.defaultThreshold,
            now: referenceDate)
        dependencies.noteReading(snapshot)
        if !alerts.isEmpty { dependencies.deliver(alerts) }
        schedulePresentationDeadline()
    }

    /// Before sleep and after wake: the next report is a new baseline, so a
    /// Mac that slept through a limit does not announce it late.
    private func quiet() {
        guard started else { return }
        policy.reset()
        dependencies.clearNotifications()
        if isEnabled { connection = dependencies.connection() }
        refreshPresentationClock()
    }

    /// A one-shot timer for the next moment the display must change by
    /// itself: the snapshot growing old, or a window reaching its reset. It
    /// reads nothing and announces nothing.
    private func schedulePresentationDeadline() {
        presentationTimer?.cancel(); presentationTimer = nil; presentationTimerID = nil
        guard started, isEnabled, let snapshot,
              referenceDate.timeIntervalSince1970.isFinite,
              snapshot.observedAt <= referenceDate else { return }
        let expiry = snapshot.observedAt.addingTimeInterval(UsageAlertPolicy.maximumSnapshotAge + 0.001)
        let dates = [expiry] + snapshot.windows.compactMap(\.resetsAt)
        guard let deadline = dates.filter({
            $0.timeIntervalSince1970.isFinite && $0 > referenceDate
        }).min() else { return }
        let id = UUID()
        presentationTimerID = id
        let delay = deadline.timeIntervalSince(referenceDate)
        let sleep = dependencies.sleep
        presentationTimer = Task { @MainActor [weak self] in
            do { try await sleep(delay) }
            catch { return }
            guard !Task.isCancelled, let self, self.presentationTimerID == id,
                  self.started, self.isEnabled else { return }
            self.presentationTimer = nil
            self.presentationTimerID = nil
            self.referenceDate = self.dependencies.now()
            self.schedulePresentationDeadline()
        }
    }

    private func observe(_ center: NotificationCenter, name: Notification.Name,
                         object: Any? = nil, action: @escaping @MainActor (StatusLineUsageController) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        observers.append(ClaudeUsageObservationToken(center: center, token: token))
    }
}

public typealias ClaudeUsageController = StatusLineUsageController

private final class ClaudeUsageObservationToken {
    let center: NotificationCenter
    let token: NSObjectProtocol
    init(center: NotificationCenter, token: NSObjectProtocol) {
        self.center = center; self.token = token
    }
    deinit { center.removeObserver(token) }
}

/// The words around a status line's usage in Settings and the island.
enum StatusLineUsagePresentation {
    enum Action: Equatable { case reconnect, remove }

    struct Connection: Equatable {
        /// An English key for `L10n`.
        let message: String
        let action: Action?
        /// Shown in the attention colour: the feature is not doing what the
        /// switch says.
        let needsAttention: Bool
    }

    static func connection(
        tool: StatusLineCommandInstaller.Tool,
        isEnabled: Bool,
        state: StatusLineCommandInstaller.State,
        editFailed: Bool
    ) -> Connection? {
        let words = Words(tool)
        switch state {
        case .modified:
            return Connection(message: words.modified, action: nil, needsAttention: true)
        case .unreadable:
            guard isEnabled || editFailed else { return nil }
            return Connection(message: words.unreadable, action: nil, needsAttention: true)
        case .unsupported:
            guard isEnabled || editFailed else { return nil }
            return Connection(message: words.unsupported, action: nil, needsAttention: true)
        case .installed(let wrapsExisting):
            if !isEnabled {
                return Connection(message: words.leftover, action: .remove, needsAttention: true)
            }
            return Connection(message: wrapsExisting ? words.connectedWrapping : words.connectedAlone,
                              action: nil, needsAttention: false)
        case .toolMissing:
            // Said before the switch is tried too: without the tool on this
            // Mac the switch cannot do anything.
            return Connection(message: words.toolMissing, action: nil, needsAttention: isEnabled || editFailed)
        case .absent, .foreign:
            if isEnabled {
                return Connection(message: words.notConnected, action: .reconnect, needsAttention: true)
            }
            guard editFailed else { return nil }
            return Connection(message: words.editFailed, action: nil, needsAttention: true)
        }
    }

    static func actionTitle(_ action: Action) -> String {
        switch action {
        case .reconnect: return "Reconnect"
        case .remove: return "Remove"
        }
    }

    /// What to say while there are no numbers to show.
    static func emptyTitle(tool: StatusLineCommandInstaller.Tool, state: StatusLineCommandInstaller.State) -> String {
        if case .installed = state { return Words(tool).waiting }
        return Words(tool).notConnectedTitle
    }

    static func emptyDetail(tool: StatusLineCommandInstaller.Tool) -> String {
        Words(tool).emptyDetail
    }

    /// Every sentence is written out whole, an English key for `L10n`: a
    /// sentence put together from parts cannot be translated.
    private struct Words {
        let modified, unreadable, unsupported, leftover, connectedWrapping, connectedAlone: String
        let toolMissing, notConnected, editFailed, waiting, notConnectedTitle, emptyDetail: String

        init(_ tool: StatusLineCommandInstaller.Tool) {
            switch tool {
            case .claudeCode:
                modified = "Claude Code's status line mentions Dev Island but was edited by hand. Dev Island will not change it."
                unreadable = "Claude Code's settings file could not be read. Nothing was changed."
                unsupported = "Claude Code's status line is set in a way Dev Island cannot wrap. Nothing was changed."
                leftover = "Dev Island is still set as Claude Code's status line."
                connectedWrapping = "Connected. Your own Claude Code status line keeps running as before."
                connectedAlone = "Connected. Claude Code shows these limits in one line as its status line."
                // Claude Code's settings folder is made when it is missing,
                // so this is never shown.
                toolMissing = "Claude Code's settings could not be changed. Try again."
                notConnected = "Not connected. Claude Code's status line no longer points to Dev Island."
                editFailed = "Claude Code's settings could not be changed. Try again."
                waiting = "Waiting for Claude Code"
                notConnectedTitle = "Claude Code is not connected"
                emptyDetail = "Limits arrive with the next response in a Claude Code terminal session. Claude Code reports them for Pro, Max and Ultra subscriptions. Dev Island does not estimate missing limits."
            case .antigravity:
                modified = "The Antigravity CLI's status line mentions Dev Island but was edited by hand. Dev Island will not change it."
                unreadable = "The Antigravity CLI's settings file could not be read. Nothing was changed."
                unsupported = "The Antigravity CLI's status line is set in a way Dev Island cannot wrap. Nothing was changed."
                leftover = "Dev Island is still set as the Antigravity CLI's status line."
                connectedWrapping = "Connected. Your own Antigravity CLI status line keeps running as before."
                connectedAlone = "Connected. The Antigravity CLI shows these limits in a line below its own status line."
                toolMissing = "The Antigravity CLI (agy) is not set up on this Mac: its settings folder was not found. The Antigravity desktop app alone does not report limits."
                notConnected = "Not connected. The Antigravity CLI's status line no longer points to Dev Island."
                editFailed = "The Antigravity CLI's settings could not be changed. Try again."
                waiting = "Waiting for Antigravity"
                notConnectedTitle = "Antigravity is not connected"
                emptyDetail = "Limits arrive with the next response in an Antigravity CLI (agy) terminal session. The Antigravity desktop app does not report them. Dev Island does not estimate missing limits."
            }
        }
    }
}

/// The words around Claude Code usage, as they were asked for before there
/// was a second status line.
enum ClaudeUsagePresentation {
    typealias Action = StatusLineUsagePresentation.Action
    typealias Connection = StatusLineUsagePresentation.Connection

    static func connection(
        isEnabled: Bool,
        state: ClaudeStatusLineInstaller.State,
        editFailed: Bool
    ) -> Connection? {
        StatusLineUsagePresentation.connection(tool: .claudeCode, isEnabled: isEnabled, state: state,
                                               editFailed: editFailed)
    }

    static func actionTitle(_ action: Action) -> String {
        StatusLineUsagePresentation.actionTitle(action)
    }

    /// What to say while there are no numbers to show.
    static func emptyTitle(state: ClaudeStatusLineInstaller.State) -> String {
        StatusLineUsagePresentation.emptyTitle(tool: .claudeCode, state: state)
    }

    static let emptyDetail = StatusLineUsagePresentation.emptyDetail(tool: .claudeCode)
}
