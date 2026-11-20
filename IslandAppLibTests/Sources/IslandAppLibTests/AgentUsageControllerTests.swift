import AppKit
import Foundation
import XCTest
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class AgentUsageControllerTests: XCTestCase {
    func testDefaultsOffAndRepeatedStartDoesNotInstallDuplicateWork() async {
        let harness = UsageControllerHarness()
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        controller.start()
        controller.refresh()
        for _ in 0..<10 { harness.activity?() }
        await settle()

        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(controller.status, .idle)
        XCTAssertEqual(harness.readCount, 0)
        XCTAssertEqual(harness.sleepCount, 0)
        XCTAssertEqual(harness.handlerInstalls, 1)
        XCTAssertFalse(harness.defaults.bool(forKey: UsagePreferences.alertsEnabledKey))
        XCTAssertEqual(harness.defaults.integer(forKey: UsagePreferences.alertThresholdKey), 80)
        for value in [-1, 0, 79, 100, Int.max] {
            XCTAssertEqual(UsagePreferences.normalizedThreshold(value), 80)
        }
        XCTAssertEqual(UsagePreferences.allowedThresholds, [50, 80, 90])
    }

    func testActivityBurstsCoalesceToOneReadPerMinuteWithoutPolling() async {
        let harness = UsageControllerHarness(enabled: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        await waitUntil { harness.readCount == 1 }
        controller.refresh()
        controller.refresh()
        XCTAssertEqual(harness.readCount, 1, "Concurrent view refreshes share the in-flight read")
        harness.completeRead(0, with: .loaded(nil))
        await waitUntil { controller.status == .unavailable }
        for _ in 0..<25 { harness.activity?() }
        await waitUntil { harness.sleepCount == 1 }
        XCTAssertEqual(harness.delays, [60])
        harness.advance(59)
        await settle()
        XCTAssertEqual(harness.readCount, 1)
        harness.advance(1)
        await waitUntil { harness.readCount == 2 }
        harness.completeRead(1, with: .loaded(nil))
        await waitUntil { controller.status == .unavailable }
        harness.advance(600)
        await settle()
        XCTAssertEqual(harness.readCount, 2, "There is no recurring scan without another activity signal")
        XCTAssertEqual(harness.sleepCount, 1)
    }

    func testDisableAndReenableWaitsForCancellationIgnoringReadAndRejectsItsResult() async {
        let harness = UsageControllerHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        await waitUntil { harness.readCount == 1 }
        harness.setEnabled(false)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertNil(controller.snapshot)
        XCTAssertEqual(controller.status, .idle)
        harness.setEnabled(true)
        controller.refresh()
        harness.activity?()
        await settle()
        XCTAssertEqual(harness.readCount, 1, "Re-enabling must wait for the previous disk read to finish")
        XCTAssertNil(controller.snapshot)
        harness.completeRead(0, with: .loaded(harness.snapshot(percent: 95)))
        await waitUntil { harness.readCount == 2 }
        XCTAssertNil(controller.snapshot, "The invalidated read must never publish")
        XCTAssertTrue(harness.alerts.isEmpty)
        let fresh = harness.snapshot(percent: 25)
        harness.completeRead(1, with: .loaded(fresh))
        await waitUntil { controller.status == .available }
        await waitUntil { harness.readReturns == 2 }
        await settle()
        XCTAssertEqual(controller.snapshot, fresh)
        XCTAssertEqual(controller.status, .available)
        XCTAssertTrue(harness.alerts.isEmpty)
    }

    func testPreferencesChangedBeforeNotificationCannotPublishOldRead() async {
        let harness = UsageControllerHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        await waitUntil { harness.readCount == 1 }
        harness.defaults.set(false, forKey: UsagePreferences.localInsightsEnabledKey)
        harness.completeRead(0, with: .loaded(harness.snapshot(percent: 95)))
        await waitUntil { controller.status == .idle }
        XCTAssertFalse(controller.isEnabled)
        XCTAssertNil(controller.snapshot)
        XCTAssertTrue(harness.alerts.isEmpty)
        XCTAssertEqual(harness.readCount, 1)
    }

    func testSharedReadDeliversOneThresholdAlertAndTurningAlertsOffClears() async {
        let harness = UsageControllerHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        let reset = harness.now.addingTimeInterval(3_600)
        controller.start()
        await waitUntil { harness.readCount == 1 }
        harness.completeRead(0, with: .loaded(harness.snapshot(percent: 70, reset: reset)))
        await waitUntil { controller.status == .available }
        XCTAssertTrue(harness.alerts.isEmpty, "First fresh reading only establishes a baseline")
        // Every reading reaches the notifier, alert or not, so an alert
        // waiting for the person can be brought up to date.
        XCTAssertEqual(harness.readings.last??.windows.first?.usedPercent, 70)
        harness.advance(1)
        let high = harness.snapshot(percent: 85, reset: reset)
        controller.refresh()
        await waitUntil { harness.readCount == 2 }
        harness.completeRead(1, with: .loaded(high))
        await waitUntil { harness.alerts.count == 1 }
        XCTAssertEqual(harness.alerts[0].map(\.kind), [.approachingLimit])
        controller.refresh()
        await waitUntil { harness.readCount == 3 }
        harness.completeRead(2, with: .loaded(high))
        await waitUntil { controller.status == .available }
        XCTAssertEqual(harness.alerts.count, 1)
        let clears = harness.clearCount
        harness.defaults.set(false, forKey: UsagePreferences.alertsEnabledKey)
        harness.preferencesChanged()
        await waitUntil { harness.readCount == 4 }
        XCTAssertGreaterThan(harness.clearCount, clears)
        harness.advance(1)
        harness.completeRead(3, with: .loaded(harness.snapshot(percent: 100, reset: reset)))
        await waitUntil { controller.status == .available }
        XCTAssertEqual(harness.alerts.count, 1)
    }

    func testKnownResetAndExpiryOnlyAgePresentationWithoutReadingOrNotifying() async throws {
        let harness = UsageControllerHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        let initial = harness.now
        let reading = harness.snapshot(percent: 100, reset: initial.addingTimeInterval(20))
        controller.start()
        await waitUntil { harness.readCount == 1 }
        harness.completeRead(0, with: .loaded(reading))
        await waitUntil { harness.sleepCount == 1 }
        XCTAssertEqual(harness.delays[0], 20)
        harness.advance(20)
        await waitUntil { controller.referenceDate == harness.now && harness.sleepCount == 2 }
        XCTAssertEqual(controller.snapshot, reading, "A reset timestamp cannot set usage to zero")
        XCTAssertEqual(harness.readCount, 1)
        XCTAssertTrue(harness.alerts.isEmpty)
        harness.advance(881)
        await waitUntil { controller.referenceDate == harness.now }
        XCTAssertTrue(try XCTUnwrap(controller.snapshot).isStale(at: controller.referenceDate))
        XCTAssertEqual(harness.readCount, 1)
        XCTAssertTrue(harness.alerts.isEmpty)
    }

    func testSleepRejectsLateReadAndWakeStartsNewQuietBaseline() async {
        let harness = UsageControllerHarness(enabled: true, alerts: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        let reset = harness.now.addingTimeInterval(3_600)
        controller.start()
        await waitUntil { harness.readCount == 1 }
        harness.completeRead(0, with: .loaded(harness.snapshot(percent: 70, reset: reset)))
        await waitUntil { controller.status == .available }
        controller.refresh()
        await waitUntil { harness.readCount == 2 }
        harness.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        let before = controller.snapshot
        harness.advance(60)
        harness.activity?()
        harness.completeRead(1, with: .loaded(harness.snapshot(percent: 95, reset: reset)))
        await waitUntil { harness.readReturns == 2 }
        await settle()
        XCTAssertEqual(controller.snapshot, before)
        XCTAssertEqual(harness.readCount, 2)
        XCTAssertTrue(harness.alerts.isEmpty)
        harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await waitUntil { harness.readCount == 3 }
        harness.completeRead(2, with: .loaded(harness.snapshot(percent: 100, reset: reset)))
        await waitUntil { controller.status == .available }
        XCTAssertTrue(harness.alerts.isEmpty, "Wake must not replay the missed threshold crossing")
        XCTAssertEqual(controller.snapshot?.windows.first?.usedPercent, 100)
    }

    func testStopWithdrawsSourcesAndLateReadCannotRestoreState() async {
        let harness = UsageControllerHarness(enabled: true)
        let controller = harness.controller()
        defer { controller.stop(); harness.finish() }
        controller.start()
        await waitUntil { harness.readCount == 1 }
        controller.stop()
        XCTAssertNil(harness.activity)
        XCTAssertNil(controller.snapshot)
        harness.preferencesChanged()
        harness.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        controller.refresh()
        harness.completeRead(0, with: .loaded(harness.snapshot(percent: 50)))
        await waitUntil { harness.readReturns == 1 }
        await settle()
        XCTAssertEqual(harness.readCount, 1)
        XCTAssertEqual(controller.status, .idle)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertNil(controller.snapshot)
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
private final class UsageControllerHarness {
    let suite = "AgentUsageControllerTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let notifications = NotificationCenter()
    let workspace = NotificationCenter()
    var now = Date(timeIntervalSince1970: 1_000_000)
    var uptime: TimeInterval = 1_000
    var activity: (@MainActor () -> Void)?
    var handlerInstalls = 0
    var clearCount = 0
    var readReturns = 0
    var alerts: [[UsageAlertPolicy.Alert]] = []
    var readings: [AgentUsageSnapshot?] = []
    private var reads: [CheckedContinuation<AgentUsageLoadResult, Never>?] = []
    private struct Sleep {
        let deadline: TimeInterval
        let delay: TimeInterval
        var continuation: CheckedContinuation<Void, Error>?
    }
    private var sleeps: [Sleep] = []
    var readCount: Int { reads.count }
    var sleepCount: Int { sleeps.count }
    var delays: [TimeInterval] { sleeps.map(\.delay) }

    init(enabled: Bool = false, alerts: Bool = false) {
        defaults = UserDefaults(suiteName: suite)!
        defaults.set(enabled, forKey: UsagePreferences.localInsightsEnabledKey)
        defaults.set(alerts, forKey: UsagePreferences.alertsEnabledKey)
    }

    func controller() -> AgentUsageController {
        AgentUsageController(dependencies: .init(defaults: defaults, notifications: notifications,
            workspaceNotifications: workspace, now: { self.now }, uptime: { self.uptime },
            read: { await self.read() }, sleep: { try await self.sleep($0) },
            setActivityHandler: {
                self.activity = $0
                if $0 != nil { self.handlerInstalls += 1 }
            }, deliver: { self.alerts.append($0) },
            noteReading: { self.readings.append($0) },
            clearNotifications: { self.clearCount += 1 }))
    }

    private func read() async -> AgentUsageLoadResult {
        let result = await withCheckedContinuation { reads.append($0) }
        readReturns += 1
        return result
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        // Intentionally ignores cancellation: controller generation guards must
        // protect against dependencies completing after disable/stop/sleep.
        try await withCheckedThrowingContinuation {
            sleeps.append(Sleep(deadline: uptime + seconds, delay: seconds, continuation: $0))
        }
    }

    func completeRead(_ index: Int, with result: AgentUsageLoadResult) {
        guard reads.indices.contains(index), let continuation = reads[index] else {
            XCTFail("Missing pending usage read")
            return
        }
        reads[index] = nil
        continuation.resume(returning: result)
    }

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        uptime += seconds
        for index in sleeps.indices where sleeps[index].deadline <= uptime {
            let continuation = sleeps[index].continuation
            sleeps[index].continuation = nil
            continuation?.resume()
        }
    }

    func preferencesChanged() {
        notifications.post(name: UserDefaults.didChangeNotification, object: defaults)
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: UsagePreferences.localInsightsEnabledKey)
        preferencesChanged()
    }

    func snapshot(percent: Double, reset: Date? = nil) -> AgentUsageSnapshot {
        AgentUsageSnapshot(provider: .codex, observedAt: now, windows: [
            AgentUsageWindow(kind: .primary, usedPercent: percent, durationMinutes: 300,
                             resetsAt: reset ?? now.addingTimeInterval(3_600))!
        ])!
    }

    func finish() {
        for index in reads.indices {
            reads[index]?.resume(returning: .failed)
            reads[index] = nil
        }
        for index in sleeps.indices {
            sleeps[index].continuation?.resume(throwing: CancellationError())
            sleeps[index].continuation = nil
        }
        defaults.removePersistentDomain(forName: suite)
    }
}
