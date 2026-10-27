import XCTest
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class OpenClawRestartSessionStateTests: XCTestCase {
    func testRestoredAcceptedAndUnknownRemainDifferentWithoutCreatingActivity() throws {
        for outcome in [OpenClawRestartReceipt.Outcome.accepted, .unknown] {
            let session = OpenClawRestartSessionState()
            let refresh = try XCTUnwrap(session.beginReceiptRefresh())
            let receipt = fixtureReceipt(outcome)
            session.restoreReceipt(receipt, for: refresh, hasCurrentPluginActivity: false)
            XCTAssertTrue(session.hasPendingRequest)
            XCTAssertEqual(session.requestID, receipt.requestID)
            XCTAssertEqual(session.result, outcome == .accepted ? .requestAccepted : .timedOut)
            XCTAssertEqual(OpenClawRestartPresentation.requestWasAccepted(session.result!), outcome == .accepted)
        }
    }

    func testActivityClearsMemoryButOnlyConfigurationChangeInvalidatesReceipt() throws {
        var invalidations = 0
        let session = OpenClawRestartSessionState(invalidateReceipt: { invalidations += 1 })
        let refresh = try XCTUnwrap(session.beginReceiptRefresh())
        session.restoreReceipt(fixtureReceipt(.accepted), for: refresh, hasCurrentPluginActivity: false)
        session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: true)
        XCTAssertFalse(session.hasPendingRequest)
        XCTAssertEqual(invalidations, 0)
        let later = try XCTUnwrap(session.beginReceiptRefresh())
        session.restoreReceipt(fixtureReceipt(.accepted), for: later, hasCurrentPluginActivity: true)
        XCTAssertFalse(session.hasPendingRequest, "A current activity receipt takes precedence over recovery")
        session.configurationChanged()
        XCTAssertEqual(invalidations, 1)
    }

    func testOldReceiptScanCannotOverrideNewRequestOrConfigurationChange() throws {
        let session = OpenClawRestartSessionState()
        let refresh = try XCTUnwrap(session.beginReceiptRefresh())
        let id = UUID()
        XCTAssertTrue(session.begin(id: id, hasCurrentPluginActivityAfterReset: false))
        session.restoreReceipt(fixtureReceipt(.accepted), for: refresh, hasCurrentPluginActivity: false)
        XCTAssertEqual(session.requestID, id)
        XCTAssertTrue(session.isRequesting)
        session.finish(id: id, result: .timedOut, hasCurrentPluginActivityAfterReset: false)
        let old = try XCTUnwrap(session.beginReceiptRefresh())
        session.configurationChanged()
        session.restoreReceipt(fixtureReceipt(.accepted), for: old, hasCurrentPluginActivity: false)
        XCTAssertFalse(session.hasPendingRequest)
    }

    private func fixtureReceipt(_ outcome: OpenClawRestartReceipt.Outcome) -> OpenClawRestartReceipt {
        .init(requestID: UUID(), requestedAt: .now, outcome: outcome,
              installation: .init(profileHash: String(repeating: "a", count: 64),
                                  configurationHash: String(repeating: "b", count: 64),
                                  packHash: String(repeating: "c", count: 64)))
    }

    func testConfigurationRefreshKeepsFailureExplanationInEitherCompletionOrder() {
        for refreshFirst in [true, false] {
            let session = OpenClawRestartSessionState()
            let check = UUID()
            XCTAssertTrue(session.beginConnectionCheck(id: check))
            if refreshFirst { session.connectionSetupUnavailable() }
            session.finishConnectionCheck(id: check, result: .reachable)
            if !refreshFirst { session.connectionSetupUnavailable() }
            XCTAssertEqual(session.connectionCheckResult, .installationUnavailable)
            XCTAssertFalse(session.isCheckingConnection)
            session.finishConnectionCheck(id: check, result: .reachable)
            XCTAssertEqual(session.connectionCheckResult, .installationUnavailable)
            XCTAssertTrue(session.beginConnectionCheck(id: UUID()))
        }
    }

    func testConnectionCheckCannotResolveUncertainRestartOrCreateActivity() {
        let session = OpenClawRestartSessionState()
        let restart = UUID(), check = UUID()
        XCTAssertTrue(session.begin(id: restart, hasCurrentPluginActivityAfterReset: false))
        XCTAssertFalse(session.beginConnectionCheck(id: check))
        session.finish(id: restart, result: .timedOut, hasCurrentPluginActivityAfterReset: false)
        XCTAssertTrue(session.beginConnectionCheck(id: check))
        XCTAssertFalse(session.beginConnectionCheck(id: UUID()))
        session.finishConnectionCheck(id: check, result: .reachable)
        XCTAssertEqual(session.connectionCheckResult, .reachable)
        XCTAssertEqual(session.result, .timedOut)
        XCTAssertTrue(session.hasPendingRequest)
        session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: true)
        XCTAssertFalse(session.hasPendingRequest)
        XCTAssertNil(session.connectionCheckResult)
    }

    func testConnectionChangeRejectsLateCheckAndOldCompletionCannotReplaceNewOne() {
        let session = OpenClawRestartSessionState()
        let old = UUID(), current = UUID()
        XCTAssertTrue(session.beginConnectionCheck(id: old))
        XCTAssertFalse(session.begin(id: UUID(), hasCurrentPluginActivityAfterReset: false))
        session.configurationChanged()
        XCTAssertTrue(session.beginConnectionCheck(id: current))
        session.finishConnectionCheck(id: old, result: .reachable)
        XCTAssertTrue(session.isCheckingConnection)
        XCTAssertNil(session.connectionCheckResult)
        session.finishConnectionCheck(id: current, result: .unconfirmed)
        XCTAssertFalse(session.isBusy)
        XCTAssertEqual(session.connectionCheckResult, .unconfirmed)
        XCTAssertTrue(session.begin(id: UUID(), hasCurrentPluginActivityAfterReset: false))
        XCTAssertNil(session.connectionCheckResult)
    }

    func testPendingRequestSurvivesReplacementOfItsViewConsumer() {
        let session = OpenClawRestartSessionState()
        let id = UUID()
        XCTAssertTrue(session.begin(id: id, hasCurrentPluginActivityAfterReset: false))
        let reopenedSettings = session
        XCTAssertTrue(reopenedSettings.hasPendingRequest)
        XCTAssertFalse(reopenedSettings.begin(id: UUID(), hasCurrentPluginActivityAfterReset: false))
        session.finish(id: id, result: .deferredUntilIdle, hasCurrentPluginActivityAfterReset: false)
        XCTAssertEqual(reopenedSettings.result, .deferredUntilIdle)
        XCTAssertTrue(reopenedSettings.hasPendingRequest)
        XCTAssertFalse(reopenedSettings.isRequesting)
    }

    func testCachedActivityCannotStartOrResolveANewRequest() {
        let session = OpenClawRestartSessionState()
        XCTAssertFalse(session.begin(id: UUID(), hasCurrentPluginActivityAfterReset: true))
        let id = UUID()
        XCTAssertTrue(session.begin(id: id, hasCurrentPluginActivityAfterReset: false))
        session.finish(id: id, result: .timedOut, hasCurrentPluginActivityAfterReset: false)
        session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: false)
        XCTAssertTrue(session.hasPendingRequest)
        session.finish(id: UUID(), result: .requestAccepted, hasCurrentPluginActivityAfterReset: true)
        XCTAssertEqual(session.result, .timedOut, "A stale completion cannot clear the current request")
        session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: true)
        XCTAssertFalse(session.hasPendingRequest)
        XCTAssertNil(session.result)
    }

    func testFreshActivityDuringCommandIsAcceptedWhenItsResultReturns() {
        let session = OpenClawRestartSessionState()
        let id = UUID()
        XCTAssertTrue(session.begin(id: id, hasCurrentPluginActivityAfterReset: false))
        session.observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: true)
        XCTAssertTrue(session.isRequesting, "Do not enable duplicate requests while the command is running")
        session.finish(id: id, result: .requestAccepted, hasCurrentPluginActivityAfterReset: true)
        XCTAssertFalse(session.hasPendingRequest)
    }

    func testConfigurationChangeInvalidatesLateCompletion() {
        let session = OpenClawRestartSessionState()
        let id = UUID()
        XCTAssertTrue(session.begin(id: id, hasCurrentPluginActivityAfterReset: false))
        session.configurationChanged()
        session.finish(id: id, result: .alreadyPending, hasCurrentPluginActivityAfterReset: false)
        XCTAssertNil(session.result)
        XCTAssertFalse(session.hasPendingRequest)
    }
}
