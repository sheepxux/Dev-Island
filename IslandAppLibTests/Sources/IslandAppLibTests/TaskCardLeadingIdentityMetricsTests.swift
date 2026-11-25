import XCTest
@testable import IslandAppLib

final class TaskCardLeadingIdentityMetricsTests: XCTestCase {
    /// The leading column holds the tile with its badge, and puts a row's
    /// text where Vibe Island's starts: 69 pt from the panel's edge.
    func testLeadingColumnHoldsTheTileAndSetsTheTextColumn() {
        XCTAssertGreaterThanOrEqual(
            TaskCardLeadingIdentityMetrics.width,
            TaskCardLeadingIdentityMetrics.tileSize + TaskCardLeadingIdentityMetrics.badgeOverhang
        )
        XCTAssertEqual(
            NotchMetrics.panelInset + TaskCardMetrics.horizontalPadding
                + TaskCardLeadingIdentityMetrics.width + TaskCardLeadingIdentityMetrics.gap,
            69
        )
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
