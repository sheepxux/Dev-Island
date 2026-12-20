import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreUsageActivityTests: XCTestCase {
    func testUsageNudgeRequiresLiveChangeAndActivePublication() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        let now = CodexRunningFixture.now
        var nudges = 0
        store.onCodexUsageActivity = { nudges += 1 }
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: now,
            isInitialSnapshot: true, restoringBefore: now)
        XCTAssertEqual(nudges, 0, "Startup creates no usage catch-up activity")
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: now,
            restoringBefore: now, forceDiscovery: false)
        XCTAssertEqual(nudges, 0, "Expiry-only work must not trigger a usage scan")
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: now,
            restoringBefore: now, forceDiscovery: true)
        XCTAssertEqual(nudges, 1)
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: now,
            restoringBefore: now, beforePublication: { store.handleSystemWillSleep() })
        XCTAssertEqual(nudges, 1, "Sleep invalidates a read that was already in flight")
        _ = await store.shutdown()
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: now, restoringBefore: now)
        XCTAssertEqual(nudges, 1, "Shutdown cannot nudge usage")
    }
}
