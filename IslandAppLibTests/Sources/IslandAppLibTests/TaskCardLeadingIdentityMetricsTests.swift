import XCTest
@testable import IslandAppLib

final class TaskCardLeadingIdentityMetricsTests: XCTestCase {
    func testLeadingColumnIsTheAgentTile() {
        XCTAssertEqual(TaskCardLeadingIdentityMetrics.width, TaskCardLeadingIdentityMetrics.tileSize)
    }

    /// The badge may hang past the tile's corner but must stay mostly on
    /// it, and must not cover the logo's centre.
    func testStatusBadgeSitsOnTheTileCorner() {
        let tile = TaskCardLeadingIdentityMetrics.tileSize
        let badge = TaskCardLeadingIdentityMetrics.badgeSize
            + 2 * TaskCardLeadingIdentityMetrics.badgeRing
        let overhang = TaskCardLeadingIdentityMetrics.badgeOverhang
        XCTAssertLessThan(overhang, badge / 2)
        XCTAssertGreaterThan(tile - badge + overhang, tile / 2)
    }
}
