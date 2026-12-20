import AppKit
import IslandCore
import UserNotifications

private let taskNotificationSourceKey = "taskSource"
private let taskNotificationIDKey = "taskID"
private let pendingReminderNotificationKey = "pendingRequestReminder"
private let codexCompletionReminderNotificationKey = "codexCompletionReminder"
private let usageNotificationKey = "usageAlert"

enum UsageNotificationTestRouting {
    static let markerKey = "usageNotificationTest"

    static func matches(_ request: UNNotificationRequest) -> Bool {
        request.identifier.hasPrefix(UsageNotificationTestController.identifierPrefix)
            && request.content.userInfo[markerKey] as? Bool == true
    }
}

enum PendingRequestReminderNotificationCleanup {
    static func identifiers(in requests: [UNNotificationRequest]) -> [String] {
        requests.filter {
            $0.identifier.hasPrefix("pending-reminder-")
                && $0.content.userInfo[pendingReminderNotificationKey] as? Bool == true
        }.map(\.identifier)
    }
}

enum CodexCompletionReminderNotificationCleanup {
    static func identifiers(in requests: [UNNotificationRequest]) -> [String] {
        requests.filter {
            $0.identifier.hasPrefix("completion-reminder-")
                && $0.content.userInfo[codexCompletionReminderNotificationKey] as? Bool == true
        }.map(\.identifier)
    }
}

public extension Notification.Name {
    static let islandNotificationAuthorizationChanged = Notification.Name(
        "island.notificationAuthorizationChanged"
    )
    static let islandReminderAvailabilityChanged = Notification.Name(
        "island.reminderAvailabilityChanged"
    )
}

/// User-facing notification switches. Attention-required events default on;
/// completion banners default off so Dev Island stays quiet unless a task is
/// blocked or failed.
public enum TaskNotificationPreferences {
    public static let attentionRequiredKey = "island.notifications.attentionRequired"
    public static let completionsKey = "island.notifications.completions"
    public static let signalSoundsKey = "island.notifications.signalSounds"
    public static let autoExpandAttentionKey = "island.notifications.autoExpandAttention"
    /// Under the switch above: whether a question (as opposed to an
    /// approval) opens the island. On by default; Vibe Island has the same
    /// switch for keeping the island shut on questions.
    public static let autoExpandQuestionsKey = "island.notifications.autoExpandQuestions"
    /// Hold the automatic opening back while the session's own app is in
    /// front (`SmartSuppression`); on by default, as in Vibe Island.
    public static let smartSuppressionKey = "island.notifications.smartSuppression"
    public static let followUpRemindersKey = "island.notifications.followUpReminders"
    public static let followUpReminderMinutesKey = "island.notifications.followUpReminderMinutes"
    public static let codexCompletionRemindersKey = "island.notifications.codexCompletionReminders"
    public static let codexCompletionReminderMinutesKey = "island.notifications.codexCompletionReminderMinutes"
    public static let codexCompletionReminderAllowedMinutes = [1, 2, 3, 5]
    public static let codexCompletionReminderDefaultMinutes = 1

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            attentionRequiredKey: true,
            completionsKey: false,
            signalSoundsKey: true,
            autoExpandAttentionKey: true,
            autoExpandQuestionsKey: true,
            smartSuppressionKey: true,
            followUpRemindersKey: false,
            followUpReminderMinutesKey: PendingRequestReminderPolicy.defaultMinutes,
            codexCompletionRemindersKey: false,
            codexCompletionReminderMinutesKey: codexCompletionReminderDefaultMinutes,
        ])
    }
}

/// Pure transition policy, separated from UserNotifications so the product's
/// "notify only when useful" rules are easy to unit test.
enum TaskNotificationKind: Equatable {
    case waiting
    case failed
    case completed

    static func decide(
        for transition: TaskTransition,
        attentionRequired: Bool,
        completions: Bool
    ) -> Self? {
        // A newly discovered task is usually a bootstrap snapshot, not a
        // live transition. Never turn startup state into a banner storm.
        guard let oldStatus = transition.oldStatus else { return nil }

        switch transition.newStatus {
        case .waiting where attentionRequired:
            return .waiting
        // The user stopping a Codex response is not something to alert them
        // about; a genuine failure still is.
        case .failed where attentionRequired && !CodexSessionPhase.isInterruption(transition.task.currentPhase):
            return .failed
        case .completed where completions && oldStatus != .completed:
            return .completed
        default:
            return nil
        }
    }

    func title(source: String? = nil, language: DevIslandLanguage = .current) -> String {
        if source == "codex" {
            switch self {
            case .completed: return L10n.string("Response finished", language: language)
            case .failed: return L10n.string("Response interrupted", language: language)
            case .waiting: break
            }
        }
        let key: String
        switch self {
        case .waiting:   key = "Task Needs Input"
        case .failed:    key = "Task Failed"
        case .completed: key = "Task Completed"
        }
        return L10n.string(key, language: language)
    }

    var identifierComponent: String {
        switch self {
        case .waiting:   return "waiting"
        case .failed:    return "failed"
        case .completed: return "completed"
        }
    }

    /// Short, product-specific cues bundled with the app. Keeping the mapping
    /// beside the transition policy prevents a generic system sound from
    /// erasing the semantic difference between waiting, failure and completion.
    var signalSoundFileName: String {
        switch self {
        case .waiting:   return "DevIsland-Attention.wav"
        case .failed:    return "DevIsland-Failure.wav"
        case .completed: return "DevIsland-Completed.wav"
        }
    }

    fileprivate var signalPriority: Int {
        switch self {
        case .completed: return 1
        case .waiting:   return 2
        case .failed:    return 3
        }
    }

    /// Waiting and failure block progress and come to the foreground under
    /// "Expand when input is needed". A finished task opens the island
    /// under its own switch (`IslandAutomaticExpansionPolicy.reveal`).
    var shouldExpandIsland: Bool {
        switch self {
        case .waiting, .failed: return true
        case .completed: return false
        }
    }
}

/// System banners and opening the island are independent user preferences.
/// Explicit notification clicks and shortcuts do not use this automatic gate.
enum IslandAutomaticExpansionPolicy {
    static func shouldExpand(for transition: TaskTransition, enabled: Bool) -> Bool {
        guard enabled else { return false }
        return TaskNotificationKind.decide(for: transition, attentionRequired: true, completions: false)?
            .shouldExpandIsland == true
    }

    /// The phase every connector gives a session that waits for the user's
    /// words rather than for a yes or no.
    static let inputPhase = "Needs input"

    /// Whether a new request may open the island, as far as the two
    /// switches go: "Expand when input is needed", and under it the one
    /// for questions.
    static func opensForRequest(isQuestion: Bool, attention: Bool, questions: Bool) -> Bool {
        attention && (!isQuestion || questions)
    }

    /// Whether a finished task may open the island: not while anything
    /// waits on the user. Read from the sessions and requests themselves;
    /// the panel's own holds exist only while it is open.
    ///
    /// A session resting at its prompt also reads as waiting ("Needs input"
    /// with no request): Claude Code says so a minute after every turn.
    /// That is not something a result has to yield to, or one open Claude
    /// session would keep every result from opening the island.
    static func resultMayOpen(tasks: [AgentTask], pendingRequests: Int) -> Bool {
        pendingRequests == 0 && !tasks.contains { $0.status == .waiting && $0.currentPhase != inputPhase }
    }

    /// What the island opens for, and how.
    enum Reveal: Equatable {
        /// A request waits on the user: the panel opens and stays.
        case attention
        /// A failure: the full list on its row, for the reveal's dwell.
        case failure
        /// A finished task: the same, and it yields to anything else the
        /// panel is doing (`IslandCoordinator.expandBriefly`).
        case result
    }

    /// The two switches are independent: "Expand when input is needed"
    /// covers requests and failures, "Expand when a task finishes" results.
    static func reveal(for transition: TaskTransition, attention: Bool, completion: Bool,
                       questions: Bool = true) -> Reveal? {
        switch TaskNotificationKind.decide(for: transition, attentionRequired: attention,
                                           completions: completion) {
        // With questions switched off, a session that waits for an answer
        // or for the next prompt stays on the island; an approval opens it.
        // Codex's own questions (`CodexSessionPhase.questionAsked`) follow
        // the same switch.
        case .waiting where !questions && (transition.task.currentPhase == inputPhase
                                           || transition.task.currentPhase == CodexSessionPhase.questionAsked): nil
        case .waiting: .attention
        case .failed: .failure
        case .completed: .result
        case nil: nil
        }
    }

    /// Only a session that now waits on the user may focus the panel on its
    /// request; a failure opens the full list with its row highlighted.
    static func focusesAttention(for transition: TaskTransition) -> Bool {
        transition.newStatus == .waiting
    }
}

/// Prevents several agents changing state together from becoming a stack of
/// overlapping sounds. A stronger attention signal can still cut through a
/// recent completion cue, while peers inside the quiet window stay visual.
struct TaskSignalSoundGate {
    static let quietWindow: TimeInterval = 1.2

    private var lastEmission: (date: Date, priority: Int)?

    mutating func shouldEmit(
        _ kind: TaskNotificationKind,
        at date: Date,
        enabled: Bool
    ) -> Bool {
        shouldEmit(priority: kind.signalPriority, at: date, enabled: enabled)
    }

    mutating func shouldEmit(priority: Int, at date: Date, enabled: Bool) -> Bool {
        guard enabled else { return false }
        guard let lastEmission else {
            self.lastEmission = (date, priority)
            return true
        }

        let elapsed = date.timeIntervalSince(lastEmission.date)
        let quietWindowElapsed = elapsed < 0 || elapsed >= Self.quietWindow
        let deservesInterruption = priority > lastEmission.priority
        guard quietWindowElapsed || deservesInterruption else { return false }

        self.lastEmission = (date, priority)
        return true
    }
}

/// Turns `TaskStore.onTaskTransition` events into macOS notifications and
/// routes notification clicks back into the in-app task list.
@MainActor
public final class TaskNotifier: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = TaskNotifier()

    private var usageNotifications = UsageNotificationLedger()
    private var usageAlertHold = UsageAlertHold()
    private var presenceWatch: Task<Void, Never>?
    lazy var usageNotificationTest = UsageNotificationTestController(dependencies: .init(
        isAvailable: { [weak self] in self?.usageTestAvailable == true },
        authorization: {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined: return .notDetermined
            case .denied: return .denied
            case .authorized, .provisional, .ephemeral:
                return settings.alertSetting == .enabled ? .allowed : .denied
            @unknown default: return .denied
            }
        },
        post: { [weak self] identifier in
            guard let self, self.usageTestAvailable else { throw CancellationError() }
            try await self.postUsageTestNotification(identifier)
        },
        remove: { identifiers in
            guard Self.hasNotificationSupport, !identifiers.isEmpty else { return }
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    ))
    private var started = false
    private var signalSoundGate = TaskSignalSoundGate()
    /// Plays a live cue. Replaced in tests, which have no bundled sounds.
    var playCue: (TaskNotificationKind, Float) -> Bool = { TaskCuePlayer.shared.play($0, volume: $1) }
    /// The session-start cue, which no banner has.
    var playSessionStartCue: (Float) -> Bool = { TaskCuePlayer.shared.play(.sessionStart, volume: $0) }
    private var reminderPolicy = PendingRequestReminderPolicy()
    private var reminderTimerID = UUID()
    private var reminderDeadline: Date?
    private var reminderSuspended = false
    private var reminderStartup = PendingRequestReminderStartupGate()
    private var reminderCleanupDeliveredIDs: [String]?
    private var reminderCleanupPendingIDs: [String]?
    private var reminderObservers: [NSObjectProtocol] = []
    private var deliveredReminders: [String: Set<PendingRequestReminder.ID>] = [:]
    private var refreshingCompletionReminders = false
    private var completionRefreshNeeded = false
    private lazy var completionReminders = CodexCompletionReminderDelivery(dependencies: .init(
        now: { ProcessInfo.processInfo.systemUptime },
        currentConfiguration: { [weak self] in self?.currentCodexCompletionReminderConfiguration() },
        synchronizeTracking: { TaskStore.shared.codexQuestions.setCompletionReminderTrackingEnabled($0) },
        sleep: { try await Task.sleep(for: .seconds($0)) },
        candidates: { TaskStore.shared.codexQuestions.completionReminderCandidates },
        isEligible: {
            IslandCoordinator.shared.tutorialDemo == nil
                && TaskStore.shared.permitsCodexCompletionReminder(for: $0.taskIdentity, turnID: $0.turnID)
        },
        retire: { TaskStore.shared.codexQuestions.retireUnreadCompletion($0) },
        confirm: { await TaskStore.shared.codexQuestions.confirmUnreadCompletion($0) },
        claim: { TaskStore.shared.codexQuestions.claimUnreadCompletion($0) },
        isClaimCurrent: { TaskStore.shared.codexQuestions.isCompletionEmissionCurrent($0) },
        post: { [weak self] emission, completion in
            guard let self else { completion(false); return }
            self.postCodexCompletionReminder(emission, completion: completion)
        },
        remove: { identifiers in
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    ))
    public private(set) var authorizationIssue: String?
    public private(set) var followUpReminderIssue: String?

    private override init() {
        super.init()
    }

    /// Bare `swift run` executables have no app bundle identity and crash on
    /// first access to `UNUserNotificationCenter.current()`. Packaged `.app`
    /// builds have full support.
    public static var hasNotificationSupport: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    /// Attach once to the transition callback. Authorization is opt-in at a
    /// deliberate UI moment (Welcome Tour completion or a Settings toggle)
    /// so the system sheet never competes with first launch.
    public func start(requestAuthorization: Bool = false) {
        guard !started else { return }
        started = true

        TaskNotificationPreferences.registerDefaults()
        TaskCuePreferences.registerDefaults()
        TaskStore.shared.onTaskTransition = { [weak self] transition in
            self?.handle(transition)
        }
        TaskStore.shared.onCodexCompletionReminderContextChange = { [weak self] in
            self?.refreshCodexCompletionReminders()
        }
        TaskStore.shared.codexQuestions.onCompletionReminderChange = { [weak self] in
            self?.refreshCodexCompletionReminders()
        }

        guard Self.hasNotificationSupport else {
            AppLogger.notifier.info("Skipping notification setup because the host is not an app bundle")
            return
        }

        UNUserNotificationCenter.current().delegate = self
        clearPreviousUsageNotifications()
        installReminderLifecycleObservers()
        clearPreviousRemindersAndStart()
        if requestAuthorization {
            refreshAuthorizationIfNeeded()
        } else {
            refreshAuthorizationState()
        }
    }

    /// Fire-and-forget entry point used by Settings. Welcome Tour awaits the
    /// async variant after its window has fully disappeared so the system
    /// permission sheet never competes with our own transition.
    public func refreshAuthorizationIfNeeded() {
        Task { await requestAuthorizationIfNeeded() }
    }

    /// Request authorization only when at least one notification category is
    /// enabled. Returning after the system response lets callers sequence the
    /// surrounding UI without guessing how long the sheet will remain open.
    public func requestAuthorizationIfNeeded() async {
        guard Self.hasNotificationSupport else { return }
        let defaults = UserDefaults.standard
        let isEnabled = defaults.bool(forKey: TaskNotificationPreferences.attentionRequiredKey)
            || defaults.bool(forKey: TaskNotificationPreferences.completionsKey)
            || defaults.bool(forKey: TaskNotificationPreferences.followUpRemindersKey)
            || defaults.bool(forKey: TaskNotificationPreferences.codexCompletionRemindersKey)
            || UsagePreferences.anyAlertsEnabled(in: defaults)
        guard isEnabled else { return }
        await requestNotificationAuthorization()
    }

    /// Only the explicit permission button in notification diagnostics calls
    /// this. Testing never changes automatic usage-alert preferences.
    func requestUsageTestAuthorization() async {
        guard usageTestAvailable else { return }
        await requestNotificationAuthorization()
    }

    private func requestNotificationAuthorization() async {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            AppLogger.notifier.info("Notification authorization granted=\(granted)")
            publishAuthorizationIssue(
                granted ? nil : "Notifications are disabled in System Settings."
            )
        } catch {
            let nsError = error as NSError
            AppLogger.notifier.error(
                "Notification authorization failed: code=\(nsError.code)"
            )
            publishAuthorizationIssue(
                "Couldn't update notification permission. Open System Settings to review it."
            )
        }
    }

    /// Refresh the Settings warning after the user returns from System
    /// Settings. A request-time error is retained while status is still
    /// undetermined so local ad-hoc builds remain diagnosable.
    public func refreshAuthorizationState() {
        guard Self.hasNotificationSupport else { return }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                publishAuthorizationIssue(nil)
            case .denied:
                publishAuthorizationIssue("Notifications are disabled in System Settings.")
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }
    }

    /// Whether a reminder or usage banner may carry its sound: the cues are
    /// on, and these are not quiet hours.
    static func bannerSoundsEnabled(defaults: UserDefaults = .standard, now: Date = .now) -> Bool {
        defaults.bool(forKey: TaskNotificationPreferences.signalSoundsKey)
            && !QuietHours.isActive(at: now, defaults: defaults)
    }

    /// Settings owns this explicit audition, so it plays at once, whatever
    /// the gate or a quiet scene would say, at the volume a live cue has.
    @discardableResult
    public func previewSignalSound() -> Bool {
        previewSignalSound(.waiting)
    }

    @discardableResult
    func previewSignalSound(_ kind: TaskNotificationKind) -> Bool {
        let played = playCue(kind, TaskCuePreferences.volume())
        if !played { AppLogger.notifier.error("Bundled signal-sound preview is unavailable") }
        return played
    }

    /// The same audition for any cue, the session-start one included.
    @discardableResult
    func previewCue(_ cue: IslandCue) -> Bool {
        let played = TaskCuePlayer.shared.play(cue, volume: TaskCuePreferences.volume())
        if !played { AppLogger.notifier.error("Signal-sound preview is unavailable") }
        return played
    }

    private func publishAuthorizationIssue(_ issue: String?) {
        authorizationIssue = issue
        NotificationCenter.default.post(
            name: .islandNotificationAuthorizationChanged,
            object: self
        )
    }

    /// Settings and the shared island projection call this when preferences or
    /// pending identities change. The deadline itself re-reads the real store,
    /// so a delayed SwiftUI update cannot revive an answered request.
    public func refreshFollowUpReminders() {
        refreshCodexCompletionReminders()
        guard started, Self.hasNotificationSupport, reminderStartup.isReady else { return }
        let defaults = UserDefaults.standard
        let enabled = defaults.bool(forKey: TaskNotificationPreferences.followUpRemindersKey)
            && !reminderSuspended
        let now = Date.now
        let requests = PendingRequestReminderSnapshot.current(now: now).requests
        let liveIDs = enabled ? Set(requests.map(\.id)) : []
        removeObsoleteReminders(liveIDs: liveIDs)
        let due = reminderPolicy.reconcile(requests, enabled: enabled,
            minutes: defaults.integer(forKey: TaskNotificationPreferences.followUpReminderMinutesKey), now: now)
        if !due.isEmpty { postReminder(for: due) }
        scheduleReminderDeadline(reminderPolicy.nextDeadline)
    }

    /// Independent opt-in. Core is the sole once-only completion ledger;
    /// settings and native/lifecycle callbacks synchronize it immediately.
    public func refreshCodexCompletionReminders() {
        guard started else { return }
        guard !refreshingCompletionReminders else { completionRefreshNeeded = true; return }
        refreshingCompletionReminders = true
        repeat {
            completionRefreshNeeded = false
            let configuration = currentCodexCompletionReminderConfiguration()
            TaskStore.shared.codexQuestions.setCompletionReminderTrackingEnabled(configuration.enabled)
            completionReminders.refresh(enabled: configuration.enabled, minutes: configuration.minutes)
        } while completionRefreshNeeded
        refreshingCompletionReminders = false
    }

    private func currentCodexCompletionReminderConfiguration() -> CodexCompletionReminderConfiguration {
        let defaults = UserDefaults.standard
        return .init(enabled: started && Self.hasNotificationSupport && reminderStartup.isReady && !reminderSuspended
            && IslandCoordinator.shared.tutorialDemo == nil
            && defaults.bool(forKey: TaskNotificationPreferences.codexCompletionRemindersKey),
            minutes: defaults.integer(forKey: TaskNotificationPreferences.codexCompletionReminderMinutesKey))
    }

    /// Explicit settings changes, Retry, or a new App activation can retry
    /// failed setup. Ordinary task updates and timeout do not create retries.
    public func retryFollowUpReminderSetup() {
        guard started, Self.hasNotificationSupport else { return }
        if reminderStartup.isReady { refreshFollowUpReminders() }
        else { clearPreviousRemindersAndStart(retry: true) }
    }

    private func clearPreviousRemindersAndStart(retry: Bool = false) {
        guard !reminderSuspended,
              let generation = reminderStartup.begin(now: ProcessInfo.processInfo.systemUptime, retry: retry)
        else { return }
        reminderCleanupDeliveredIDs = nil
        reminderCleanupPendingIDs = nil
        publishReminderIssue(nil)
        let center = UNUserNotificationCenter.current()
        // Callback APIs let the bounded gate retire an unresponsive daemon
        // request without retaining an async task that can never finish.
        center.getDeliveredNotifications { [weak self] notifications in
            let requests = notifications.map(\.request)
            let ids = PendingRequestReminderNotificationCleanup.identifiers(in: requests)
                + CodexCompletionReminderNotificationCleanup.identifiers(in: requests)
            Task { @MainActor in self?.receiveReminderCleanup(ids, delivered: true, generation: generation) }
        }
        center.getPendingNotificationRequests { [weak self] requests in
            let ids = PendingRequestReminderNotificationCleanup.identifiers(in: requests)
                + CodexCompletionReminderNotificationCleanup.identifiers(in: requests)
            Task { @MainActor in self?.receiveReminderCleanup(ids, delivered: false, generation: generation) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PendingRequestReminderStartupGate.timeout) { [weak self] in
            guard let self, self.reminderStartup.timeOut(generation, now: ProcessInfo.processInfo.systemUptime) else { return }
            self.reminderCleanupDeliveredIDs = nil
            self.reminderCleanupPendingIDs = nil
            self.publishReminderIssue("Reminders are temporarily unavailable.")
        }
    }

    private func receiveReminderCleanup(_ ids: [String], delivered: Bool, generation: UUID) {
        guard reminderStartup.isChecking(generation) else { return }
        if delivered { reminderCleanupDeliveredIDs = ids }
        else { reminderCleanupPendingIDs = ids }
        guard let deliveredIDs = reminderCleanupDeliveredIDs, let pendingIDs = reminderCleanupPendingIDs else { return }
        let completed = reminderStartup.complete(generation, now: ProcessInfo.processInfo.systemUptime)
        reminderCleanupDeliveredIDs = nil
        reminderCleanupPendingIDs = nil
        guard completed else {
            publishReminderIssue("Reminders are temporarily unavailable.")
            return
        }
        // There is no await between the matching generation check and these
        // removals. Neither a timed-out old callback nor a repeated callback
        // can delete a reminder emitted after a later successful setup.
        let center = UNUserNotificationCenter.current()
        let oldIDs = Array(Set(deliveredIDs + pendingIDs))
        if !oldIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            center.removeDeliveredNotifications(withIdentifiers: oldIDs)
        }
        publishReminderIssue(nil)
        refreshFollowUpReminders()
    }

    private func publishReminderIssue(_ issue: String?) {
        guard followUpReminderIssue != issue else { return }
        followUpReminderIssue = issue
        NotificationCenter.default.post(name: .islandReminderAvailabilityChanged, object: self)
    }

    private func scheduleReminderDeadline(_ deadline: Date?) {
        guard deadline != reminderDeadline else { return }
        reminderDeadline = deadline
        reminderTimerID = UUID()
        guard let deadline else { return }
        let timerID = reminderTimerID
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow)) { [weak self] in
            guard let self, self.reminderTimerID == timerID else { return }
            self.reminderDeadline = nil
            self.refreshFollowUpReminders()
        }
    }

    private func installReminderLifecycleObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        reminderObservers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspendFollowUpReminders() }
            })
        reminderObservers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reminderSuspended = false
                    self?.refreshFollowUpReminders()
                }
            })
        reminderObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspendFollowUpReminders() }
            })
        reminderObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    let defaults = UserDefaults.standard
                    guard defaults.bool(forKey: TaskNotificationPreferences.followUpRemindersKey)
                        || defaults.bool(forKey: TaskNotificationPreferences.codexCompletionRemindersKey) else { return }
                    self?.retryFollowUpReminderSetup()
                }
            })
    }

    private func suspendFollowUpReminders() {
        reminderSuspended = true
        clearUsageNotifications()
        reminderPolicy.cancel()
        reminderTimerID = UUID()
        reminderDeadline = nil
        removeObsoleteReminders(liveIDs: [])
        refreshCodexCompletionReminders()
    }

    private func removeObsoleteReminders(liveIDs: Set<PendingRequestReminder.ID>) {
        let obsolete = deliveredReminders.compactMap { notificationID, requestIDs in
            requestIDs.isDisjoint(with: liveIDs) ? notificationID : nil
        }
        guard !obsolete.isEmpty else { return }
        for id in obsolete { deliveredReminders.removeValue(forKey: id) }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        center.removeDeliveredNotifications(withIdentifiers: obsolete)
    }

    private func postReminder(for requests: [PendingRequestReminder]) {
        let content = UNMutableNotificationContent()
        content.title = L10n.string("Still waiting for you")
        content.body = L10n.string("Open the island to review your pending requests.")
        content.userInfo = [pendingReminderNotificationKey: true]
        let soundsEnabled = Self.bannerSoundsEnabled()
        if signalSoundGate.shouldEmit(.waiting, at: .now, enabled: soundsEnabled) {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(
                rawValue: TaskNotificationKind.waiting.signalSoundFileName))
        }
        let notificationID = "pending-reminder-" + UUID().uuidString
        deliveredReminders[notificationID] = Set(requests.map(\.id))
        // No OS future trigger: each emission follows a current pending read.
        // A simultaneous batch produces one content-free notification.
        let request = UNNotificationRequest(identifier: notificationID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    let code = (error as NSError).code
                    AppLogger.notifier.error("Adding reminder failed: code=\(code)")
                    self.deliveredReminders.removeValue(forKey: notificationID)
                }
                // Disable/sleep/answer can race the notification daemon's add.
                // Remove after completion too, even if an earlier remove ran.
                let enabled = UserDefaults.standard.bool(forKey: TaskNotificationPreferences.followUpRemindersKey)
                    && !self.reminderSuspended
                let live = enabled ? Set(PendingRequestReminderSnapshot.current().requests.map(\.id)) : []
                let stillPending = !Set(requests.map(\.id)).isDisjoint(with: live)
                if !stillPending {
                    self.deliveredReminders.removeValue(forKey: notificationID)
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationID])
                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationID])
                }
            }
        }
    }

    private func postCodexCompletionReminder(_ emission: CodexCompletionReminderEmission,
                                            completion: @escaping @Sendable (Bool) -> Void) {
        guard currentCodexCompletionReminderConfiguration().enabled else { completion(false); return }
        let content = UNMutableNotificationContent()
        content.title = L10n.string("Codex has an unread update")
        content.body = L10n.string("A session finished. Open the island to return to Codex.")
        content.userInfo = [codexCompletionReminderNotificationKey: true]
        let sounds = Self.bannerSoundsEnabled()
        if signalSoundGate.shouldEmit(.completed, at: .now, enabled: sounds) {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(
                rawValue: TaskNotificationKind.completed.signalSoundFileName))
        }
        let request = UNNotificationRequest(identifier: emission.notificationID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLogger.notifier.error("Adding completion reminder failed: code=\((error as NSError).code)")
            }
            completion(error == nil)
        }
    }

    /// There are at most six live numeric-only emissions for each provider.
    /// Every attempt has its own ID, so clearing an old callback cannot
    /// delete a later alert. One provider's change leaves the other's alone.
    func clearUsageNotifications(for provider: AgentUsageSnapshot.Provider? = nil) {
        usageNotificationTest.invalidateIfUnavailable()
        // Waiting alerts go with the shown ones: off, a new threshold or
        // sleep starts over from a new baseline, with nothing left to replay.
        usageAlertHold.drop(provider: provider)
        if usageAlertHold.isEmpty {
            presenceWatch?.cancel()
            presenceWatch = nil
        }
        let identifiers = usageNotifications.clear(provider: provider)
        guard Self.hasNotificationSupport, !identifiers.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func clearPreviousUsageNotifications() {
        let center = UNUserNotificationCenter.current()
        Task { @MainActor [weak self] in
            let pending = await center.pendingNotificationRequests()
            let delivered = await center.deliveredNotifications()
            guard let self else { return }
            let obsolete = Set((pending + delivered.map(\.request)).filter {
                ($0.identifier.hasPrefix("usage-alert-")
                    && $0.content.userInfo[usageNotificationKey] as? Bool == true
                    && !self.usageNotifications.contains(identifier: $0.identifier))
                || (UsageNotificationTestRouting.matches($0)
                    && !self.usageNotificationTest.isCurrent(identifier: $0.identifier))
            }.map(\.identifier))
            center.removePendingNotificationRequests(withIdentifiers: Array(obsolete))
            center.removeDeliveredNotifications(withIdentifiers: Array(obsolete))
        }
    }

    private var usageTestAvailable: Bool {
        started && Self.hasNotificationSupport && !reminderSuspended
            && IslandCoordinator.shared.tutorialDemo == nil
            && ((UserDefaults.standard.bool(forKey: UsagePreferences.localInsightsEnabledKey)
                    && AgentUsageController.shared.isEnabled)
                || (UserDefaults.standard.bool(forKey: UsagePreferences.claudeEnabledKey)
                    && ClaudeUsageController.shared.isEnabled)
                || (UserDefaults.standard.bool(forKey: UsagePreferences.antigravityEnabledKey)
                    && StatusLineUsageController.antigravity.isEnabled))
    }

    private func postUsageTestNotification(_ identifier: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = L10n.string("Dev Island test notification")
        content.body = L10n.string("This is a manual notification test. Click to open Usage & Limits.")
        content.userInfo = [UsageNotificationTestRouting.markerKey: true]
        if signalSoundGate.shouldEmit(.waiting, at: .now,
            enabled: UserDefaults.standard.bool(forKey: TaskNotificationPreferences.signalSoundsKey)) {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(
                rawValue: TaskNotificationKind.waiting.signalSoundFileName))
        }
        do {
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        } catch {
            AppLogger.notifier.error("Adding test notification failed: code=\((error as NSError).code)")
            throw error
        }
    }

    /// Each provider's alerts follow that provider's own opt-in.
    private func usageAlertsEnabled(for provider: AgentUsageSnapshot.Provider) -> Bool {
        started && !reminderSuspended && Self.hasNotificationSupport
            && IslandCoordinator.shared.tutorialDemo == nil
            && UsagePreferences.alertsEnabled(for: provider)
    }

    private var usageAlertThreshold: Int {
        UsagePreferences.normalizedThreshold(
            UserDefaults.standard.integer(forKey: UsagePreferences.alertThresholdKey))
    }

    /// The provider's opt-in, the threshold the alert was raised for, and
    /// the windows the user ticked.
    private func usageAlertWanted(_ alert: UsageAlertPolicy.Alert) -> Bool {
        usageAlertsEnabled(for: alert.provider) && alert.threshold == usageAlertThreshold
            && UsageAlertSelection.allows(alert)
    }

    /// Policy owns transition deduplication; this boundary rechecks opt-in,
    /// lifecycle and freshness immediately before asking macOS to show a banner.
    func deliverUsageAlerts(_ alerts: [UsageAlertPolicy.Alert]) {
        let now = Date.now
        let showable = alerts.filter {
            usageAlertWanted($0) && UsageNotificationPresentation.isCurrent($0, at: now)
        }
        guard !showable.isEmpty else { return }
        // A banner nobody is there to see is gone by the time they are back;
        // it waits for them instead.
        if UserPresence.current().isAway {
            for alert in showable { usageAlertHold.hold(alert) }
            watchForReturn()
            return
        }
        for alert in showable { postUsageAlert(alert, at: now) }
    }

    /// Each usage reading, so a waiting alert can be shown with the newest
    /// numbers, or as soon as a fresh reading confirms it.
    func noteUsageReading(_ snapshot: AgentUsageSnapshot?, provider: AgentUsageSnapshot.Provider) {
        usageAlertHold.observe(snapshot, provider: provider)
        releaseHeldUsageAlerts()
    }

    private func releaseHeldUsageAlerts() {
        guard !usageAlertHold.isEmpty else { return }
        guard !UserPresence.current().isAway else { watchForReturn(); return }
        let now = Date.now
        // Preferences may have changed while the alerts waited.
        for alert in usageAlertHold.release(now: now) where usageAlertWanted(alert) {
            postUsageAlert(alert, at: now)
        }
    }

    /// Looks for the person's return once a second, only while an alert
    /// waits for it.
    private func watchForReturn() {
        guard presenceWatch == nil else { return }
        presenceWatch = Task { @MainActor [weak self] in
            var comeback = UserPresenceReturn()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(UserPresence.pollInterval))
                guard let self, !Task.isCancelled else { return }
                guard !self.usageAlertHold.isEmpty else { self.presenceWatch = nil; return }
                if comeback.update(away: UserPresence.current().isAway, now: .now) {
                    self.presenceWatch = nil
                    self.releaseHeldUsageAlerts()
                    return
                }
            }
        }
    }

    private func postUsageAlert(_ alert: UsageAlertPolicy.Alert, at now: Date) {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = UsageNotificationPresentation.title(for: alert, language: .current)
        content.subtitle = UsageNotificationPresentation.providerName(alert.provider)
        content.body = UsageNotificationPresentation.body(for: alert, language: .current)
        content.userInfo = [usageNotificationKey: true]
        let kind: TaskNotificationKind = alert.kind == .resetConfirmed ? .completed : .waiting
        if signalSoundGate.shouldEmit(kind, at: now, enabled: Self.bannerSoundsEnabled()) {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: kind.signalSoundFileName))
        }
        let registration = usageNotifications.begin(alert)
        let emission = registration.emission
        let identifier = emission.identifier
        if let replaced = registration.replacedIdentifier {
            center.removePendingNotificationRequests(withIdentifiers: [replaced])
            center.removeDeliveredNotifications(withIdentifiers: [replaced])
        }
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { [weak self] error in
            let errorCode = (error as NSError?)?.code
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.usageNotifications.isCurrent(emission),
                      self.usageAlertWanted(alert),
                      UsageNotificationPresentation.isCurrent(alert, at: .now) else {
                    let currentCenter = UNUserNotificationCenter.current()
                    currentCenter.removePendingNotificationRequests(withIdentifiers: [identifier])
                    currentCenter.removeDeliveredNotifications(withIdentifiers: [identifier])
                    self.usageNotifications.retire(emission)
                    return
                }
                if let errorCode {
                    self.usageNotifications.retire(emission)
                    AppLogger.notifier.error("Adding usage alert failed: code=\(errorCode)")
                }
            }
        }
    }

    private func handle(_ transition: TaskTransition) {
        CompletionReadMarks.shared.note(transition)
        let defaults = UserDefaults.standard
        // Locked or asleep with the quiet switch on: no cue, and the island
        // does not open by itself. The banner below is macOS's to show or
        // hold back.
        let quiet = QuietScenes.isActive(defaults: defaults)
        if !quiet, let reveal = IslandAutomaticExpansionPolicy.reveal(
            for: transition,
            attention: defaults.bool(forKey: TaskNotificationPreferences.autoExpandAttentionKey),
            completion: IslandBriefReveal.opensOnCompletion(in: defaults),
            questions: defaults.object(forKey: TaskNotificationPreferences.autoExpandQuestionsKey) as? Bool ?? true
        ), !SmartSuppression.suppressesAutomaticOpen(for: transition.task.identity, in: [transition.task],
                                                     occasion: reveal == .attention ? .request : .result,
                                                     defaults: defaults) {
            let coordinator = IslandCoordinator.shared
            let identity = transition.task.identity
            switch reveal {
            case .attention:
                // A session that now waits on the user may focus the panel
                // on its request, and the panel stays.
                coordinator.expandForAttention(highlighting: identity)
            // A session the user put away does not open the island for
            // how its turn ended; a request (above) brings it back.
            case .failure where !HiddenSessions.shared.isHidden(transition.task):
                // The full list on its row, for the reveal's dwell.
                coordinator.expandBriefly(highlighting: identity, dwell: IslandBriefReveal.dwell(in: defaults),
                                          yields: false)
            case .result where !HiddenSessions.shared.isHidden(transition.task)
                && IslandAutomaticExpansionPolicy.resultMayOpen(
                    tasks: TaskStore.shared.tasks, pendingRequests: TaskStore.shared.pendingActionRequests.count):
                coordinator.expandBriefly(highlighting: identity, dwell: IslandBriefReveal.dwell(in: defaults))
            case .failure, .result:
                break
            }
        }
        // The cue is the event's own, not the banner's: a task that
        // finishes is heard although its banner is off by default.
        // Quiet hours hold back sound only: the island opened above as usual.
        let silent = quiet || QuietHours.isActive(defaults: defaults)
        if let cue = TaskCuePolicy.cue(for: transition, quiet: silent, defaults: defaults),
           signalSoundGate.shouldEmit(cue, at: .now, enabled: true) {
            _ = playCue(cue, TaskCuePreferences.volume(in: defaults))
        } else if let start = TaskCuePolicy.sessionStartCue(for: transition, quiet: silent, defaults: defaults),
                  signalSoundGate.shouldEmit(priority: start.priority, at: .now, enabled: true) {
            _ = playSessionStartCue(TaskCuePreferences.volume(in: defaults))
        }
        guard let kind = TaskNotificationKind.decide(
            for: transition,
            attentionRequired: defaults.bool(forKey: TaskNotificationPreferences.attentionRequiredKey),
            completions: defaults.bool(forKey: TaskNotificationPreferences.completionsKey)
        ) else { return }

        post(kind, for: transition.task)
    }

    private func post(_ kind: TaskNotificationKind, for task: AgentTask) {
        guard Self.hasNotificationSupport else {
            AppLogger.notifier.debug(
                "Skipping \(kind.identifierComponent, privacy: .public) notification for \(task.source, privacy: .public)"
            )
            return
        }

        let content = UNMutableNotificationContent()
        content.title = kind.title(source: task.source)
        content.subtitle = sourceDisplayName(task.source)
        content.body = body(for: kind, task: task)
        // No sound on the banner: `handle` has already played this
        // event's cue, and a banner that chimed too would play it twice.
        content.userInfo = [
            taskNotificationSourceKey: task.source,
            taskNotificationIDKey: task.id,
        ]

        // Include source as well as session ID so two agents with the same ID
        // never replace or route each other's banner.
        let requestID = "task-\(kind.identifierComponent)-\(task.source):\(task.id)"
        let request = UNNotificationRequest(identifier: requestID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                let nsError = error as NSError
                AppLogger.notifier.error(
                    "Adding notification failed: code=\(nsError.code)"
                )
            }
        }
    }

    private func body(for kind: TaskNotificationKind, task: AgentTask) -> String {
        let phase = CodexSessionMonitoringPresentation.displayPhase(for: task)
        switch kind {
        case .waiting:
            return PreviewAgentActivityPresentation.text(task.waitingMessage, source: task.source) ?? phase ?? task.title
        case .failed:
            return phase ?? task.title
        case .completed:
            return task.title
        }
    }

    private func sourceDisplayName(_ source: String) -> String {
        if source == "manus" { return "Manus" }
        return LocalAgentRegistry.descriptor(for: source)?.displayName ?? source
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if UsageNotificationTestRouting.matches(notification.request) {
            let identifier = notification.request.identifier
            Task { @MainActor [weak self] in
                guard let self, self.usageNotificationTest.permitsPresentation(identifier: identifier) else {
                    completionHandler([])
                    return
                }
                let sounds = UserDefaults.standard.bool(forKey: TaskNotificationPreferences.signalSoundsKey)
                completionHandler(sounds ? [.banner, .list, .sound] : [.banner, .list])
            }
            return
        }
        if notification.request.content.userInfo[usageNotificationKey] as? Bool == true {
            let identifier = notification.request.identifier
            Task { @MainActor [weak self] in
                guard let self,
                      let provider = self.usageNotifications.provider(ofIdentifier: identifier),
                      self.usageNotifications.permitsPresentation(identifier: identifier,
                        enabled: self.usageAlertsEnabled(for: provider),
                        threshold: self.usageAlertThreshold, at: .now) else {
                    completionHandler([])
                    return
                }
                let soundEnabled = UserDefaults.standard.bool(forKey: TaskNotificationPreferences.signalSoundsKey)
                completionHandler(soundEnabled ? [.banner, .list, .sound] : [.banner, .list])
            }
            return
        }
        completionHandler([.banner, .sound])
    }

    /// Clicking a banner opens the island, scrolls the referenced task into
    /// view, and highlights it. The user can then inspect the state before a
    /// deliberate card click jumps back to the source session.
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if UsageNotificationTestRouting.matches(response.notification.request) {
            let identifier = response.notification.request.identifier
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                Task { @MainActor [weak self] in
                    self?.usageNotificationTest.recordOpened(identifier: identifier)
                    NotificationCenter.default.post(name: .islandOpenSettingsRequested,
                        object: nil, userInfo: ["showUsage": true])
                }
            }
        } else if userInfo[usageNotificationKey] as? Bool == true {
            Task { @MainActor in
                NotificationCenter.default.post(name: .islandOpenSettingsRequested,
                    object: nil, userInfo: ["showUsage": true])
            }
        } else if userInfo[pendingReminderNotificationKey] as? Bool == true
            || userInfo[codexCompletionReminderNotificationKey] as? Bool == true {
            Task { @MainActor in IslandCoordinator.shared.revealExplicitly() }
        } else if let source = userInfo[taskNotificationSourceKey] as? String,
           let id = userInfo[taskNotificationIDKey] as? String {
            let identity = TaskIdentity(source: source, id: id)
            Task { @MainActor in
                IslandCoordinator.shared.revealExplicitly(identity)
            }
        }
        completionHandler()
    }
}
