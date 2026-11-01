import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

final class IslandCompanionPresentationTests: XCTestCase {
    func testCompanionIsTheFirstLiveSessionTheBarIsNotReporting() {
        let primary = task("a", .running)
        let finished = task("b", .completed)
        let waiting = task("c", .waiting)
        let running = task("d", .running)

        XCTAssertEqual(
            IslandCompanionPresentation.companion(
                roots: [primary, finished, waiting, running],
                reporting: primary.identity
            )?.id,
            "c"
        )
    }

    func testNoCompanionForASingleOrOnlyFinishedSecondSession() {
        let primary = task("a", .waiting)

        XCTAssertNil(IslandCompanionPresentation.companion(roots: [primary], reporting: primary.identity))
        XCTAssertNil(IslandCompanionPresentation.companion(
            roots: [primary, task("b", .completed), task("c", .failed)],
            reporting: primary.identity
        ))
    }

    func testBarReportingARequestLeavesThePrimarySessionAsCompanion() {
        let primary = task("a", .running)
        let asking = task("b", .waiting)

        XCTAssertEqual(
            IslandCompanionPresentation.companion(roots: [primary, asking], reporting: asking.identity)?.id,
            "a"
        )
    }

    private func task(_ id: String, _ status: TaskStatus) -> AgentTask {
        AgentTask(
            id: id,
            source: "codex",
            title: id,
            status: status,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            taskURL: ""
        )
    }
}
