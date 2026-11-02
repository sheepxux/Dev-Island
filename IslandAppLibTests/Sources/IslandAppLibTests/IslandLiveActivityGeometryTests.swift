import XCTest
@testable import IslandAppLib

/// The live island is sized before SwiftUI lays its lines out, so the
/// silhouette, the click-through region and the text must agree on the
/// same numbers.
final class IslandLiveActivityGeometryTests: XCTestCase {
    private let notched = NotchMetrics.Layout(
        hasNotch: true, barHeight: 32, notchHeight: 32, menuBarHeight: 32,
        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0
    )
    private let plain = NotchMetrics.Layout(
        hasNotch: false, barHeight: 24, notchHeight: 0, menuBarHeight: 24,
        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0
    )

    func testLiveWidthGrowsFromTheBarAndStopsAtThePanel() {
        for layout in [notched, plain] {
            let bar = layout.collapsedWidth(showsSession: true)
            let panel = NotchMetrics.panelWidth(for: layout)

            XCTAssertEqual(NotchMetrics.liveWidth(contentWidth: 10, for: layout), bar,
                           "a short line never narrows the island below the bar it grew from")
            XCTAssertEqual(
                NotchMetrics.liveWidth(contentWidth: bar, for: layout),
                bar + 2 * NotchMetrics.liveStripInset
            )
            XCTAssertEqual(NotchMetrics.liveWidth(contentWidth: 10_000, for: layout), panel,
                           "a long line is truncated inside the panel's width, never past it")
        }
    }

    func testHoverWidensBothBoundsOfTheLiveIsland() {
        let hovered = plain.hovered()
        XCTAssertEqual(
            NotchMetrics.liveWidth(contentWidth: 10, for: hovered),
            NotchMetrics.liveWidth(contentWidth: 10, for: plain) + NotchMetrics.hoverWidthBoostCapsule
        )
        XCTAssertEqual(
            NotchMetrics.liveWidth(contentWidth: 10_000, for: hovered),
            NotchMetrics.panelWidth(for: plain) + NotchMetrics.hoverWidthBoostCapsule
        )
        XCTAssertEqual(
            NotchMetrics.liveHeight(for: hovered),
            NotchMetrics.liveHeight(for: plain) + NotchMetrics.hoverHeightBoostCapsule
        )
    }

    func testLiveIslandIsTallerThanTheBarAndShorterThanAnyPanel() {
        for layout in [notched, plain] {
            let height = NotchMetrics.liveHeight(for: layout)
            XCTAssertEqual(height, layout.barHeight + NotchMetrics.liveStripHeight)
            XCTAssertLessThan(height, NotchMetrics.panelMinHeight,
                              "expanding must always grow the silhouette, never shrink it")
        }
    }

    func testLiveCornerSitsBetweenTheBarAndThePanel() {
        XCTAssertGreaterThan(NotchMetrics.liveCornerRadius, NotchMetrics.syntheticCornerRadius)
        XCTAssertLessThan(NotchMetrics.liveCornerRadius, NotchMetrics.panelCornerRadius)
    }

    func testBandWidthGrowsFromTheIdleCapsuleAndStopsAtThePanel() {
        XCTAssertEqual(NotchMetrics.compactLiveWidth(contentWidth: 10, for: plain), plain.totalWidth,
                       "a short line never narrows the capsule below its idle width")
        XCTAssertEqual(
            NotchMetrics.compactLiveWidth(contentWidth: 300, for: plain),
            300 + 2 * NotchMetrics.capsuleInset
        )
        XCTAssertEqual(NotchMetrics.compactLiveWidth(contentWidth: 10_000, for: plain),
                       NotchMetrics.panelWidth(for: plain))

        let hovered = plain.hovered()
        XCTAssertEqual(NotchMetrics.compactLiveWidth(contentWidth: 10, for: hovered), hovered.totalWidth)
        XCTAssertEqual(NotchMetrics.compactLiveWidth(contentWidth: 10_000, for: hovered),
                       NotchMetrics.panelWidth(for: plain) + NotchMetrics.hoverWidthBoostCapsule)
    }

    func testBandContentCountsTheSlotsItActuallyShows() {
        let bare = IslandLiveStripMetrics.bandContentWidth(
            line: "Read sidebar.tsx · 741 lines", showsLeadingMark: false, showsStatusSymbol: false)
        let withLogo = IslandLiveStripMetrics.bandContentWidth(
            line: "Read sidebar.tsx · 741 lines", showsLeadingMark: true, showsStatusSymbol: false)
        let withBoth = IslandLiveStripMetrics.bandContentWidth(
            line: "Read sidebar.tsx · 741 lines", showsLeadingMark: true, showsStatusSymbol: true)

        XCTAssertEqual(withLogo - bare, CompactSlotMetrics.logoBadge + NotchBarView.capsuleSpacing)
        XCTAssertEqual(withBoth - withLogo, CompactSlotMetrics.symbol + NotchBarView.capsuleSpacing)
        XCTAssertGreaterThan(bare, NotchMetrics.liveMarkSize + NotchMetrics.liveMarkSpacing)
    }

    func testMeasuredWidthCoversTheLongerLineAndTheMark() {
        let statusOnly = IslandLiveActivityPresentation(
            context: nil, status: "Needs you", bandLine: "Needs you", state: .waiting
        )
        let withContext = IslandLiveActivityPresentation(
            context: "Claude Code · dev-island · design/apple-native", status: "Working",
            bandLine: "dev-island", state: .running
        )

        let narrow = IslandLiveStripMetrics.contentWidth(statusOnly)
        let wide = IslandLiveStripMetrics.contentWidth(withContext)
        XCTAssertGreaterThan(narrow, NotchMetrics.liveMarkSize + NotchMetrics.liveMarkSpacing)
        XCTAssertGreaterThan(wide, narrow, "the long context line decides the width")
        XCTAssertEqual(wide, wide.rounded(), "whole points keep the silhouette edge crisp")
    }

    // MARK: - Twinkle

    func testTwinkleKeepsEveryPointWithinRangeAndNoTwoPointsInStep() {
        let samples = 48
        var traces: [[Double]] = Array(repeating: [], count: 9)
        for sample in 0...samples {
            let phase = CGFloat(sample) / CGFloat(samples)
            for row in 0..<3 {
                for column in 0..<3 {
                    let opacity = DotMatrixMark.opacity(
                        pattern: .orbit, motion: .twinkle, intensity: 0.97,
                        row: row, column: column, phase: phase
                    )
                    XCTAssertGreaterThanOrEqual(opacity, 0)
                    XCTAssertLessThanOrEqual(opacity, 1)
                    traces[row * 3 + column].append(opacity)
                }
            }
        }

        for trace in traces {
            XCTAssertGreaterThan(trace.max()! - trace.min()!, 0.5, "every point visibly pulses")
            XCTAssertEqual(trace.first!, trace.last!, accuracy: 0.001, "the loop is seamless")
        }
        for first in 0..<9 {
            for second in (first + 1)..<9 {
                XCTAssertNotEqual(traces[first], traces[second], "neighbours never pulse together")
            }
        }
    }

    func testTwinkleRestsOnItsFullPatternWithoutMotion() {
        for row in 0..<3 {
            for column in 0..<3 {
                XCTAssertEqual(
                    DotMatrixMark.opacity(pattern: .orbit, motion: .still, intensity: 1,
                                          row: row, column: column, phase: 0.5),
                    1
                )
            }
        }
    }
}
