import XCTest
@testable import IslandAppLib

final class IslandPanelActivityTimingTests: XCTestCase {
    func testLiveEffectsWaitUntilGeometryMorphHasSettled() {
        XCTAssertGreaterThan(
            IslandPanelActivityTiming.liveEffectsDelay,
            Motion.islandMorphDuration
        )
        // And the panel has been taking clicks for a while by then: loops
        // wait for rest, the pointer does not.
        XCTAssertGreaterThan(
            IslandPanelActivityTiming.liveEffectsDelay,
            Motion.islandMorphInteractiveDelay
        )
    }

    func testReducedMotionDoesNotAddASpatialSettleDelay() {
        XCTAssertEqual(
            IslandPanelActivityTiming.liveEffectsDelay(reduceMotion: true),
            0
        )
        XCTAssertEqual(
            IslandPanelActivityTiming.liveEffectsDelay(reduceMotion: false),
            IslandPanelActivityTiming.liveEffectsDelay
        )
    }
}
