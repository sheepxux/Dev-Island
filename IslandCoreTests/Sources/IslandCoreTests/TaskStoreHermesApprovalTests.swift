import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreHermesApprovalTests: XCTestCase {
    func testInertStoreCannotStartNativeTrafficWhenOptedInOrRefreshed() async {
        let store = TaskStore.presentationFixture()
        XCTAssertFalse(store.hermesNativeApprovalsEnabled)
        store.setHermesNativeApprovalsEnabled(true)
        store.refreshHermesNativeApprovals(waitingFor: "fixture-session")
        await Task.yield()
        XCTAssertEqual(store.hermesApprovals.connectionState, .idle)
        XCTAssertTrue(store.hermesApprovals.entries.isEmpty)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        let didOpen = await store.openHermesApproval(sessionID: "fixture-session")
        XCTAssertFalse(didOpen)
        let result = await store.shutdown()
        XCTAssertEqual(result, .completed)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        store.refreshHermesNativeApprovals()
        XCTAssertEqual(store.hermesApprovals.connectionState, .unavailable)
    }

    func testSleepAndRevocationClearApprovalStateWithoutReenablingOnWake() async {
        let store = TaskStore.presentationFixture()
        store.setHermesNativeApprovalsEnabled(true)
        store.handleSystemWillSleep()
        XCTAssertEqual(store.hermesApprovals.connectionState, .unavailable)
        store.setHermesNativeApprovalsEnabled(false)
        await store.handleSystemDidWake()
        XCTAssertFalse(store.hermesNativeApprovalsEnabled)
        XCTAssertEqual(store.hermesApprovals.connectionState, .disabled)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        _ = await store.shutdown()
    }
}
