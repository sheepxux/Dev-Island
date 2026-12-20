import SwiftUI
import XCTest
@testable import IslandAppLib

/// The numbers behind the bar ⇄ panel morph: the spring the surface is on,
/// and how the panel's content and the bar's words read that spring's
/// progress (`IslandBloom`). Sampled from the spring the island really uses.
///
/// Numbers are not the motion. Whether the surface moves at all, and what a
/// frame of it looks like, is `IslandMorphFilmstripTests`.
final class IslandMorphMotionTests: XCTestCase {
    private func position(at time: TimeInterval) -> Double {
        Motion.islandMorphSpring.value(target: 1.0, initialVelocity: 0.0, time: time)
    }

    private var samples: [(time: TimeInterval, position: Double)] {
        stride(from: 0.0, through: 1.5, by: 1.0 / 240).map { ($0, position(at: $0)) }
    }

    private func time(reaching level: Double) throws -> TimeInterval {
        try XCTUnwrap(samples.first { $0.position >= level }?.time)
    }

    // MARK: - The surface

    func testTheExpandKeepsTheTempoOfItsPeers() throws {
        XCTAssertEqual(Motion.islandMorphSpring.dampingRatio, 0.75, accuracy: 0.001)
        // The open-source notch apps people call smooth open on a spring of
        // 0.4 to 0.5 s with a bounce of 0.2 to 0.3. 0.6 s was slower than
        // any of them.
        XCTAssertGreaterThanOrEqual(Motion.islandMorphResponse, 0.4)
        XCTAssertLessThanOrEqual(Motion.islandMorphResponse, 0.5)
        XCTAssertEqual(try time(reaching: 0.5), 0.117, accuracy: 0.012)
        XCTAssertEqual(try time(reaching: 0.9), 0.223, accuracy: 0.015)
    }

    func testThePanelRunsVisiblyPastItsEdgeAndComesBack() throws {
        let peak = try XCTUnwrap(samples.max { $0.position < $1.position })
        // Elastic: about three hundredths of the distance. A hundredth
        // (three points) could not be seen and read as stopping dead.
        XCTAssertGreaterThan(peak.position, 1.02)
        XCTAssertLessThan(peak.position, 1.05, "and well short of a wobble")
        XCTAssertEqual(peak.time, 0.378, accuracy: 0.02)

        // It never runs out of the room the window keeps around the panel.
        let tallest = NotchMetrics.panelMaxHeight - 28
        let widest = NotchMetrics.panelMaxWidth - NotchMetrics.defaultNotchWidth
        XCTAssertLessThan((peak.position - 1) * Double(tallest), Double(NotchMetrics.shadowPadding))
        XCTAssertLessThan((peak.position - 1) * Double(widest) / 2, Double(NotchMetrics.shadowPadding))

        // One overshoot, then rest: it does not ring.
        let afterPeak = samples.filter { $0.time > peak.time }
        XCTAssertGreaterThan(try XCTUnwrap(afterPeak.map(\.position).min()), 0.995)
    }

    func testAtRestMeansAtRest() {
        // Loops and clocks start after `islandMorphDuration`: by then the
        // surface is within a third of a percent, about a point.
        for sample in samples where sample.time >= Motion.islandMorphDuration {
            XCTAssertEqual(sample.position, 1, accuracy: 0.0035, "at \(sample.time)")
        }
        XCTAssertEqual(Motion.islandMorphDuration(expanding: true), Motion.islandMorphDuration)
        XCTAssertEqual(Motion.islandMorphDuration(expanding: false), Motion.islandCollapseDuration)
    }

    func testThePanelTakesClicksAtTheTurnOfTheOvershoot() throws {
        // Making the panel interactive re-evaluates it. That is done where
        // the surface is still, at the far end of its overshoot, so a late
        // frame there is not seen; at full size for the first time the
        // surface is still moving fast.
        let peak = try XCTUnwrap(samples.max { $0.position < $1.position })
        XCTAssertEqual(Motion.islandMorphInteractiveDelay, peak.time, accuracy: 0.02)
        XCTAssertLessThan(Motion.islandMorphInteractiveDelay, Motion.islandMorphDuration,
                          "not held back until the spring has stopped")
        // From then on a control is never more than the overshoot away from
        // where it will rest, and the content has been sharp for a while.
        for sample in samples where sample.time >= Motion.islandMorphInteractiveDelay {
            XCTAssertEqual(sample.position, 1, accuracy: 0.03)
        }
        XCTAssertGreaterThan(Motion.islandMorphInteractiveDelay, try time(reaching: Double(IslandBloom.panelSharpAt)))
        XCTAssertEqual(Motion.islandMorphInteractiveDelay(expanding: true), Motion.islandMorphInteractiveDelay)
        XCTAssertEqual(Motion.islandMorphInteractiveDelay(expanding: false), Motion.islandCollapseInteractiveDelay)
    }

    func testThePanelsShadowStaysInsideTheWindow() {
        // The surface casts its own shadow inside a window that is only so
        // much larger than the largest panel. At the far end of the
        // overshoot the shadow must still fit, below and beside.
        typealias Surface = IslandMorphSurface<EmptyView, EmptyView>
        let overshoot = (samples.map(\.position).max() ?? 1) - 1
        let below = overshoot * Double(NotchMetrics.panelMaxHeight - 28)
            + Double(Surface.shadowRadius + Surface.shadowOffset)
        let beside = overshoot * Double(NotchMetrics.panelMaxWidth - NotchMetrics.defaultNotchWidth) / 2
            + Double(Surface.shadowRadius)
        XCTAssertLessThan(below, Double(NotchMetrics.shadowPadding))
        XCTAssertLessThan(beside, Double(NotchMetrics.shadowPadding))
        XCTAssertGreaterThan(Surface.shadowOpacity, 0.2, "a shadow that can be seen")
        XCTAssertLessThan(Surface.shadowOpacity, 0.6, "and is not a second outline")
    }

    // MARK: - The collapse

    /// How far the surface has closed: 0 is the panel, 1 is the bar.
    private func closed(at time: TimeInterval) -> Double {
        Motion.islandCollapseSpring.value(target: 1.0, initialVelocity: 0.0, time: time)
    }

    private func timeClosed(to level: Double, on spring: Spring = Motion.islandCollapseSpring) throws -> TimeInterval {
        try XCTUnwrap(stride(from: 0.0, through: 1.5, by: 1.0 / 2000).first {
            spring.value(target: 1.0, initialVelocity: 0.0, time: $0) >= level
        })
    }

    func testTheCollapseNeverRunsPastTheBar() {
        // A bar narrower than the notch it returns to would show the notch.
        XCTAssertLessThanOrEqual(Motion.islandCollapseBounce, 0)
        XCTAssertGreaterThanOrEqual(Motion.islandCollapseSpring.dampingRatio, 1)
        let furthest = stride(from: 0.0, through: 2.0, by: 1.0 / 240).map(closed(at:)).max() ?? 2
        XCTAssertLessThanOrEqual(furthest, 1.0001)
        // And it only ever closes: no frame is wider than the one before.
        var last = -1.0
        for time in stride(from: 0.0, through: 2.0, by: 1.0 / 240) {
            XCTAssertGreaterThanOrEqual(closed(at: time), last - 1e-9, "at \(time)")
            last = closed(at: time)
        }
    }

    func testTheCollapseLeavesAsFastAsItAlwaysDid() throws {
        // Half the way in about a tenth of a second, as the critically
        // damped 0.4 s spring before it (107 ms) and as measured on Vibe
        // Island (about 107 ms).
        XCTAssertEqual(Motion.islandCollapseResponse, 0.4)
        XCTAssertLessThan(Motion.islandCollapseResponse, Motion.islandMorphResponse,
                          "an exit is quicker away than the entrance: the user has moved on")
        XCTAssertEqual(try timeClosed(to: 0.5), 0.110, accuracy: 0.006)
        let before = Spring(duration: 0.4, bounce: 0)
        XCTAssertEqual(try timeClosed(to: 0.5), try timeClosed(to: 0.5, on: before), accuracy: 0.006)
    }

    func testTheCollapseKeepsTheTailMeasuredOnVibeIsland() throws {
        // Vibe Island 1.0.57, 2026-12-02, one recording at about 48 frames
        // a second, island 660 pt wide closing to 198 pt
        // (docs/vibe-island-handson-20261202.md, section 1). A frame of
        // that recording is 21 ms.
        let measured: [(ms: Double, width: Double)] = [
            (100, 442), (150, 351), (200, 293), (250, 255), (300, 228), (400, 207), (500, 198),
        ]
        for sample in measured {
            let theirs = (660 - sample.width) / (660 - 198)
            XCTAssertEqual(closed(at: sample.ms / 1000), theirs, accuracy: 0.025,
                           "at \(sample.ms) ms, within twelve points of their \(sample.width)")
        }
        // The tail on its own, which does not depend on which frame of the
        // recording is called the start: how long after half-way it is 80,
        // 90, 95 and 98 % closed. Theirs, read between the rows above.
        let theirTail: [(level: Double, ms: Double)] = [(0.8, 96), (0.9, 163), (0.95, 226), (0.98, 292)]
        let half = try timeClosed(to: 0.5)
        for point in theirTail {
            XCTAssertEqual((try timeClosed(to: point.level) - half) * 1000, point.ms, accuracy: 10,
                           "\(point.level) of the way")
        }
    }

    func testTheTailIsLongerThanTheCloseItReplaces() throws {
        // v7.2.110 and before: the same 0.4 s, critically damped. Recorded
        // on the real screen on 2026-12-05 it passed 80, 90, 95 and 98 % at
        // 82, 141, 197 and 276 ms after half-way, which is that spring.
        let before = Spring(duration: 0.4, bounce: 0)
        let halfBefore = try timeClosed(to: 0.5, on: before)
        let recorded: [(level: Double, ms: Double)] = [(0.8, 82), (0.9, 141), (0.95, 197), (0.98, 276)]
        for point in recorded {
            XCTAssertEqual((try timeClosed(to: point.level, on: before) - halfBefore) * 1000, point.ms, accuracy: 12,
                           "the recording is of that spring, \(point.level) of the way")
        }
        // The new close passes each of them later, and later still the
        // nearer the bar it is.
        let half = try timeClosed(to: 0.5)
        var lastGain = 0.0
        for level in [0.8, 0.9, 0.95, 0.98] {
            let gain = (try timeClosed(to: level) - half) - (try timeClosed(to: level, on: before) - halfBefore)
            XCTAssertGreaterThan(gain, 0.005, "\(level) of the way")
            XCTAssertGreaterThan(gain, lastGain, "\(level) of the way")
            lastGain = gain
        }
    }

    func testTheCollapseAtRestMeansAtRest() throws {
        // The panel is let go after `islandCollapseDuration`: by then the
        // surface is within a third of a percent of the bar, about a point
        // and a half on the widest panel. The same measure as the expand.
        for time in stride(from: Motion.islandCollapseDuration, through: 2.0, by: 1.0 / 240) {
            XCTAssertEqual(closed(at: time), 1, accuracy: 0.0035, "at \(time)")
        }
        // Not rounded up further than a frame or two: it is the rest, not a
        // wait after it.
        XCTAssertGreaterThan(abs(closed(at: Motion.islandCollapseDuration - 0.03) - 1), 0.0035)
        // About half a second, as on Vibe Island, and no later than the
        // expand's own rest.
        XCTAssertEqual(Motion.islandCollapseDuration, 0.55, accuracy: 0.05)
        XCTAssertLessThanOrEqual(Motion.islandCollapseDuration, Motion.islandMorphDuration)
    }

    func testTheBarAnswersBeforeTheTailIsOver() throws {
        let answers = Motion.islandCollapseInteractiveDelay
        XCTAssertLessThan(answers, Motion.islandCollapseDuration, "not held back until the spring has stopped")
        // By then the surface is a few points from the bar: within a
        // fortieth of the way, five points a side on the widest panel.
        XCTAssertEqual(closed(at: answers), 1, accuracy: 0.025)
        let widest = Double(NotchMetrics.panelMaxWidth - NotchMetrics.defaultNotchWidth)
        XCTAssertLessThan((1 - closed(at: answers)) * widest / 2, 6)
        // And the panel's content has long been out of sight, so the bar's
        // words are the only thing there to point at.
        let contentGone = try timeClosed(to: 1 - Double(IslandBloom.panelFadeStart))
        XCTAssertLessThan(contentGone, answers - 0.15)
        XCTAssertEqual(IslandBloom.panelOpacity(progress: CGFloat(1 - closed(at: answers))), 0)
    }

    // MARK: - What rides the surface

    func testThePanelsContentArrivesWhileTheSurfaceIsStillOpening() throws {
        XCTAssertEqual(IslandBloom.panelOpacity(progress: 0), 0)
        XCTAssertEqual(IslandBloom.panelOpacity(progress: IslandBloom.panelFadeStart), 0,
                       "not while the surface is still nearly a bar")
        XCTAssertEqual(IslandBloom.panelOpacity(progress: IslandBloom.panelFadeEnd), 1)
        XCTAssertEqual(IslandBloom.panelOpacity(progress: 1.03), 1)
        XCTAssertEqual(IslandBloom.panelBlur(progress: 0), IslandBloom.panelBlur)
        XCTAssertEqual(IslandBloom.panelBlur(progress: IslandBloom.panelFadeStart), IslandBloom.panelBlur,
                       "it starts to appear fully out of focus")
        XCTAssertEqual(IslandBloom.panelBlur(progress: IslandBloom.panelSharpAt), 0)
        XCTAssertEqual(IslandBloom.panelBlur(progress: 1.03), 0)

        // In time: all there with a third of the way still to go, sharp
        // before the surface reaches its edge.
        let opaque = try time(reaching: Double(IslandBloom.panelFadeEnd))
        let sharp = try time(reaching: Double(IslandBloom.panelSharpAt))
        let full = try time(reaching: 0.999)
        XCTAssertLessThan(opaque, sharp)
        XCTAssertLessThan(sharp, full)
        XCTAssertGreaterThan(full - sharp, 0.04, "the last of the growth is read sharp")
    }

    func testTheBarsWordsAreGoneFirst() throws {
        XCTAssertEqual(IslandBloom.barOpacity(progress: 0), 1)
        XCTAssertEqual(IslandBloom.barBlur(progress: 0), 0)
        XCTAssertEqual(IslandBloom.barOpacity(progress: IslandBloom.barGoneAt), 0)
        XCTAssertEqual(IslandBloom.barOpacity(progress: 1.03), 0)

        // The two are never on the surface together: the panel's content
        // starts where the bar's words end.
        XCTAssertEqual(IslandBloom.panelOpacity(progress: IslandBloom.barGoneAt), 0)
        // By the time it is all there, the surface's sides have passed its
        // own margins, so none of it is cut off: the widest bar leaves 80
        // points a side to open, and the content's margin is 20.
        XCTAssertLessThan((1 - IslandBloom.panelFadeEnd) * 80, 20)
        // And they are gone early, in about the first hundred milliseconds.
        XCTAssertLessThan(try time(reaching: Double(IslandBloom.barGoneAt)), 0.12)
    }

    func testReduceMotionOnlyFades() {
        // `moves: false` maps progress straight to opacity; nothing else.
        XCTAssertEqual(IslandBloom.ramp(0.5, from: 0, to: 1), 0.5)
        XCTAssertEqual(IslandBloom.ramp(-1, from: 0, to: 1), 0)
        XCTAssertEqual(IslandBloom.ramp(2, from: 0, to: 1), 1)
    }
}
