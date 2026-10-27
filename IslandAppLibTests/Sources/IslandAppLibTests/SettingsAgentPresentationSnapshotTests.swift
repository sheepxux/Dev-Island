import XCTest
import IslandCore
@testable import IslandAppLib

final class SettingsAgentPresentationSnapshotTests: XCTestCase {
    func testReturningToAgentsKeepsInspectedGroupingWhileNewRowChecksIndependently() {
        var snapshot = SettingsAgentPresentationSnapshot(connectionStates: ["hermes": .configured])
        snapshot.detectedSources = ["hermes"]
        snapshot.recordInstallation(.current, for: "hermes")

        var mountedRow = LocalAgentInstallationOperationState()
        let refreshID = mountedRow.beginRefresh()!
        XCTAssertEqual(snapshot.connectionStates["hermes"], .configured)
        XCTAssertEqual(snapshot.detectedSources, ["hermes"])
        XCTAssertEqual(snapshot.installationState(for: "hermes", current: mountedRow.installationState), .current)
        XCTAssertEqual(mountedRow.installationState, .checking,
                       "Keeping a prior label must not restore authorization in the newly mounted row")
        XCTAssertNil(mountedRow.beginMutation(.activateHermes))
        XCTAssertTrue(mountedRow.accept(.absent, for: refreshID))
        XCTAssertEqual(snapshot.installationState(for: "hermes", current: mountedRow.installationState), .absent)
    }

    func testCheckingDoesNotErasePriorResultButFreshAbsenceReplacesIt() {
        var snapshot = SettingsAgentPresentationSnapshot()
        snapshot.recordInstallation(.current, for: "hermes")
        snapshot.recordInstallation(.checking, for: "hermes")
        XCTAssertEqual(snapshot.installationState(for: "hermes", current: .checking), .current)
        snapshot.recordInstallation(.absent, for: "hermes")
        XCTAssertEqual(snapshot.installationState(for: "hermes", current: .checking), .absent)
        XCTAssertEqual(snapshot.installationState(for: "openclaw", current: .checking), .checking)
    }

    func testReturningToAgentsRetainsRecoveryHintWithoutPromotingWaitingToReady() {
        var snapshot = SettingsAgentPresentationSnapshot(connectionStates: ["hermes": .configured])
        snapshot.recordInstallation(.current, for: "hermes")
        snapshot.feedback["hermes"] = .init(hermesMayNeedRestart: true)
        XCTAssertFalse(LocalAgentRowPresentation.awaitsActivityWithoutAction(
            source: "hermes", installationState: snapshot.installationState(for: "hermes", current: .checking),
            feedback: snapshot.feedback["hermes"]!))
    }
}
