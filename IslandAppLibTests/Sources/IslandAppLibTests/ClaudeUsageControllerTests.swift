import AppKit
import Foundation
import XCTest
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class ClaudeUsageControllerTests: XCTestCase {
    func testItIsOffUntilAskedAndTouchesNothingOfClaudeCodes() async {
        let harness = ClaudeUsageHarness()
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        controller.start()
        harness.report(fiveHour: 95)
        await settle()

        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(harness.store.isEnabled)
        XCTAssertNil(controller.snapshot)
        XCTAssertNil(harness.store.snapshot, "a report that arrives while it is off is not kept")
        XCTAssertEqual(harness.installs, 0)
        XCTAssertEqual(harness.uninstalls, 0)
        XCTAssertEqual(harness.connectionReads, 0)
        XCTAssertTrue(harness.alerts.isEmpty)
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.claudeEnabledKey))

        // Not Dev Island's to act on while it is off or already on.
        controller.reconnect()
        XCTAssertEqual(harness.installs, 0)
    }

    func testTurningItOnInstallsFirstAndListensOnlyOnceThatWorked() async {
        let harness = ClaudeUsageHarness()
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()

        harness.installError = ClaudeStatusLineInstaller.EditError.unsupportedStatusLine
        harness.state = .unsupported
        controller.setEnabled(true)
        XCTAssertEqual(harness.installs, 1)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(harness.store.isEnabled)
        XCTAssertTrue(controller.editFailed)
        XCTAssertEqual(controller.connection, .unsupported)
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.claudeEnabledKey))

        harness.installError = nil
        harness.state = .installed(wrapsExisting: true)
        controller.setEnabled(true)
        XCTAssertEqual(harness.installs, 2)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(harness.store.isEnabled)
        XCTAssertFalse(controller.editFailed)
        XCTAssertEqual(controller.connection, .installed(wrapsExisting: true))
        XCTAssertTrue(harness.defaults.bool(forKey: UsagePreferences.claudeEnabledKey))

        harness.report(fiveHour: 42)
        await waitUntil { controller.snapshot != nil }
        XCTAssertEqual(controller.snapshot?.provider, .claudeCode)
        XCTAssertEqual(controller.snapshot?.windows.map(\.usedPercent), [42])
        XCTAssertEqual(controller.referenceDate, harness.now)
    }

    func testTurningItOffStopsListeningAtOnceEvenWhenTheSettingCannotBePutBack() async {
        let harness = ClaudeUsageHarness(enabled: true)
        harness.state = .installed(wrapsExisting: false)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        XCTAssertTrue(controller.isEnabled)
        harness.report(fiveHour: 42)
        await waitUntil { controller.snapshot != nil }

        harness.uninstallError = ClaudeStatusLineInstaller.EditError.unreadableSettings
        controller.setEnabled(false)
        XCTAssertEqual(harness.uninstalls, 1)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(harness.store.isEnabled)
        XCTAssertNil(controller.snapshot)
        XCTAssertNil(harness.store.snapshot)
        XCTAssertTrue(controller.editFailed)
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.claudeEnabledKey))
        XCTAssertEqual(ClaudeUsagePresentation.connection(
            isEnabled: controller.isEnabled, state: controller.connection, editFailed: controller.editFailed
        )?.action, .remove)

        harness.report(fiveHour: 50)
        await settle()
        XCTAssertNil(controller.snapshot)

        harness.uninstallError = nil
        harness.state = .absent
        controller.removeLeftover()
        XCTAssertEqual(harness.uninstalls, 2)
        XCTAssertFalse(controller.editFailed)
        XCTAssertEqual(controller.connection, .absent)
    }

    func testAStatusLineThatWasTakenBackIsReportedAndNeverRetakenUnasked() async {
        let harness = ClaudeUsageHarness(enabled: true)
        harness.state = .installed(wrapsExisting: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        controller.refreshConnection()
        XCTAssertEqual(controller.connection, .installed(wrapsExisting: true))

        // Another tool rewrote the setting.
        harness.state = .foreign
        controller.refreshConnection()
        harness.preferencesChanged()
        harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await settle()
        XCTAssertEqual(controller.connection, .foreign)
        XCTAssertEqual(harness.installs, 0, "only the user reconnects")
        XCTAssertEqual(ClaudeUsagePresentation.connection(
            isEnabled: true, state: .foreign, editFailed: false)?.action, .reconnect)

        harness.state = .installed(wrapsExisting: true)
        controller.reconnect()
        XCTAssertEqual(harness.installs, 1)
        XCTAssertEqual(controller.connection, .installed(wrapsExisting: true))
    }

    func testOneThresholdAlertForClaudeCodeAndNoneForWhatWasAlreadyAboveIt() async {
        let harness = ClaudeUsageHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()

        harness.report(fiveHour: 70, sevenDay: 95)
        await waitUntil { controller.snapshot != nil }
        XCTAssertTrue(harness.alerts.isEmpty, "the first reading is the baseline")

        harness.advance(30)
        harness.report(fiveHour: 85, sevenDay: 96, api: 200)
        await waitUntil { harness.alerts.count == 1 }
        let alert = harness.alerts[0]
        XCTAssertEqual(alert.map(\.provider), [.claudeCode])
        XCTAssertEqual(alert.map(\.kind), [.approachingLimit])
        XCTAssertEqual(alert.map(\.window.kind), [.primary])

        harness.advance(30)
        harness.report(fiveHour: 88, sevenDay: 96, api: 300)
        await waitUntil { controller.snapshot?.windows.first?.usedPercent == 88 }
        XCTAssertEqual(harness.alerts.count, 1)
        // A reading with no alert still reaches the notifier.
        XCTAssertEqual(harness.readings.last??.windows.first?.usedPercent, 88)

        let cleared = harness.clearCount
        harness.defaults.set(false, forKey: UsagePreferences.alertsEnabledKey)
        harness.preferencesChanged()
        XCTAssertEqual(harness.clearCount, cleared + 1)
        harness.advance(30)
        harness.report(fiveHour: 100, sevenDay: 96, api: 400)
        await waitUntil { controller.snapshot?.windows.first?.usedPercent == 100 }
        XCTAssertEqual(harness.alerts.count, 1)
    }

    /// Turning the feature on makes every open session run its status line
    /// at once, idle ones first or last as it happens. A limit crossed long
    /// before must not be announced as if it had just been crossed.
    func testSessionsAlreadyRunningWhenListeningBeginsAnnounceNothing() async {
        let harness = ClaudeUsageHarness(enabled: true, alerts: true)
        harness.defaults.set(50, forKey: UsagePreferences.alertThresholdKey)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()

        // An idle session, with what it learned an hour ago.
        harness.report(fiveHour: 41, session: "idle", api: 100)
        await waitUntil { controller.snapshot?.windows.first?.usedPercent == 41 }
        // The busy one, heard for the first time: the truth is 62.
        harness.advance(1)
        harness.report(fiveHour: 62, session: "busy", api: 9_000)
        await waitUntil { controller.snapshot?.windows.first?.usedPercent == 62 }
        await settle()
        XCTAssertTrue(harness.alerts.isEmpty, "62% was not crossed just now")

        // Its next response is news, but 50% is already behind it.
        harness.advance(30)
        harness.report(fiveHour: 63, session: "busy", api: 9_500)
        await waitUntil { controller.snapshot?.windows.first?.usedPercent == 63 }
        await settle()
        XCTAssertTrue(harness.alerts.isEmpty)

        // Reaching the limit is new, and is announced once.
        harness.advance(30)
        harness.report(fiveHour: 100, session: "busy", api: 9_900)
        await waitUntil { harness.alerts.count == 1 }
        XCTAssertEqual(harness.alerts[0].map(\.kind), [.exhausted])
    }

    func testTheIslandKnowsFromLaunchWhetherClaudeCodeIsConnected() async {
        let harness = ClaudeUsageHarness(enabled: true)
        harness.state = .installed(wrapsExisting: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        XCTAssertEqual(controller.connection, .installed(wrapsExisting: true))
        XCTAssertEqual(harness.connectionReads, 1)
        XCTAssertEqual(ClaudeUsagePresentation.emptyTitle(state: controller.connection), "Waiting for Claude Code")

        // Taken away while the Mac slept: known again on wake, not retaken.
        harness.state = .foreign
        harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await settle()
        XCTAssertEqual(controller.connection, .foreign)
        XCTAssertEqual(harness.installs, 0)
    }

    /// A line someone edited by hand still calls Dev Island. It is never
    /// rewritten, and listening to it can be turned off and on again.
    func testALineEditedByHandIsLeftAloneButCanBeListenedTo() async {
        let harness = ClaudeUsageHarness()
        harness.state = .modified
        harness.installError = ClaudeStatusLineInstaller.EditError.modifiedStatusLine
        harness.uninstallError = ClaudeStatusLineInstaller.EditError.modifiedStatusLine
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()

        controller.setEnabled(true)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(harness.store.isEnabled)
        XCTAssertFalse(controller.editFailed)
        XCTAssertNil(ClaudeUsagePresentation.connection(
            isEnabled: true, state: controller.connection, editFailed: controller.editFailed)?.action)

        controller.setEnabled(false)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(harness.store.isEnabled)
        controller.setEnabled(true)
        XCTAssertTrue(controller.isEnabled, "off is not a one-way door")
    }

    func testAFailureIsForgottenWhenSettingsIsOpenedAgain() async {
        let harness = ClaudeUsageHarness()
        harness.installError = ClaudeStatusLineInstaller.EditError.unreadableSettings
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        controller.setEnabled(true)
        XCTAssertTrue(controller.editFailed)
        controller.refreshConnection()
        XCTAssertTrue(controller.editFailed, "coming back to the app does not hide what just happened")
        controller.refreshConnection(forgettingFailure: true)
        XCTAssertFalse(controller.editFailed)
    }

    func testEachProvidersAlertsFollowItsOwnSwitch() {
        let suite = "UsagePreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(UsagePreferences.anyAlertsEnabled(in: defaults))
        XCTAssertNotEqual(UsagePreferences.enabledKey(for: .codex), UsagePreferences.enabledKey(for: .claudeCode))

        defaults.set(true, forKey: UsagePreferences.alertsEnabledKey)
        XCTAssertFalse(UsagePreferences.anyAlertsEnabled(in: defaults), "alerts need a provider that is on")

        defaults.set(true, forKey: UsagePreferences.claudeEnabledKey)
        XCTAssertTrue(UsagePreferences.alertsEnabled(for: .claudeCode, in: defaults))
        XCTAssertFalse(UsagePreferences.alertsEnabled(for: .codex, in: defaults))
        XCTAssertTrue(UsagePreferences.anyAlertsEnabled(in: defaults),
                      "macOS is asked for permission when Claude Code alone is on")

        defaults.set(false, forKey: UsagePreferences.claudeEnabledKey)
        defaults.set(true, forKey: UsagePreferences.localInsightsEnabledKey)
        XCTAssertTrue(UsagePreferences.alertsEnabled(for: .codex, in: defaults))
        XCTAssertFalse(UsagePreferences.alertsEnabled(for: .claudeCode, in: defaults))

        defaults.set(false, forKey: UsagePreferences.alertsEnabledKey)
        XCTAssertFalse(UsagePreferences.anyAlertsEnabled(in: defaults))
    }

    func testAfterSleepTheNextReportIsANewQuietBaseline() async {
        let harness = ClaudeUsageHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        harness.report(fiveHour: 70)
        await waitUntil { controller.snapshot != nil }

        harness.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        harness.advance(600)
        harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        harness.report(fiveHour: 92, api: 200)
        await waitUntil { controller.snapshot?.windows.first?.usedPercent == 92 }
        XCTAssertTrue(harness.alerts.isEmpty, "a limit crossed while asleep is not announced late")
    }

    func testTheSnapshotGrowsOldByItselfWithoutAnotherReport() async {
        let harness = ClaudeUsageHarness(enabled: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        harness.report(fiveHour: 40, resetsIn: 7_200)
        await waitUntil { controller.snapshot != nil }
        // Enabling and the report each schedule the deadline; only the last
        // timer is live, and every one of them waits for the same moment.
        await waitUntil { harness.sleepCount >= 1 }
        await settle()
        for delay in harness.delays { XCTAssertEqual(delay, 900.001, accuracy: 0.01) }

        let snapshot = controller.snapshot
        harness.advance(901)
        await waitUntil { controller.referenceDate == harness.now }
        XCTAssertEqual(controller.snapshot, snapshot)
        XCTAssertEqual(UsageSnapshotPresentation.freshness(try! XCTUnwrap(controller.snapshot),
                                                           at: controller.referenceDate), .stale)
        XCTAssertTrue(harness.alerts.isEmpty)
    }

    func testStoppingForgetsEverythingAndALateReportChangesNothing() async {
        let harness = ClaudeUsageHarness(enabled: true)
        let controller = harness.controller()
        defer { harness.finish() }
        controller.start()
        harness.report(fiveHour: 40)
        await waitUntil { controller.snapshot != nil }
        controller.stop()
        XCTAssertFalse(controller.isEnabled)
        XCTAssertNil(controller.snapshot)
        XCTAssertFalse(harness.store.isEnabled)
        harness.report(fiveHour: 60)
        await settle()
        XCTAssertNil(controller.snapshot)
        controller.setEnabled(true)
        XCTAssertEqual(harness.installs, 0, "a stopped controller edits nothing")
    }

    // MARK: - Words

    func testSettingsSaysWhatClaudeCodesSettingsHoldWheneverThatMatters() {
        typealias P = ClaudeUsagePresentation
        // Off and nothing of ours there: nothing to say.
        XCTAssertNil(P.connection(isEnabled: false, state: .absent, editFailed: false))
        XCTAssertNil(P.connection(isEnabled: false, state: .foreign, editFailed: false))
        XCTAssertNil(P.connection(isEnabled: false, state: .unsupported, editFailed: false))
        XCTAssertNil(P.connection(isEnabled: false, state: .unreadable, editFailed: false))

        let wrapping = P.connection(isEnabled: true, state: .installed(wrapsExisting: true), editFailed: false)
        XCTAssertEqual(wrapping?.needsAttention, false)
        XCTAssertNil(wrapping?.action)
        XCTAssertNotEqual(wrapping?.message,
                          P.connection(isEnabled: true, state: .installed(wrapsExisting: false), editFailed: false)?.message)

        for state in [ClaudeStatusLineInstaller.State.absent, .foreign] {
            XCTAssertEqual(P.connection(isEnabled: true, state: state, editFailed: false)?.action, .reconnect)
            XCTAssertEqual(P.connection(isEnabled: false, state: state, editFailed: true)?.needsAttention, true)
            XCTAssertNil(P.connection(isEnabled: false, state: state, editFailed: true)?.action)
        }
        for wraps in [true, false] {
            XCTAssertEqual(P.connection(isEnabled: false, state: .installed(wrapsExisting: wraps), editFailed: false)?.action,
                           .remove)
        }
        // A line edited by hand is never offered for change.
        for enabled in [true, false] {
            let modified = P.connection(isEnabled: enabled, state: .modified, editFailed: false)
            XCTAssertEqual(modified?.needsAttention, true)
            XCTAssertNil(modified?.action)
        }
        for state in [ClaudeStatusLineInstaller.State.unsupported, .unreadable] {
            XCTAssertNil(P.connection(isEnabled: false, state: state, editFailed: true)?.action)
            XCTAssertEqual(P.connection(isEnabled: false, state: state, editFailed: true)?.needsAttention, true)
            XCTAssertEqual(P.connection(isEnabled: true, state: state, editFailed: false)?.needsAttention, true)
        }
        XCTAssertNotEqual(P.emptyTitle(state: .installed(wrapsExisting: true)), P.emptyTitle(state: .foreign))
    }

    func testEveryWordShownIsTranslated() {
        typealias P = ClaudeUsagePresentation
        var keys: Set<String> = [P.emptyDetail, P.actionTitle(.reconnect), P.actionTitle(.remove),
                                 "Claude Code Usage"]
        let states: [ClaudeStatusLineInstaller.State] = [
            .absent, .foreign, .installed(wrapsExisting: true), .installed(wrapsExisting: false),
            .modified, .unsupported, .unreadable,
        ]
        for state in states {
            keys.insert(P.emptyTitle(state: state))
            for enabled in [true, false] {
                for failed in [true, false] {
                    if let message = P.connection(isEnabled: enabled, state: state, editFailed: failed)?.message {
                        keys.insert(message)
                    }
                }
            }
        }
        let window = AgentUsageWindow(kind: .primary, usedPercent: 85, durationMinutes: 300, resetsAt: .now)!
        for kind in [UsageAlertPolicy.Alert.Kind.approachingLimit, .exhausted, .resetConfirmed] {
            let alert = UsageAlertPolicy.Alert(provider: .claudeCode, kind: kind, window: window,
                                               observedAt: .now, threshold: 80)
            let english = UsageNotificationPresentation.title(for: alert, language: .english)
            XCTAssertTrue(english.contains("Claude Code"), english)
            XCTAssertNotEqual(UsageNotificationPresentation.title(for: alert, language: .simplifiedChinese), english)
            let codex = UsageAlertPolicy.Alert(kind: kind, window: window, observedAt: .now, threshold: 80)
            XCTAssertTrue(UsageNotificationPresentation.title(for: codex, language: .english).contains("Codex"))
        }
        XCTAssertGreaterThan(keys.count, 10)
        for key in keys {
            XCTAssertEqual(L10n.string(key, language: .english), key)
            XCTAssertNotEqual(L10n.string(key, language: .simplifiedChinese), key, key)
        }
        XCTAssertEqual(UsageNotificationPresentation.providerName(.claudeCode), "Claude Code")
        XCTAssertEqual(UsageNotificationPresentation.providerName(.codex), "Codex")
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Expected deterministic controller transition", file: file, line: line)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }
}

@MainActor
private final class ClaudeUsageHarness {
    let suite = "ClaudeUsageControllerTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let notifications = NotificationCenter()
    let workspace = NotificationCenter()
    let store = ClaudeStatusLineUsageStore()
    let origin = Date(timeIntervalSince1970: 1_800_000_000)
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var state: ClaudeStatusLineInstaller.State = .absent
    var installError: Error?
    var uninstallError: Error?
    var installs = 0
    var uninstalls = 0
    var connectionReads = 0
    var clearCount = 0
    var alerts: [[UsageAlertPolicy.Alert]] = []
    var readings: [AgentUsageSnapshot?] = []
    private struct Sleep {
        let deadline: Date
        let delay: TimeInterval
        var continuation: CheckedContinuation<Void, Error>?
    }
    private var sleeps: [Sleep] = []
    var sleepCount: Int { sleeps.count }
    var delays: [TimeInterval] { sleeps.map(\.delay) }

    init(enabled: Bool = false, alerts: Bool = false) {
        defaults = UserDefaults(suiteName: suite)!
        defaults.set(enabled, forKey: UsagePreferences.claudeEnabledKey)
        defaults.set(alerts, forKey: UsagePreferences.alertsEnabledKey)
    }

    func controller() -> ClaudeUsageController {
        ClaudeUsageController(dependencies: .init(
            defaults: defaults, notifications: notifications, workspaceNotifications: workspace,
            now: { self.now }, sleep: { try await self.sleep($0) }, store: store,
            connection: { self.connectionReads += 1; return self.state },
            install: { self.installs += 1; if let error = self.installError { throw error } },
            uninstall: { self.uninstalls += 1; if let error = self.uninstallError { throw error } },
            deliver: { self.alerts.append($0) }, noteReading: { self.readings.append($0) },
            clearNotifications: { self.clearCount += 1 }))
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        try await withCheckedThrowingContinuation {
            sleeps.append(Sleep(deadline: now.addingTimeInterval(seconds), delay: seconds, continuation: $0))
        }
    }

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        for index in sleeps.indices where sleeps[index].deadline <= now {
            let continuation = sleeps[index].continuation
            sleeps[index].continuation = nil
            continuation?.resume()
        }
    }

    func preferencesChanged() {
        notifications.post(name: UserDefaults.didChangeNotification, object: defaults)
    }

    /// One status line payload, as the listener would hand it over.
    func report(fiveHour: Double, sevenDay: Double? = nil, session: String = "s", api: Double = 100,
                resetsIn: TimeInterval = 3_600) {
        // The window's end does not move as the test's clock does.
        let reset = Int(origin.timeIntervalSince1970 + resetsIn)
        var limits = #""five_hour":{"used_percentage":\#(fiveHour),"resets_at":\#(reset)}"#
        if let sevenDay {
            limits += #","seven_day":{"used_percentage":\#(sevenDay),"resets_at":\#(reset + 86_400)}"#
        }
        let payload = #"{"session_id":"\#(session)","cost":{"total_api_duration_ms":\#(api)},"rate_limits":{\#(limits)}}"#
        store.accept(payload: Data(payload.utf8), now: now)
    }

    func finish() {
        for index in sleeps.indices {
            sleeps[index].continuation?.resume(throwing: CancellationError())
            sleeps[index].continuation = nil
        }
        defaults.removePersistentDomain(forName: suite)
    }
}
