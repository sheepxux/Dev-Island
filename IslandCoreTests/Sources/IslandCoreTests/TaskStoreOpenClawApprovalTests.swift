import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreOpenClawApprovalTests: XCTestCase {
    func testInertStoreDoesNotConnectOrNavigateEvenWhenEnabled() async {
        let store = TaskStore.presentationFixture()
        XCTAssertFalse(store.openClawNativeApprovalsEnabled)
        store.setOpenClawNativeApprovalsEnabled(true)
        store.refreshOpenClawNativeApprovals()
        await Task.yield()
        XCTAssertEqual(store.openClawApprovals.connectionState, .connecting)
        XCTAssertTrue(store.openClawApprovals.entries.isEmpty)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        let didOpenHome = await store.openOpenClawApproval(sessionKey: nil)
        let didOpenSession = await store.openOpenClawApproval(sessionKey: "agent:main:main")
        XCTAssertFalse(didOpenHome)
        XCTAssertFalse(didOpenSession)
        let result = await store.shutdown()
        XCTAssertEqual(result, .completed)
        store.refreshOpenClawNativeApprovals()
        XCTAssertEqual(store.openClawApprovals.connectionState, .unavailable)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
    }

    func testSleepThenDisableDoesNotReenableOnWake() async {
        let store = TaskStore.presentationFixture()
        store.setOpenClawNativeApprovalsEnabled(true)
        store.handleSystemWillSleep()
        XCTAssertEqual(store.openClawApprovals.connectionState, .unavailable)
        store.setOpenClawNativeApprovalsEnabled(false)
        await store.handleSystemDidWake()
        XCTAssertFalse(store.openClawNativeApprovalsEnabled)
        XCTAssertEqual(store.openClawApprovals.connectionState, .disabled)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        _ = await store.shutdown()
    }
}
