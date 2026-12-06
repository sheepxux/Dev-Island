import AppKit
import Foundation
import XCTest
@testable import IslandCore
@testable import IslandAppLib

/// Antigravity's usage has the same controller as Claude Code's, with its
/// own switch, store and settings file. What the two share is covered in
/// `ClaudeUsageControllerTests`; here is what is Antigravity's own.
@MainActor
final class AntigravityUsageControllerTests: XCTestCase {
    func testItHasItsOwnSwitchAndLeavesClaudeCodesAlone() async {
        let harness = AntigravityUsageHarness()
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        harness.report(shortLeft: 0.05)
        await settle()
        XCTAssertFalse(controller.isEnabled)
        XCTAssertNil(harness.store.snapshot, "a report that arrives while it is off is not kept")
        XCTAssertEqual(harness.installs, 0)
        XCTAssertEqual(harness.connectionReads, 0)

        harness.state = .installed(wrapsExisting: false)
        controller.setEnabled(true)
        XCTAssertEqual(harness.installs, 1)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(harness.defaults.bool(forKey: UsagePreferences.antigravityEnabledKey))
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.claudeEnabledKey))
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.localInsightsEnabledKey))

        harness.report(shortLeft: 0.58)
        await waitUntil { controller.snapshot != nil }
        XCTAssertEqual(controller.snapshot?.provider, .antigravity)
        XCTAssertEqual(controller.snapshot?.windows.map(\.kind), [.primary])
        XCTAssertEqual(controller.snapshot?.windows.first?.usedPercent ?? 0, 42, accuracy: 0.000_001)

        controller.setEnabled(false)
        XCTAssertEqual(harness.uninstalls, 1)
        XCTAssertNil(controller.snapshot)
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.antigravityEnabledKey))
    }

    func testWhereTheCLIIsNotSetUpTheSwitchStaysOffAndSettingsSaysWhy() {
        typealias P = StatusLineUsagePresentation
        let harness = AntigravityUsageHarness()
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        harness.state = .toolMissing

        // Settings says so as soon as it is opened, before the switch is tried.
        controller.refreshConnection(forgettingFailure: true)
        let before = P.connection(tool: .antigravity, isEnabled: controller.isEnabled,
                                  state: controller.connection, editFailed: controller.editFailed)
        XCTAssertEqual(before?.needsAttention, false)
        XCTAssertNil(before?.action)

        harness.installError = StatusLineCommandInstaller.EditError.toolMissing
        controller.setEnabled(true)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(harness.store.isEnabled)
        XCTAssertTrue(controller.editFailed)
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.antigravityEnabledKey))
        let after = P.connection(tool: .antigravity, isEnabled: controller.isEnabled,
                                 state: controller.connection, editFailed: controller.editFailed)
        XCTAssertEqual(after?.message, before?.message)
        XCTAssertEqual(after?.needsAttention, true)
        XCTAssertNil(after?.action, "there is nothing to reconnect to")
        XCTAssertTrue(after?.message.contains("agy") == true)
    }

    func testItsAlertsFollowItsOwnSwitch() {
        let suite = "AntigravityUsagePreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = Set([AgentUsageSnapshot.Provider.codex, .claudeCode, .antigravity].map(UsagePreferences.enabledKey))
        XCTAssertEqual(keys.count, 3, "no provider's switch stands in for another's")
        XCTAssertEqual(UsagePreferences.enabledKey(for: .antigravity), "devIsland.usage.antigravityStatusLineEnabled")

        UsagePreferences.registerDefaults(in: defaults)
        XCTAssertFalse(defaults.bool(forKey: UsagePreferences.antigravityEnabledKey), "off by default")
        defaults.set(true, forKey: UsagePreferences.alertsEnabledKey)
        defaults.set(true, forKey: UsagePreferences.claudeEnabledKey)
        XCTAssertFalse(UsagePreferences.alertsEnabled(for: .antigravity, in: defaults))

        defaults.set(false, forKey: UsagePreferences.claudeEnabledKey)
        defaults.set(true, forKey: UsagePreferences.antigravityEnabledKey)
        XCTAssertTrue(UsagePreferences.alertsEnabled(for: .antigravity, in: defaults))
        XCTAssertFalse(UsagePreferences.alertsEnabled(for: .claudeCode, in: defaults))
        XCTAssertTrue(UsagePreferences.anyAlertsEnabled(in: defaults),
                      "macOS is asked for permission when Antigravity alone is on")
    }

    func testEveryWordShownIsTranslatedAndNamesTheRightTool() {
        typealias P = StatusLineUsagePresentation
        var keys: Set<String> = [P.emptyDetail(tool: .antigravity), "Antigravity Usage",
            "Makes Dev Island the status line command of the Antigravity CLI (agy), the one place Antigravity hands over its 5-hour and weekly limits. A status line you already have keeps running. Only sessions in a terminal report; the desktop app does not. Off by default and never uploaded.",
            "Codex usage updates with Codex task monitoring; use Refresh when monitoring is off. Claude Code and Antigravity usage update with each response. Sounds follow your notification preferences."]
        let states: [StatusLineCommandInstaller.State] = [
            .absent, .foreign, .installed(wrapsExisting: true), .installed(wrapsExisting: false),
            .modified, .unsupported, .unreadable, .toolMissing,
        ]
        for state in states {
            keys.insert(P.emptyTitle(tool: .antigravity, state: state))
            for enabled in [true, false] {
                for failed in [true, false] {
                    if let message = P.connection(tool: .antigravity, isEnabled: enabled, state: state,
                                                  editFailed: failed)?.message {
                        keys.insert(message)
                        XCTAssertFalse(message.contains("Claude"), message)
                    }
                }
            }
        }
        let window = AgentUsageWindow(kind: .primary, usedPercent: 85, durationMinutes: 300, resetsAt: .now)!
        for kind in [UsageAlertPolicy.Alert.Kind.approachingLimit, .exhausted, .resetConfirmed] {
            let alert = UsageAlertPolicy.Alert(provider: .antigravity, kind: kind, window: window,
                                               observedAt: .now, threshold: 80)
            let english = UsageNotificationPresentation.title(for: alert, language: .english)
            XCTAssertTrue(english.contains("Antigravity"), english)
            XCTAssertNotEqual(UsageNotificationPresentation.title(for: alert, language: .simplifiedChinese), english)
        }
        XCTAssertGreaterThan(keys.count, 12)
        for key in keys {
            XCTAssertEqual(L10n.string(key, language: .english), key)
            XCTAssertNotEqual(L10n.string(key, language: .simplifiedChinese), key, key)
        }
        XCTAssertEqual(UsageNotificationPresentation.providerName(.antigravity), "Antigravity")
        // Claude Code's settings folder is made when missing, so its words
        // for a missing tool are never a sentence of their own.
        XCTAssertEqual(P.connection(tool: .claudeCode, isEnabled: false, state: .toolMissing, editFailed: true)?.message,
                       P.connection(tool: .claudeCode, isEnabled: false, state: .absent, editFailed: true)?.message)
    }

    /// The strip shows every provider when they fit, and the list it is
    /// given has Antigravity last, after the two that were there before.
    func testTheMenuBarRowAndTheIslandReadTheThirdProviderLikeTheOthers() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let window = AgentUsageWindow(kind: .primary, usedPercent: 91, durationMinutes: 300,
                                      resetsAt: now.addingTimeInterval(3_600))!
        let snapshot = AgentUsageSnapshot(provider: .antigravity, observedAt: now, windows: [window])
        let readings = [IslandBarUsage.Reading(source: "antigravity", name: "Antigravity",
                                               snapshot: snapshot, referenceDate: now)]
        XCTAssertEqual(MenuBarUsageSettings.rowState(source: "antigravity", isEnabled: false, readings: readings,
                                                     threshold: 80), .providerOff)
        guard case .item(let item) = MenuBarUsageSettings.rowState(
            source: "antigravity", isEnabled: true, readings: readings, threshold: 80) else {
            return XCTFail("a reading with a number has an item")
        }
        XCTAssertEqual(item.source, "antigravity")
        XCTAssertEqual(item.quotas.map(\.label), ["5h"])
        XCTAssertEqual(item.quotas.map(\.percent), ["91%"])
        XCTAssertEqual(MenuBarUsage.providerKey("antigravity"), "island.appearance.menuBarUsage.antigravity")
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
private final class AntigravityUsageHarness {
    let suite = "AntigravityUsageControllerTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store = AntigravityStatusLineUsageStore()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var state: StatusLineCommandInstaller.State = .absent
    var installError: Error?
    var installs = 0
    var uninstalls = 0
    var connectionReads = 0

    init() {
        defaults = UserDefaults(suiteName: suite)!
    }

    func controller() -> StatusLineUsageController {
        StatusLineUsageController(dependencies: .init(
            defaults: defaults, notifications: NotificationCenter(), workspaceNotifications: NotificationCenter(),
            now: { self.now },
            // Nothing in these tests waits for a window to grow old.
            sleep: { _ in try await Task.sleep(for: .seconds(86_400)) },
            store: store,
            connection: { self.connectionReads += 1; return self.state },
            install: { self.installs += 1; if let error = self.installError { throw error } },
            uninstall: { self.uninstalls += 1 },
            deliver: { _ in }, noteReading: { _ in }, clearNotifications: {},
            enabledKey: UsagePreferences.antigravityEnabledKey))
    }

    /// One report of a bucket that resets within five hours. Its ID is
    /// made up: Google publishes only `gemini-weekly`.
    func report(shortLeft: Double) {
        let reset = ISO8601DateFormatter().string(from: now.addingTimeInterval(3_600))
        store.accept(payload: Data(
            #"{"session_id":"s","quota":{"made-up-short":{"remaining_fraction":\#(shortLeft),"reset_time":"\#(reset)"}}}"#.utf8),
            now: now)
    }

    func finish() {
        defaults.removePersistentDomain(forName: suite)
    }
}
