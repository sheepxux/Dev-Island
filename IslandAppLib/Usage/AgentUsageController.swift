import AppKit
import Foundation
import IslandCore
import Observation

public enum AgentUsageLoadStatus: Equatable {
    case idle, loading, available, unavailable, failed
}

enum AgentUsageLoadResult: Sendable {
    case loaded(AgentUsageSnapshot?)
    case failed
}

@MainActor
struct AgentUsageDependencies {
    var defaults: UserDefaults
    var notifications: NotificationCenter
    var workspaceNotifications: NotificationCenter
    var now: () -> Date
    var uptime: () -> TimeInterval
    var read: @Sendable () async -> AgentUsageLoadResult
    var sleep: (TimeInterval) async throws -> Void
    var setActivityHandler: ((@MainActor () -> Void)?) -> Void
    var deliver: ([UsageAlertPolicy.Alert]) -> Void
    /// Every reading, alert or not, so a waiting alert can be brought up to date.
    var noteReading: (AgentUsageSnapshot?) -> Void = { _ in }
    var clearNotifications: () -> Void

    static var live: Self {
        Self(defaults: .standard, notifications: .default,
             workspaceNotifications: NSWorkspace.shared.notificationCenter,
             now: { .now }, uptime: { ProcessInfo.processInfo.systemUptime },
             read: {
                 await Task.detached(priority: .utility) {
                     do { return AgentUsageLoadResult.loaded(try CodexLocalUsageReader().latestSnapshot()) }
                     catch { return AgentUsageLoadResult.failed }
                 }.value
             }, sleep: { seconds in
                 try await Task.sleep(for: .seconds(seconds))
             }, setActivityHandler: { TaskStore.shared.onCodexUsageActivity = $0 },
             deliver: { TaskNotifier.shared.deliverUsageAlerts($0) },
             noteReading: { TaskNotifier.shared.noteUsageReading($0, provider: .codex) },
             clearNotifications: { TaskNotifier.shared.clearUsageNotifications(for: .codex) })
    }
}

/// Shared, opt-in local usage state. File activity is coalesced to at most one
/// automatic scan per minute; clock deadlines only age the visible snapshot.
/// No background polling, credentials, content persistence or upload is added.
@MainActor
@Observable
public final class AgentUsageController {
    public static let shared = AgentUsageController(dependencies: .live)
    static let activityReadInterval: TimeInterval = 60

    public private(set) var status: AgentUsageLoadStatus = .idle
    public private(set) var snapshot: AgentUsageSnapshot?
    public private(set) var isEnabled = false
    public private(set) var referenceDate: Date

    @ObservationIgnored private let dependencies: AgentUsageDependencies
    @ObservationIgnored private var started = false
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var configuration: Configuration?
    @ObservationIgnored private var policy = UsageAlertPolicy()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var readGeneration: UUID?
    @ObservationIgnored private var pendingRefresh = false
    @ObservationIgnored private var activityTimer: Task<Void, Never>?
    @ObservationIgnored private var activityTimerID: UUID?
    @ObservationIgnored private var presentationTimer: Task<Void, Never>?
    @ObservationIgnored private var presentationTimerID: UUID?
    @ObservationIgnored private var lastReadUptime: TimeInterval?
    @ObservationIgnored private var pendingActivity = false
    @ObservationIgnored private var observers: [UsageObservationToken] = []

    private struct Configuration: Equatable {
        let enabled: Bool
        let alerts: Bool
        let threshold: Int

        init(_ defaults: UserDefaults) {
            enabled = defaults.bool(forKey: UsagePreferences.localInsightsEnabledKey)
            alerts = enabled && defaults.bool(forKey: UsagePreferences.alertsEnabledKey)
            threshold = UsagePreferences.normalizedThreshold(defaults.integer(forKey: UsagePreferences.alertThresholdKey))
        }
    }

    init(dependencies: AgentUsageDependencies) {
        self.dependencies = dependencies
        referenceDate = dependencies.now()
    }

    deinit {
        refreshTask?.cancel()
        activityTimer?.cancel()
        presentationTimer?.cancel()
    }

    public func start() {
        guard !started else { return }
        started = true
        UsagePreferences.registerDefaults(in: dependencies.defaults)
        observe(dependencies.notifications, name: UserDefaults.didChangeNotification,
                object: dependencies.defaults) { $0.preferencesChanged() }
        observe(dependencies.workspaceNotifications, name: NSWorkspace.willSleepNotification) { $0.suspend() }
        observe(dependencies.workspaceNotifications, name: NSWorkspace.didWakeNotification) { $0.resume() }
        dependencies.setActivityHandler { [weak self] in self?.activityChanged() }
        preferencesChanged()
    }

    public func stop() {
        guard started else { return }
        started = false
        dependencies.setActivityHandler(nil)
        observers.removeAll()
        invalidateWork()
        configuration = nil
        suspended = false
        isEnabled = false
        snapshot = nil
        status = .idle
        policy.reset()
        dependencies.clearNotifications()
    }

    /// Explicit refresh may read immediately; opening another view never creates
    /// another controller or independent subscription. In-flight reads coalesce.
    public func refresh() {
        guard started else { return }
        refreshPresentationClock()
        _ = synchronizePreferences()
        guard isEnabled, !suspended else { return }
        beginRead()
    }

    /// Refresh relative labels when a view opens without scanning local files.
    public func refreshPresentationClock() {
        referenceDate = dependencies.now()
        schedulePresentationDeadline()
    }

    private func preferencesChanged() {
        guard started, synchronizePreferences(), isEnabled, !suspended else { return }
        beginRead()
    }

    @discardableResult
    private func synchronizePreferences() -> Bool {
        let next = Configuration(dependencies.defaults)
        guard next != configuration else { return false }
        invalidateWork()
        configuration = next
        isEnabled = next.enabled
        referenceDate = dependencies.now()
        policy.reset()
        dependencies.clearNotifications()
        if !isEnabled {
            snapshot = nil
            status = .idle
        }
        return true
    }

    private func invalidateWork() {
        generation = UUID()
        // A local reader may ignore cancellation (the live reader is detached).
        // Keep its task as the serial gate until it actually returns. A later
        // generation can request one replacement without overlapping disk reads.
        refreshTask?.cancel()
        pendingRefresh = false
        activityTimer?.cancel(); activityTimer = nil; activityTimerID = nil
        presentationTimer?.cancel(); presentationTimer = nil; presentationTimerID = nil
        pendingActivity = false
        lastReadUptime = nil
    }

    private func beginRead() {
        guard started, isEnabled, !suspended else { return }
        if refreshTask != nil {
            if readGeneration != generation {
                pendingRefresh = true
                status = .loading
            }
            return
        }
        activityTimer?.cancel(); activityTimer = nil; activityTimerID = nil
        pendingActivity = false
        let token = generation
        readGeneration = token
        let read = dependencies.read
        lastReadUptime = dependencies.uptime()
        referenceDate = dependencies.now()
        status = .loading
        refreshTask = Task { @MainActor [weak self] in
            let result = await read()
            guard let self else { return }
            self.refreshTask = nil
            self.readGeneration = nil
            let needsReplacement = self.pendingRefresh
            self.pendingRefresh = false
            guard !Task.isCancelled, self.started, !self.suspended,
                  self.isEnabled, self.generation == token else {
                if needsReplacement { self.beginRead() }
                return
            }
            // Defaults can change before their notification reaches the main
            // queue. Never publish or notify under an obsolete preference.
            if self.synchronizePreferences() {
                if self.isEnabled { self.beginRead() }
                return
            }
            self.referenceDate = self.dependencies.now()
            switch result {
            case .loaded(let snapshot):
                self.snapshot = snapshot
                self.status = snapshot == nil ? .unavailable : .available
            case .failed:
                self.snapshot = nil
                self.status = .failed
            }
            let alerts = self.policy.reconcile(self.snapshot,
                enabled: self.configuration?.alerts == true,
                threshold: self.configuration?.threshold ?? UsagePreferences.defaultThreshold,
                now: self.referenceDate)
            self.dependencies.noteReading(self.snapshot)
            if !alerts.isEmpty { self.dependencies.deliver(alerts) }
            self.schedulePresentationDeadline()
            self.scheduleActivityRead()
        }
    }

    private func activityChanged() {
        guard started else { return }
        if synchronizePreferences() {
            if isEnabled, !suspended { beginRead() }
            return
        }
        guard isEnabled, !suspended else { return }
        pendingActivity = true
        scheduleActivityRead()
    }

    private func scheduleActivityRead() {
        guard pendingActivity, started, isEnabled, !suspended,
              activityTimer == nil else { return }
        let uptime = dependencies.uptime()
        guard uptime.isFinite else { pendingActivity = false; return }
        let elapsed = lastReadUptime.map { uptime - $0 } ?? Self.activityReadInterval
        let remaining = max(0, Self.activityReadInterval - max(0, elapsed))
        if remaining == 0 {
            // A slow reader remains serial; its completion consumes the nudge.
            if refreshTask == nil { beginRead() }
            return
        }
        let id = UUID()
        activityTimerID = id
        let sleep = dependencies.sleep
        activityTimer = Task { @MainActor [weak self] in
            do { try await sleep(remaining) }
            catch { return }
            guard !Task.isCancelled, let self, self.activityTimerID == id else { return }
            self.activityTimer = nil
            self.activityTimerID = nil
            if self.synchronizePreferences() {
                if self.started, self.isEnabled, !self.suspended { self.beginRead() }
                return
            }
            self.scheduleActivityRead()
        }
    }

    private func schedulePresentationDeadline() {
        presentationTimer?.cancel(); presentationTimer = nil; presentationTimerID = nil
        guard started, isEnabled, !suspended, let snapshot,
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
                  self.started, self.isEnabled, !self.suspended else { return }
            self.presentationTimer = nil
            self.presentationTimerID = nil
            self.referenceDate = self.dependencies.now()
            // Known one-shot boundaries only change display freshness. No read,
            // notification or inferred zero usage is produced by this deadline.
            self.schedulePresentationDeadline()
        }
    }

    private func suspend() {
        guard started else { return }
        suspended = true
        invalidateWork()
        policy.reset()
        dependencies.clearNotifications()
        referenceDate = dependencies.now()
        status = snapshot == nil ? .idle : .available
    }

    private func resume() {
        guard started else { return }
        suspended = false
        _ = synchronizePreferences()
        policy.reset()
        referenceDate = dependencies.now()
        if isEnabled { beginRead() }
    }

    private func observe(_ center: NotificationCenter, name: Notification.Name,
                         object: Any? = nil, action: @escaping @MainActor (AgentUsageController) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        observers.append(UsageObservationToken(center: center, token: token))
    }
}

private final class UsageObservationToken {
    let center: NotificationCenter
    let token: NSObjectProtocol
    init(center: NotificationCenter, token: NSObjectProtocol) {
        self.center = center; self.token = token
    }
    deinit { center.removeObserver(token) }
}
