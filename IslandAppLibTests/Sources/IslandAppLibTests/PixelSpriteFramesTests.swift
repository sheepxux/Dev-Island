import XCTest
@testable import IslandAppLib

/// The sprite's frames are authored data; these keep them well formed and
/// keep the loop reading as motion rather than a stuck or blinking mark.
final class PixelSpriteFramesTests: XCTestCase {
    func testEveryFrameHasNineCellsOnValidLevels() {
        for state in [BarState.idle, .running, .waiting, .completed, .failed] {
            for frame in PixelSpriteFrames.frames(for: state) {
                XCTAssertEqual(frame.count, 9)
                XCTAssertTrue(frame.allSatisfy { (0..<PixelSpriteFrames.levels.count).contains($0) })
            }
        }
        XCTAssertEqual(PixelSpriteFrames.levels.first, 0)
        XCTAssertEqual(PixelSpriteFrames.levels.last, 1)
        XCTAssertEqual(PixelSpriteFrames.levels, PixelSpriteFrames.levels.sorted())
    }

    func testWorkingLoopChangesEveryFrameAndKeepsACluster() {
        let frames = PixelSpriteFrames.working
        XCTAssertGreaterThanOrEqual(frames.count, 8)
        for index in frames.indices {
            let next = frames[(index + 1) % frames.count]
            XCTAssertNotEqual(frames[index], next, "a held frame reads as a stall")
            let bright = frames[index].filter { $0 == 3 }.count
            XCTAssertTrue((2...5).contains(bright), "frame \(index) lights \(bright) cells at full; a cluster, not a flash or a blank")
        }
    }

    func testStatesThatHoldStillHaveOneFrameAndNoClock() {
        for state in [BarState.idle, .completed, .failed] {
            XCTAssertEqual(PixelSpriteFrames.frames(for: state).count, 1)
            XCTAssertEqual(PixelSpriteFrames.frameDuration(for: state), 0)
        }
        XCTAssertGreaterThan(PixelSpriteFrames.frameDuration(for: .waiting), PixelSpriteFrames.frameDuration(for: .running),
                             "waiting pulses slower than work")
    }

    func testRestingFrameIsTheBrightestOfTheLoop() {
        let resting = PixelSpriteFrames.restingFrame(for: .waiting)
        XCTAssertEqual(resting, [2, 3, 2, 3, 3, 3, 2, 3, 2])
        XCTAssertEqual(PixelSpriteFrames.restingFrame(for: .completed), PixelSpriteFrames.completed)
    }
}
