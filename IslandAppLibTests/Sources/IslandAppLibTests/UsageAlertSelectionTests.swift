import AppKit
import Foundation
import IslandCore
import SwiftUI
import XCTest
@testable import IslandAppLib

/// Contract v7.2.98: usage alerts can be kept to some windows, the way Vibe
/// Island's Usage settings offer it. A used-up window is always announced.
final class UsageAlertSelectionTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "UsageAlertSelectionTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        UsagePreferences.registerDefaults(in: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private func alert(_ kind: UsageAlertPolicy.Alert.Kind, minutes: Int) -> UsageAlertPolicy.Alert {
        let window = AgentUsageWindow(kind: minutes >= 10_080 ? .secondary : .primary, usedPercent: 85,
                                      durationMinutes: minutes, resetsAt: Date(timeIntervalSince1970: 1_800_018_000))!
        return UsageAlertPolicy.Alert(kind: kind, window: window,
                                      observedAt: Date(timeIntervalSince1970: 1_800_000_000), threshold: 80)
    }

    func testWindowsAreGroupedAtSevenDays() {
        XCTAssertEqual(UsageAlertSelection.WindowGroup(durationMinutes: 300), .short)
        XCTAssertEqual(UsageAlertSelection.WindowGroup(durationMinutes: 1_440), .short)
        XCTAssertEqual(UsageAlertSelection.WindowGroup(durationMinutes: 10_079), .short)
        XCTAssertEqual(UsageAlertSelection.WindowGroup(durationMinutes: 10_080), .long)
        XCTAssertEqual(UsageAlertSelection.WindowGroup(durationMinutes: 43_200), .long)
    }

    func testEverythingIsAnnouncedUntilABoxIsCleared() {
        for kind in [UsageAlertPolicy.Alert.Kind.approachingLimit, .exhausted, .resetConfirmed] {
            for minutes in [300, 10_080] {
                XCTAssertTrue(UsageAlertSelection.allows(alert(kind, minutes: minutes), in: defaults),
                              "\(kind) for \(minutes) minutes")
            }
        }
    }

    func testTheThresholdAlertFollowsItsWindowsBox() {
        defaults.set(false, forKey: UsagePreferences.alertShortWindowsKey)
        XCTAssertFalse(UsageAlertSelection.allows(alert(.approachingLimit, minutes: 300), in: defaults))
        XCTAssertTrue(UsageAlertSelection.allows(alert(.approachingLimit, minutes: 10_080), in: defaults))

        defaults.set(true, forKey: UsagePreferences.alertShortWindowsKey)
        defaults.set(false, forKey: UsagePreferences.alertLongWindowsKey)
        XCTAssertTrue(UsageAlertSelection.allows(alert(.approachingLimit, minutes: 300), in: defaults))
        XCTAssertFalse(UsageAlertSelection.allows(alert(.approachingLimit, minutes: 10_080), in: defaults))
        // The threshold's boxes say nothing about a window that starts over.
        XCTAssertTrue(UsageAlertSelection.allows(alert(.resetConfirmed, minutes: 10_080), in: defaults))
    }

    func testAUsedUpWindowIsAlwaysAnnounced() {
        for key in [UsagePreferences.alertShortWindowsKey, UsagePreferences.alertLongWindowsKey,
                    UsagePreferences.resetAlertsEnabledKey, UsagePreferences.resetAlertShortWindowsKey,
                    UsagePreferences.resetAlertLongWindowsKey] {
            defaults.set(false, forKey: key)
        }
        XCTAssertTrue(UsageAlertSelection.allows(alert(.exhausted, minutes: 300), in: defaults))
        XCTAssertTrue(UsageAlertSelection.allows(alert(.exhausted, minutes: 10_080), in: defaults))
        XCTAssertFalse(UsageAlertSelection.allows(alert(.approachingLimit, minutes: 300), in: defaults))
        XCTAssertFalse(UsageAlertSelection.allows(alert(.resetConfirmed, minutes: 300), in: defaults))
    }

    func testTheNewWindowAlertHasItsOwnSwitchAndBoxes() {
        defaults.set(false, forKey: UsagePreferences.resetAlertLongWindowsKey)
        XCTAssertTrue(UsageAlertSelection.allows(alert(.resetConfirmed, minutes: 300), in: defaults))
        XCTAssertFalse(UsageAlertSelection.allows(alert(.resetConfirmed, minutes: 10_080), in: defaults))
        XCTAssertTrue(UsageAlertSelection.allows(alert(.approachingLimit, minutes: 10_080), in: defaults))

        defaults.set(true, forKey: UsagePreferences.resetAlertLongWindowsKey)
        defaults.set(false, forKey: UsagePreferences.resetAlertsEnabledKey)
        XCTAssertFalse(UsageAlertSelection.allows(alert(.resetConfirmed, minutes: 300), in: defaults))
        XCTAssertFalse(UsageAlertSelection.allows(alert(.resetConfirmed, minutes: 10_080), in: defaults))
    }

    /// The boxes only choose among alerts the policy already raised: every
    /// place a usage alert is shown asks the same question.
    func testEveryDeliveryPathAsksTheSelection() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "IslandAppLib/Notifications/TaskNotifier.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("UsageAlertSelection.allows(alert)"))
        XCTAssertEqual(source.components(separatedBy: "usageAlertWanted(").count - 1, 4,
                       "the helper, delivery, release after an absence, and the recheck once macOS answers")
    }

    /// Opt-in: the Usage pane with alerts on, written to
    /// `DEV_ISLAND_USAGE_PANE_PATH`. The switches come from a store of the
    /// test's own; nothing is read from or written to the app's settings.
    @MainActor
    func testWriteTheUsagePaneWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_USAGE_PANE_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_USAGE_PANE_PATH to write the pane.")
        }
        defaults.set(true, forKey: UsagePreferences.localInsightsEnabledKey)
        defaults.set(true, forKey: UsagePreferences.alertsEnabledKey)
        let size = NSSize(width: 720, height: 900)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
            SettingsView(previewStore: TaskStore.presentationFixture(), initialPane: .usage)
                .frame(width: size.width, height: size.height)
                .defaultAppStorage(self.defaults)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
