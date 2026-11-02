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

    func testWorkingLoopChangesEveryFrameAndEachFrameIsOneBlob() {
        let frames = PixelSpriteFrames.working
        XCTAssertGreaterThanOrEqual(frames.count, 8)
        for index in frames.indices {
            let next = frames[(index + 1) % frames.count]
            XCTAssertNotEqual(frames[index], next, "a held frame reads as a stall")
            let lit = frames[index].enumerated().filter { $0.element >= 2 }.map(\.offset)
            XCTAssertTrue((4...8).contains(lit.count),
                          "frame \(index) lights \(lit.count) cells; the reference blob is never a dot nor the whole square")
            XCTAssertTrue(isConnected(lit), "frame \(index) scatters its lit cells; the reference sprite is one solid shape")
        }
    }

    /// Lit cells must touch edge to edge, the way the reference's blocks,
    /// Ls and Cs do.
    private func isConnected(_ cells: [Int]) -> Bool {
        guard let first = cells.first else { return false }
        var seen: Set<Int> = [first]
        var frontier = [first]
        let lit = Set(cells)
        while let cell = frontier.popLast() {
            let row = cell / 3, column = cell % 3
            for (dr, dc) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let r = row + dr, c = column + dc
                guard (0..<3).contains(r), (0..<3).contains(c) else { continue }
                let neighbour = r * 3 + c
                if lit.contains(neighbour), seen.insert(neighbour).inserted { frontier.append(neighbour) }
            }
        }
        return seen.count == lit.count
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
