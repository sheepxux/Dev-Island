import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexChecklistConfigurationStoreTests: XCTestCase {
    func testTrueRecapOffOnAtPublicationBoundaryRejectsTheOldOwner() async throws {
        let fixture = try CodexChecklistConfigurationFile(base: recentBase)
        defer { fixture.remove() }
        try fixture.appendStart()
        let store = TaskStore.codexSessionMonitorFixture()
        let monitor = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(0))
        _ = await store.pollCodexSessionMonitorForTesting(monitor,
            now: fixture.date(2), isInitialSnapshot: true, restoringBefore: fixture.date(0))
        try fixture.append(fixture.final(at: 3, text: "REVOKED_RECAP_PERIOD"))
        let configuration = store.codexTaskChecklistConfiguration
        var boundaryReached = false

        let published = await store.pollCodexSessionMonitorForTesting(monitor,
            now: fixture.date(4), restoringBefore: fixture.date(0), beforePublication: {
                boundaryReached = true
                store.setCodexCompletionRecapsEnabled(false)
                store.setCodexCompletionRecapsEnabled(true)
            })

        XCTAssertTrue(boundaryReached)
        XCTAssertFalse(published, "A true recap preference boundary must revoke the old lifecycle owner even after off→on")
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        XCTAssertEqual(store.tasks.first?.status, .running,
                       "The old owner's entire result, not just its final text, must be rejected")
        XCTAssertEqual(store.codexTaskChecklistConfiguration, configuration,
                       "Recap lifecycle must not reset independent checklist configuration")
        let consumed = await monitor.poll(now: fixture.date(5))
        XCTAssertNil(consumed.first?.completionRecap)
        _ = await store.shutdown()
    }

    func testChecklistChangeAtRealPollPublicationBoundaryDropsOnlyPlanAndKeepsOneTimeFinal() async throws {
        for reenableBeforePublication in [false, true] {
            let fixture = try CodexChecklistConfigurationFile(base: recentBase)
            defer { fixture.remove() }
            try fixture.appendStart()
            try fixture.appendPlan(call: "initial", at: 2, text: "Initial confirmed steps")
            let store = TaskStore.codexSessionMonitorFixture()
            let monitor = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(0))
            let initialPublished = await store.pollCodexSessionMonitorForTesting(monitor,
                now: fixture.date(4), isInitialSnapshot: true, restoringBefore: fixture.date(0))
            XCTAssertTrue(initialPublished)
            XCTAssertEqual(store.codexTaskChecklists.count, 1)
            let beforeRevision = store.codexTaskChecklistConfiguration.revision
            try fixture.appendPlan(call: "about-to-complete", at: 5, text: "STALE_REVISION_STEPS")
            try fixture.append(fixture.final(at: 7, text: "ONE_TIME_FINAL_SURVIVES_SETTING_CHANGE"))
            var publicationBoundaryReached = false

            // The real monitor has read and consumed the final before this
            // hook runs. A whole-snapshot rejection cannot recover it later.
            let published = await store.pollCodexSessionMonitorForTesting(monitor,
                now: fixture.date(8), restoringBefore: fixture.date(0), beforePublication: {
                    publicationBoundaryReached = true
                    store.setCodexTaskChecklistsEnabled(false, now: fixture.date(8))
                    XCTAssertTrue(store.codexTaskChecklists.isEmpty, "Disabling clears the visible body synchronously")
                    if reenableBeforePublication {
                        store.setCodexTaskChecklistsEnabled(true, now: fixture.date(9))
                    }
                })

            XCTAssertTrue(publicationBoundaryReached)
            XCTAssertTrue(published, "Checklist configuration cannot revoke the monitor owner or its metadata")
            XCTAssertEqual(store.codexTaskChecklistConfiguration.revision,
                           beforeRevision + (reenableBeforePublication ? 2 : 1))
            XCTAssertTrue(store.codexTaskChecklists.isEmpty,
                          "Even off→on ending at the original Boolean must withhold the old revision's steps")
            XCTAssertEqual(store.tasks.first?.status, .completed)
            let recap = try XCTUnwrap(store.codexCompletionRecaps.values.first)
            XCTAssertEqual(recap.markdown, "ONE_TIME_FINAL_SURVIVES_SETTING_CHANGE")
            XCTAssertEqual(recap.completedAt, fixture.date(7))

            let nextPublished = await store.pollCodexSessionMonitorForTesting(monitor,
                now: fixture.date(10), restoringBefore: fixture.date(0))
            XCTAssertTrue(nextPublished)
            XCTAssertEqual(store.codexCompletionRecaps[recap.taskIdentity], recap,
                           "The unchanged read preserves the original body and expiry without renewing it")
            XCTAssertTrue(store.codexTaskChecklists.isEmpty)
            let repeated = await monitor.poll(now: fixture.date(11))
            XCTAssertNil(repeated.first?.completionRecap, "The proof must come from the once-only production transfer")
            _ = await store.shutdown()
        }
    }

    func testAlreadyProvenPreviewSurvivesChecklistChangesWhenStartAndFinalAreOutsideTail() async throws {
        let fixture = try CodexChecklistConfigurationFile(base: recentBase)
        defer { fixture.remove() }
        try fixture.appendStart()
        var limits = CodexSessionLogMonitor.Limits()
        limits.tailBytes = 1_536
        let store = TaskStore.codexSessionMonitorFixture()
        let monitor = CodexSessionLogMonitor(root: fixture.root, limits: limits,
                                             completionRecapsEnabledSince: fixture.date(0))
        _ = await store.pollCodexSessionMonitorForTesting(monitor,
            now: fixture.date(2), isInitialSnapshot: true, restoringBefore: fixture.date(0))
        try fixture.append(fixture.final(at: 3, text: "PREVIOUSLY_PROVEN_PREVIEW"))
        _ = await store.pollCodexSessionMonitorForTesting(monitor,
            now: fixture.date(4), restoringBefore: fixture.date(0))
        let recap = try XCTUnwrap(store.codexCompletionRecaps.values.first)
        for offset in 5...12 {
            try fixture.append(fixture.record("event_msg", at: Double(offset),
                ["type": "token_count", "padding": String(repeating: "x", count: 450)]))
            _ = await store.pollCodexSessionMonitorForTesting(monitor,
                now: fixture.date(Double(offset)), restoringBefore: fixture.date(0))
        }
        let tail = String(decoding: try Data(contentsOf: fixture.file).suffix(limits.tailBytes), as: UTF8.self)
        XCTAssertFalse(tail.contains("task_started"))
        XCTAssertFalse(tail.contains("PREVIOUSLY_PROVEN_PREVIEW"))

        store.setCodexTaskChecklistsEnabled(false, now: fixture.date(13))
        store.setCodexTaskChecklistsEnabled(true, now: fixture.date(14))
        _ = await store.pollCodexSessionMonitorForTesting(monitor,
            now: fixture.date(15), restoringBefore: fixture.date(0))
        XCTAssertEqual(store.codexCompletionRecaps[recap.taskIdentity], recap)
        XCTAssertEqual(store.codexCompletionRecaps[recap.taskIdentity]?.expiresAt, fixture.date(303))
        XCTAssertEqual(store.tasks.first?.status, .completed)

        store.refreshCodexCompletionRecaps(now: recap.expiresAt)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        _ = await store.pollCodexSessionMonitorForTesting(monitor,
            now: fixture.date(16), restoringBefore: fixture.date(0))
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty, "An unchanged parser cannot reconstruct an expired preview")
        _ = await store.shutdown()
    }

    func testRecapPreferenceBoundaryKeepsChecklistCutoffButRequiresANewEligibleRecapStart() async throws {
        let fixture = try CodexChecklistConfigurationFile(base: recentBase)
        defer { fixture.remove() }
        try fixture.appendStart()
        try fixture.appendPlan(call: "startup", at: 2, text: "Startup plan")
        let store = TaskStore.codexSessionMonitorFixture()
        let original = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(0))
        _ = await store.pollCodexSessionMonitorForTesting(original,
            now: fixture.date(4), isInitialSnapshot: true, restoringBefore: fixture.date(0))
        store.setCodexTaskChecklistsEnabled(false, now: fixture.date(5))
        store.setCodexTaskChecklistsEnabled(true, now: fixture.date(6))
        let checklistConfiguration = store.codexTaskChecklistConfiguration
        store.setCodexCompletionRecapsEnabled(false)
        store.setCodexCompletionRecapsEnabled(true)
        XCTAssertEqual(store.codexTaskChecklistConfiguration, checklistConfiguration)
        XCTAssertEqual(checklistConfiguration.earliestPlanCallAt, fixture.date(6))

        // Real recap reconfiguration owns a fresh monitor/cutoff. The inert
        // fixture drives that same read/publication path without a real watcher.
        let replacement = CodexSessionLogMonitor(root: fixture.root, completionRecapsEnabledSince: fixture.date(7))
        _ = await store.pollCodexSessionMonitorForTesting(replacement,
            now: fixture.date(8), isInitialSnapshot: true, restoringBefore: fixture.date(7))
        XCTAssertTrue(store.codexTaskChecklists.isEmpty, "The same-app replacement must receive the retained plan-call floor")
        try fixture.append(fixture.final(at: 9, text: "BEFORE_NEW_RECAP_OPT_IN"))
        _ = await store.pollCodexSessionMonitorForTesting(replacement,
            now: fixture.date(10), restoringBefore: fixture.date(7))
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty,
                      "A preserved checklist preference cannot revive an older recap start witness")

        try fixture.append(fixture.start(at: 11, turn: "turn-2"))
        try fixture.appendPlan(call: "new-period", at: 12, text: "New current plan", turn: "turn-2")
        try fixture.append(fixture.final(at: 14, text: "NEW_RECAP_PERIOD", turn: "turn-2"))
        _ = await store.pollCodexSessionMonitorForTesting(replacement,
            now: fixture.date(15), restoringBefore: fixture.date(7))
        XCTAssertEqual(store.codexTaskChecklists.values.first?.steps.first?.text, "New current plan")
        XCTAssertEqual(store.codexCompletionRecaps.values.first?.markdown, "NEW_RECAP_PERIOD")
        _ = await store.shutdown()
    }

    // Store expiry intentionally uses the real clock. Source records remain
    // deterministic whole-second instants safely inside its retention window.
    private var recentBase: Date {
        Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down) - 90)
    }
}
