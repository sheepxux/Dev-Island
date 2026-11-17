import SwiftUI
import XCTest
@testable import IslandAppLib

/// The bar ⇄ panel morph was a 0.32 s spring with content that faded in on
/// top of it: nine tenths of the way in 175 ms, and nothing to settle. It
/// read as fast and abrupt. These pin the tempo it has now, sampled from the
/// spring the island really uses.
final class IslandMorphMotionTests: XCTestCase {
    private func position(at time: TimeInterval) -> Double {
        Motion.islandMorphSpring.value(target: 1.0, initialVelocity: 0.0, time: time)
    }

    private var samples: [(time: TimeInterval, position: Double)] {
        stride(from: 0.0, through: 1.5, by: 1.0 / 240).map { ($0, position(at: $0)) }
    }

    func testTheExpandKeepsTheSystemsTempo() {
        XCTAssertEqual(Motion.islandMorphDuration, 0.5)
        XCTAssertEqual(Motion.islandMorphSpring.dampingRatio, 0.825, accuracy: 0.001)

        // Responsive: it has left the bar at once and is half open inside
        // an eighth of a second.
        XCTAssertGreaterThan(position(at: 0.05), 0.1)
        XCTAssertGreaterThan(position(at: 0.125), 0.5)
        // Unhurried: the old curve was nine tenths open at 175 ms.
        XCTAssertLessThan(position(at: 0.175), 0.75)
        XCTAssertLessThan(position(at: 0.2), 0.9)
        XCTAssertGreaterThan(position(at: 0.3), 0.9)
    }

    func testThePanelRunsPastItsEdgeByAHairAndSettles() throws {
        let peak = try XCTUnwrap(samples.max { $0.position < $1.position })
        let overshoot = peak.position - 1
        XCTAssertGreaterThan(overshoot, 0.005, "it settles into place; it does not stop dead")
        XCTAssertLessThan(overshoot, 0.015, "and it does not wobble")
        XCTAssertLessThan(peak.time, Motion.islandMorphDuration)

        // More travel than any real morph has: from nothing to the largest panel.
        let height = NotchMetrics.panelMaxHeight
        let width = NotchMetrics.panelMaxWidth
        XCTAssertLessThan(overshoot * height, 4, "points past the bottom edge")
        XCTAssertLessThan(overshoot * width / 2, 3, "points past each side")
        // The window leaves this much room around the largest panel.
        XCTAssertLessThan(overshoot * height, NotchMetrics.shadowPadding)
        XCTAssertLessThan(overshoot * width / 2, NotchMetrics.shadowPadding)

        // Once past, it comes back to its edge and stays: no second swing.
        let afterPeak = samples.filter { $0.time > peak.time }
        XCTAssertGreaterThan(try XCTUnwrap(afterPeak.map(\.position).min()), 0.9995)
        // The panel's controls go live at `islandMorphDuration`; by then
        // the edge is within a few points of where it stays.
        for sample in samples where sample.time >= Motion.islandMorphDuration {
            XCTAssertLessThan(abs(sample.position - 1) * height, 4, "at \(sample.time)")
        }
    }

    func testTheCollapseIsShorterThanTheExpandAndHasNoBounce() {
        XCTAssertLessThan(Motion.islandCollapseDuration, Motion.islandMorphDuration)
        XCTAssertEqual(Motion.islandMorphDuration(expanding: true), Motion.islandMorphDuration)
        XCTAssertEqual(Motion.islandMorphDuration(expanding: false), Motion.islandCollapseDuration)
        // The same curve `Animation.smooth` runs: it never passes its target,
        // so the bar is never narrower than the notch it returns to.
        let collapse = Spring(duration: Motion.islandCollapseDuration, bounce: 0)
        for time in stride(from: 0.0, through: 1.5, by: 1.0 / 240) {
            XCTAssertLessThanOrEqual(collapse.value(target: 1.0, initialVelocity: 0.0, time: time), 1.0)
        }
    }

    func testThePanelsContentArrivesWithTheSurface() {
        let start = IslandPanelActivityTiming.contentRevealDelay
        let end = start + Motion.panelRevealDuration
        XCTAssertGreaterThan(start, 0, "the surface moves first")
        XCTAssertLessThan(position(at: start), 0.25, "but has barely opened when the content starts")
        XCTAssertLessThanOrEqual(end, Motion.islandMorphDuration, "and the content is at rest when the surface is")
        XCTAssertGreaterThan(end, Motion.islandMorphDuration * 0.7, "not long before it: that was the abrupt reveal")
        // Out of focus is a small step, not a different layout.
        XCTAssertGreaterThanOrEqual(Motion.focusScale, 0.94)
        XCTAssertLessThan(Motion.focusScale, 1)
        XCTAssertGreaterThan(Motion.focusBlur, 0)
        XCTAssertLessThanOrEqual(Motion.focusBlur, 12)
    }

    func testTheBarsWordsAndThePanelsContentNeverShareTheSurface() {
        // Opening: the bar's words are gone before the panel's content is
        // half way into focus.
        let reveal = Spring(duration: Motion.panelRevealDuration, bounce: 0)
        let halfInFocus = stride(from: 0.0, through: 1.0, by: 1.0 / 240)
            .first { reveal.value(target: 1.0, initialVelocity: 0.0, time: $0) >= 0.5 } ?? 1
        XCTAssertLessThan(
            Motion.barContentExitDuration,
            IslandPanelActivityTiming.contentRevealDelay + halfInFocus
        )
        // Closing: the panel's content is gone before the bar's words start
        // back, and they have landed when the bar has.
        XCTAssertLessThan(Motion.panelDismissDuration, Motion.islandCollapseDuration)
        XCTAssertGreaterThanOrEqual(Motion.barContentReturnDelay, Motion.panelDismissDuration)
        XCTAssertLessThanOrEqual(
            Motion.barContentReturnDelay + Motion.barContentReturnDuration,
            Motion.islandCollapseDuration
        )
    }
}
