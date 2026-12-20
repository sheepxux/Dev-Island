import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib

/// The compact island on a display without a notch has the size and edge
/// of Vibe Island's, measured against it on the same display on 2026-11-23
/// (contract v7.2.55). These hold the measured numbers.
final class CompactIslandVibeGeometryTests: XCTestCase {
    func testTheTypeIsElevenPointAndTheLightTenPoint() {
        XCTAssertEqual(Typo.compactSize, 11)
        XCTAssertEqual(Typo.compactCountNSFont.pointSize, 11)
        XCTAssertEqual(Typo.compactLabelNSFont.pointSize, 11)
        XCTAssertEqual(IslandBarMetrics.markSize, 10, "the height of Vibe Island's sprites")
        XCTAssertLessThan(BarAttentionBell.diameter, 16, "the bell keeps step with the smaller count")
        XCTAssertLessThan(IslandBarMetrics.iconSize, 18)
    }

    func testTheIslandIsVibeIslandsWidthAndCorner() {
        XCTAssertEqual(NotchMetrics.fallbackWidth, 194)
        XCTAssertEqual(NotchMetrics.syntheticCornerRadius, 12.5)
        XCTAssertEqual(NotchMetrics.syntheticShoulderRadius, 5)
    }

    func testAWaitingIslandWithItsBellAndCommandIsStillThatWide() {
        let layout = NotchMetrics.Layout(hasNotch: false, barHeight: 30, notchHeight: 0, menuBarHeight: 30,
                                         notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)
        XCTAssertEqual(layout.totalWidth, NotchMetrics.fallbackWidth)
        let leading = IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .waiting)
        let trailing = IslandBarMetrics.trailingWidth(total: 4, showsBell: true)
        let center = IslandBarMetrics.centerWidth("Bash: npm run build --workspace app", reservesToolCallWidth: true)
        XCTAssertEqual(center, IslandBarMetrics.maxCenterWidth)
        XCTAssertEqual(IslandBarMetrics.width(leading: leading, center: center, trailing: trailing, for: layout),
                       NotchMetrics.fallbackWidth, "a long command truncates; the island does not widen")
        // A running island with a short status rests at the same width.
        XCTAssertEqual(IslandBarMetrics.width(
            leading: IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .running),
            center: IslandBarMetrics.centerWidth("Working"),
            trailing: IslandBarMetrics.trailingWidth(total: 2), for: layout), NotchMetrics.fallbackWidth)
    }

    func testTheShouldersFlareOneRadiusOutOfEachTopCorner() {
        let rect = CGRect(x: 0, y: 0, width: 194, height: 30)
        let radius: CGFloat = 5
        let shoulders = NotchShoulders(radius: radius).path(in: rect)
        let bounds = shoulders.boundingRect
        XCTAssertEqual(bounds.minX, -radius, accuracy: 0.01)
        XCTAssertEqual(bounds.maxX, rect.maxX + radius, accuracy: 0.01)
        XCTAssertEqual(bounds.minY, 0, accuracy: 0.01)
        XCTAssertEqual(bounds.maxY, radius, accuracy: 0.01)
        // Black right under the top edge beside the corner; desktop under
        // the concave arc, further out and down.
        for x in [CGFloat(-1), rect.maxX + 1] {
            XCTAssertTrue(shoulders.contains(CGPoint(x: x, y: 0.5)))
        }
        for x in [CGFloat(-4), rect.maxX + 4] {
            XCTAssertFalse(shoulders.contains(CGPoint(x: x, y: 4)))
        }
        XCTAssertTrue(NotchShoulders(radius: 0).path(in: rect).isEmpty)
    }

    func testTheOutlineHasShouldersOnlyWhenAskedFor() {
        let rect = CGRect(x: 0, y: 0, width: 194, height: 30)
        let plain = NotchPanelShape(cornerRadius: 12.5).path(in: rect)
        XCTAssertEqual(plain.boundingRect.minX, 0, accuracy: 0.01)
        XCTAssertEqual(plain.boundingRect.width, 194, accuracy: 0.01)
        let shouldered = NotchPanelShape(cornerRadius: 12.5, shoulderRadius: 5).path(in: rect)
        XCTAssertEqual(shouldered.boundingRect.minX, -5, accuracy: 0.01)
        XCTAssertEqual(shouldered.boundingRect.width, 204, accuracy: 0.01)
        XCTAssertEqual(shouldered.boundingRect.height, 30, accuracy: 0.01, "the shoulders add no height")
        XCTAssertTrue(shouldered.contains(CGPoint(x: 97, y: 15)))
    }
}
