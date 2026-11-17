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

    func testTheExpandIsUnhurried() throws {
        XCTAssertEqual(Motion.islandMorphSpring.dampingRatio, 0.75, accuracy: 0.001)
        // The first version covered nine tenths of the way in 175 ms and
        // was called fast. This one takes about half as long again.
        XCTAssertEqual(try time(reaching: 0.5), 0.140, accuracy: 0.012)
        XCTAssertEqual(try time(reaching: 0.9), 0.268, accuracy: 0.015)
    }

    func testThePanelRunsVisiblyPastItsEdgeAndComesBack() throws {
        let peak = try XCTUnwrap(samples.max { $0.position < $1.position })
        // Elastic: about three hundredths of the distance. A hundredth
        // (three points) could not be seen and read as stopping dead.
        XCTAssertGreaterThan(peak.position, 1.02)
        XCTAssertLessThan(peak.position, 1.05, "and well short of a wobble")
        XCTAssertEqual(peak.time, 0.455, accuracy: 0.02)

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

    func testThePanelTakesClicksWhenItFirstReachesFullSize() throws {
        let full = try time(reaching: 0.999)
        XCTAssertEqual(Motion.islandMorphInteractiveDelay, full, accuracy: 0.02)
        XCTAssertLessThan(Motion.islandMorphInteractiveDelay, Motion.islandMorphDuration,
                          "not held back until the spring has stopped")
        // From then on a control is never more than the overshoot away from
        // where it will rest.
        for sample in samples where sample.time >= Motion.islandMorphInteractiveDelay {
            XCTAssertEqual(sample.position, 1, accuracy: 0.03)
        }
        XCTAssertEqual(Motion.islandMorphInteractiveDelay(expanding: true), Motion.islandMorphInteractiveDelay)
        XCTAssertEqual(Motion.islandMorphInteractiveDelay(expanding: false), Motion.islandCollapseDuration)
    }

    func testTheCollapseIsShorterThanTheExpandAndHasNoBounce() {
        XCTAssertLessThan(Motion.islandCollapseDuration, Motion.islandMorphResponse)
        // A bar narrower than the notch it returns to would show the notch.
        let collapse = Spring(duration: Motion.islandCollapseDuration, bounce: 0)
        let lowest = stride(from: 0.0, through: 1.5, by: 1.0 / 240)
            .map { collapse.value(target: 0.0, initialVelocity: 0.0, time: $0) + 1 }
            .min() ?? 0
        XCTAssertGreaterThanOrEqual(lowest, 0.9999)
    }

    // MARK: - What rides the surface

    func testThePanelsContentIsTheSizeOfTheSurfaceAllTheWay() {
        let bar: CGFloat = 260
        let panel: CGFloat = 420
        let resting = bar / panel
        // Printed on the surface: at every moment the content is as wide,
        // relative to its own width, as the surface is relative to the panel.
        for sample in samples {
            let progress = CGFloat(sample.position)
            let surface = bar + (panel - bar) * progress
            XCTAssertEqual(
                IslandBloom.panelScale(progress: progress, resting: resting),
                surface / panel,
                accuracy: 0.0001
            )
        }
        XCTAssertEqual(IslandBloom.panelScale(progress: 0, resting: resting), resting, accuracy: 0.0001)
        XCTAssertEqual(IslandBloom.panelScale(progress: 1, resting: resting), 1, accuracy: 0.0001)
        // It goes past its size with the surface, and comes back with it.
        XCTAssertGreaterThan(IslandBloom.panelScale(progress: 1.028, resting: resting), 1)
        // A spring thrown backwards never turns the content inside out.
        XCTAssertEqual(IslandBloom.panelScale(progress: -0.2, resting: resting), resting, accuracy: 0.0001)
    }

    func testThePanelsContentArrivesWhileTheSurfaceIsStillOpening() throws {
        XCTAssertEqual(IslandBloom.panelOpacity(progress: 0), 0)
        XCTAssertEqual(IslandBloom.panelOpacity(progress: IslandBloom.panelFadeStart), 0,
                       "not while the surface is still nearly a bar")
        XCTAssertEqual(IslandBloom.panelOpacity(progress: IslandBloom.panelFadeEnd), 1)
        XCTAssertEqual(IslandBloom.panelOpacity(progress: 1.03), 1)
        XCTAssertEqual(IslandBloom.panelBlur(progress: 0), IslandBloom.panelBlur)
        XCTAssertEqual(IslandBloom.panelBlur(progress: IslandBloom.panelSharpAt), 0)
        XCTAssertEqual(IslandBloom.panelBlur(progress: 1.03), 0)

        // In time: all there with a third of the way still to go, sharp
        // before the surface reaches its edge.
        let opaque = try time(reaching: Double(IslandBloom.panelFadeEnd))
        let sharp = try time(reaching: Double(IslandBloom.panelSharpAt))
        let full = try time(reaching: 0.999)
        XCTAssertLessThan(opaque, sharp)
        XCTAssertLessThan(sharp, full)
        XCTAssertGreaterThan(full - sharp, 0.06, "the last of the growth is read sharp")
    }

    func testTheBarsWordsGrowWithTheSurfaceAndAreGoneFirst() throws {
        let zoom: CGFloat = 420 / 260
        XCTAssertEqual(IslandBloom.barScale(progress: 0, zoom: zoom), 1)
        XCTAssertEqual(IslandBloom.barScale(progress: 1, zoom: zoom), zoom, accuracy: 0.0001)
        XCTAssertEqual(IslandBloom.barOpacity(progress: 0), 1)
        XCTAssertEqual(IslandBloom.barBlur(progress: 0), 0)
        XCTAssertEqual(IslandBloom.barOpacity(progress: IslandBloom.barGoneAt), 0)
        XCTAssertEqual(IslandBloom.barOpacity(progress: 1.03), 0)

        // The two never sit on the surface together at strength: when the
        // bar's words are gone the panel's content is under half there.
        XCTAssertLessThan(IslandBloom.panelOpacity(progress: IslandBloom.barGoneAt), 0.5)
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
