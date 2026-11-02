import XCTest
@testable import IslandAppLib

/// The sprite's frames are authored data; these keep them well formed and
/// keep each loop reading as its own motion rather than a stuck or
/// blinking mark.
final class PixelSpriteFramesTests: XCTestCase {
    private let work: [(IslandLiveTint, PixelSpriteFrames.Sequence)] = [
        (.thinking, PixelSpriteFrames.thinking),
        (.reading, PixelSpriteFrames.reading),
        (.making, PixelSpriteFrames.making),
        (.running, PixelSpriteFrames.running),
    ]

    func testEveryFrameHasNineCellsOnValidLevels() {
        let all = work.map(\.1) + [PixelSpriteFrames.waiting, PixelSpriteFrames.completed,
                                   PixelSpriteFrames.failed, PixelSpriteFrames.idle]
        for sequence in all {
            XCTAssertFalse(sequence.frames.isEmpty)
            for frame in sequence.frames {
                XCTAssertEqual(frame.count, 9)
                XCTAssertTrue(frame.allSatisfy { (0..<PixelSpriteFrames.levelCount).contains($0) })
            }
        }
    }

    func testEachKindOfWorkHasItsOwnLoopThatNeverHoldsAFrame() {
        for (tint, sequence) in work {
            XCTAssertEqual(PixelSpriteFrames.sequence(for: .running, tint: tint), sequence)
            XCTAssertGreaterThanOrEqual(sequence.frames.count, 5)
            XCTAssertGreaterThan(sequence.frameDuration, 0)
            for index in sequence.frames.indices {
                let next = sequence.frames[(index + 1) % sequence.frames.count]
                XCTAssertNotEqual(sequence.frames[index], next, "\(tint): a held frame reads as a stall")
            }
        }
        let loops = Set(work.map { $0.1.frames })
        XCTAssertEqual(loops.count, work.count, "every kind of work flows differently")
    }

    func testThinkingFramesAreOneSolidBlobEach() {
        for (index, frame) in PixelSpriteFrames.thinking.frames.enumerated() {
            let lit = frame.enumerated().filter { $0.element >= 2 }.map(\.offset)
            XCTAssertTrue((4...8).contains(lit.count),
                          "frame \(index) lights \(lit.count) cells; the reference blob is never a dot nor the whole square")
            XCTAssertTrue(isConnected(lit), "frame \(index) scatters its lit cells; the reference sprite is one solid shape")
        }
    }

    func testReadingScansDownAndMakingFillsInOrder() {
        for frame in PixelSpriteFrames.reading.frames {
            let rows = (0..<3).map { row in frame[row * 3..<row * 3 + 3] }
            XCTAssertTrue(rows.allSatisfy { Set($0).count == 1 }, "reading lights whole rows")
            XCTAssertEqual(rows.filter { $0.first == 3 }.count, 1, "exactly one row is lit at a time")
        }
        let fill = PixelSpriteFrames.making.frames
        for step in 0..<9 {
            XCTAssertEqual(fill[step][step], 3, "step \(step) lights the newest cell")
            XCTAssertTrue(fill[step][(step + 1)...].allSatisfy { $0 == 0 }, "cells ahead of the cursor stay dark")
        }
    }

    func testStatesThatHoldStillHaveOneFrameAndWaitingIsSlowest() {
        for state in [BarState.idle, .completed, .failed] {
            let sequence = PixelSpriteFrames.sequence(for: state, tint: .thinking)
            XCTAssertEqual(sequence.frames.count, 1)
            XCTAssertEqual(sequence.frameDuration, 0)
        }
        let slowestWork = work.map { $0.1.frameDuration }.max()!
        XCTAssertGreaterThan(PixelSpriteFrames.waiting.frameDuration, slowestWork, "waiting breathes slower than any work")
    }

    func testRestingFrameIsTheBrightestOfTheLoop() {
        XCTAssertEqual(PixelSpriteFrames.restingFrame(of: PixelSpriteFrames.waiting), [3, 3, 3, 3, 2, 3, 3, 3, 3])
        XCTAssertEqual(PixelSpriteFrames.restingFrame(of: PixelSpriteFrames.making), [3, 3, 3, 3, 3, 3, 3, 3, 3])
        XCTAssertEqual(PixelSpriteFrames.restingFrame(of: PixelSpriteFrames.completed), PixelSpriteFrames.completed.frames[0])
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
}
