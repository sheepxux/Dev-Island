import XCTest
@testable import IslandAppLib

/// The compact island is sized before SwiftUI lays its slots out, so the
/// silhouette, the click-through region and the slots must agree on the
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

    // MARK: - Compact island, laid out as Vibe Island's

    func testTheAgentStandsInForTheLightOnlyWhileItWaits() {
        XCTAssertFalse(NotchBarView.showsAgentIdentity(state: .running, attentionCount: 0, source: "codex"))
        XCTAssertFalse(NotchBarView.showsAgentIdentity(state: .completed, attentionCount: 0, source: "codex"))
        XCTAssertTrue(NotchBarView.showsAgentIdentity(state: .waiting, attentionCount: 0, source: "codex"))
        XCTAssertTrue(NotchBarView.showsAgentIdentity(state: .running, attentionCount: 2, source: "codex"))
        XCTAssertFalse(NotchBarView.showsAgentIdentity(state: .waiting, attentionCount: 1, source: nil),
                       "no Agent to name: the light stays")
    }

    func testSlotsAreMeasuredFromWhatTheyShow() {
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .idle), 0)
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .running),
                       IslandBarMetrics.markSize, "the light alone, no logo")
        let codex = IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .waiting)
        let claude = IslandBarMetrics.leadingWidth(showsIdentity: true, source: "claude-code", state: .waiting)
        XCTAssertGreaterThan(codex, IslandBarMetrics.iconSize + NotchBarView.identitySpacing)
        XCTAssertGreaterThan(claude, codex, "a longer name takes more room")
        XCTAssertEqual(codex, codex.rounded(), "whole points keep the silhouette edge crisp")

        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 0), 0, "no sessions, no number")
        XCTAssertGreaterThan(IslandBarMetrics.trailingWidth(total: 12), IslandBarMetrics.trailingWidth(total: 9))
    }

    func testEachStateSaysWhatItAsksBesideTheLight() {
        XCTAssertNil(IslandStateGlyphKind.glyph(for: .running), "work is said by the light alone")
        XCTAssertNil(IslandStateGlyphKind.glyph(for: .idle))
        XCTAssertEqual(IslandStateGlyphKind.glyph(for: .waiting), .question)
        XCTAssertEqual(IslandStateGlyphKind.glyph(for: .completed), .cursor, "done: a cursor waits for the next prompt")
        XCTAssertEqual(IslandStateGlyphKind.glyph(for: .failed), .exclamation)
        for kind in [IslandStateGlyphKind.question, .cursor, .exclamation] {
            XCTAssertEqual(kind.cells.count, 15, "a 3 × 5 pixel grid")
            XCTAssertTrue(kind.cells.contains(true))
            XCTAssertGreaterThan(kind.period, 0.5, "a calm loop, not a flicker")
        }
        // The glyph's width is reserved before SwiftUI lays the slot out.
        let glyph = IslandStateGlyph.width(forHeight: IslandBarMetrics.markSize)
        XCTAssertEqual(glyph, IslandBarMetrics.markSize / 5 * 3)
        for state in [BarState.waiting, .completed, .failed] {
            XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: false, source: nil, state: state),
                           IslandBarMetrics.markSize + IslandBarMetrics.glyphSpacing + glyph)
        }
        // The Agent's name replaces the light and its glyph alike.
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .waiting),
                       IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .running))
    }

    func testTheBellComesBeforeTheCountOnlyWhileSomethingWaits() {
        XCTAssertTrue(NotchBarView.showsBell(state: .waiting))
        for state in [BarState.idle, .running, .completed, .failed] {
            XCTAssertFalse(NotchBarView.showsBell(state: state))
        }
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 3, showsBell: true),
                       IslandBarMetrics.trailingWidth(total: 3) + BarAttentionBell.diameter + BarAttentionBell.spacing,
                       accuracy: 1)
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 0, showsBell: true), 0, "no sessions, no bell")
    }

    func testTheIslandStaysBetweenTheCompactBarAndThePanel() {
        for layout in [notched, plain] {
            let panel = NotchMetrics.panelWidth(for: layout)
            XCTAssertEqual(IslandBarMetrics.width(leading: IslandBarMetrics.markSize, trailing: 10, for: layout),
                           layout.totalWidth, "the light and a number fit the bar as it is")
            XCTAssertEqual(IslandBarMetrics.width(leading: 10_000, trailing: 10, for: layout), panel,
                           "never wider than the panel it opens into")
        }
        // A name wider than the notched ear widens both ears alike.
        let wide = IslandBarMetrics.width(leading: 90, trailing: 10, for: notched)
        XCTAssertEqual(wide, notched.notchWidth + 2 * (90 + 2 * IslandBarMetrics.earInset))
        XCTAssertLessThan(wide, NotchMetrics.panelWidth(for: notched))
        // The capsule grows around both slots.
        XCTAssertEqual(IslandBarMetrics.width(leading: 200, trailing: 30, for: plain),
                       200 + 30 + IslandBarMetrics.slotGap + 2 * NotchMetrics.capsuleInset)
    }

    func testACentredStatusKeepsEqualRoomEitherSide() {
        let center = IslandBarMetrics.centerWidth("Compacting")
        XCTAssertGreaterThan(center, 0)
        XCTAssertEqual(IslandBarMetrics.centerWidth(nil), 0)
        XCTAssertEqual(IslandBarMetrics.centerWidth(""), 0)
        // Short: the capsule keeps its own width.
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, center: center, trailing: 10, for: plain), plain.totalWidth)
        // Long: room for the wider side on both sides, so it stays centred.
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, center: 300, trailing: 10, for: plain),
                       min(300 + 2 * (15 + IslandBarMetrics.slotGap) + 2 * NotchMetrics.capsuleInset,
                           NotchMetrics.panelWidth(for: plain)))
        // Beside a notch the middle is the camera's: no room is made for it.
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, center: 300, trailing: 10, for: notched), notched.totalWidth)
    }

    func testALongCentreTruncatesAndAToolCallHoldsOneWidth() {
        let long = String(repeating: "mcp__computer-use__", count: 4)
        XCTAssertEqual(IslandBarMetrics.centerWidth(long), IslandBarMetrics.maxCenterWidth,
                       "a long status truncates instead of stretching the island")
        XCTAssertEqual(IslandBarMetrics.centerWidth("Read a.ts", reservesToolCallWidth: true),
                       IslandBarMetrics.maxCenterWidth)
        XCTAssertEqual(IslandBarMetrics.centerWidth("Bash npm run build -- --verbose", reservesToolCallWidth: true),
                       IslandBarMetrics.maxCenterWidth, "every call: the same width, so the island does not breathe")
        XCTAssertLessThan(IslandBarMetrics.centerWidth("Done"), IslandBarMetrics.maxCenterWidth)
        XCTAssertEqual(IslandBarMetrics.centerWidth(nil, reservesToolCallWidth: true), 0)
        let island = IslandBarMetrics.width(leading: 15, center: IslandBarMetrics.maxCenterWidth, trailing: 10, for: plain)
        XCTAssertLessThan(island, NotchMetrics.panelWidth(for: plain))
    }

    func testHoverWidensTheCompactIsland() {
        let hovered = plain.hovered()
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, trailing: 10, for: hovered),
                       plain.totalWidth + NotchMetrics.hoverWidthBoostCapsule)
        XCTAssertEqual(IslandBarMetrics.width(leading: 10_000, trailing: 10, for: hovered),
                       NotchMetrics.panelWidth(for: plain) + NotchMetrics.hoverWidthBoostCapsule)
    }

    func testAStateThatAppearsOrFinishesLightsTheEdgeInItsHue() {
        let start = TaskStatusSummary(running: 2, completed: 1)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1, completed: 2)),
                       Palette.stateCompleted)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1, failed: 1, completed: 1)),
                       Palette.stateFailed)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 3, completed: 1)),
                       Palette.stateRunning)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 2, failed: 1, completed: 2)),
                       Palette.stateFailed, "a failure outranks a finish")
        XCTAssertNil(IslandEdgeGlow.flashColor(from: start, to: start))
        XCTAssertNil(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1, waiting: 1, completed: 1)),
                     "waiting is the steady ring, not a flash")
        XCTAssertNil(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1)), "a session leaving lights nothing")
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
