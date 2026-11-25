import XCTest
@testable import IslandAppLib

/// The sprite's flows are authored data fitted to the reference clip;
/// these keep them well formed and keep the states apart: work goes round
/// the block, waiting pulses, done holds still.
final class PixelSpriteWaveTests: XCTestCase {
    func testEveryFlowHasNineCellsAndDelaysInsideItsPeriod() {
        let all = [PixelSpriteWave.working, PixelSpriteWave.waiting,
                   PixelSpriteWave.completed, PixelSpriteWave.failed, PixelSpriteWave.idle]
        for flow in all {
            XCTAssertEqual(flow.delays.count, 9)
            XCTAssertTrue((0...1).contains(flow.floor))
            for delay in flow.delays.compactMap({ $0 }) {
                XCTAssertGreaterThanOrEqual(delay, 0)
                if !flow.isStill { XCTAssertLessThan(delay, flow.period, "a lag past the period is the same lag again") }
            }
        }
    }

    func testThoughtAndEveryToolShareTheOneWorkingFlow() {
        for tint in [IslandLiveTint.thinking, .reading, .making, .running] {
            XCTAssertEqual(PixelSpriteWave.flow(for: .running, tint: tint), PixelSpriteWave.working,
                           "\(tint): work moves alike, and the hue is the state's")
        }
        let flow = PixelSpriteWave.working
        XCTAssertGreaterThan(flow.period, 0)
        XCTAssertTrue(flow.delays.allSatisfy { $0 != nil }, "work lights every cell")
        XCTAssertEqual(flow.floor, 0, "the trough is nearly black, as in the reference")
    }

    func testWorkGoesRoundTheBlockClockwise() {
        // The owner's "转圈": the light visits the eight outer cells in
        // order, an eighth of the loop apart, and comes back to the start.
        let flow = PixelSpriteWave.working
        let ring = PixelSpriteWave.ringOrder
        XCTAssertEqual(ring, [0, 1, 2, 5, 8, 7, 6, 3], "top row, down the right, back along the bottom, up the left")
        let delays = ring.map { flow.delays[$0]! }
        XCTAssertEqual(delays[0], 0)
        for step in 1..<ring.count {
            XCTAssertEqual(delays[step] - delays[step - 1], flow.period / 8, accuracy: 0.0001, "an even pace")
        }
        XCTAssertEqual(flow.period - delays[7], flow.period / 8, accuracy: 0.0001, "and round again without a jump")
        XCTAssertEqual(flow.delays[4], flow.delays[2], "the centre keeps time with the top-right corner")
    }

    func testAboutFiveOuterCellsAreLitAndThreeAreDarkSoTheNotchIsWhatTurns() {
        let flow = PixelSpriteWave.working
        for step in 0..<8 {
            let time = Double(step) * flow.period / 8
            let lit = PixelSpriteWave.ringOrder.filter { PixelSpriteWave.brightness(of: flow, cell: $0, time: time) > 0.5 }
            let dark = PixelSpriteWave.ringOrder.filter { PixelSpriteWave.brightness(of: flow, cell: $0, time: time) < 0.05 }
            XCTAssertTrue((3...5).contains(lit.count), "step \(step): \(lit.count) lit")
            XCTAssertTrue((2...4).contains(dark.count), "step \(step): \(dark.count) dark")
            // The lit cells sit next to one another on the ring: an arc, not a scatter.
            let positions = lit.map { PixelSpriteWave.ringOrder.firstIndex(of: $0)! }.sorted()
            let gaps = zip(positions, positions.dropFirst() + [positions[0] + 8]).map { $1 - $0 }
            XCTAssertEqual(gaps.filter { $0 > 1 }.count, 1, "step \(step): one arc")
        }
    }

    func testWaitingNeverGoesDarkAndIsSlowerThanWork() {
        let waiting = PixelSpriteWave.waiting
        XCTAssertEqual(PixelSpriteWave.flow(for: .waiting, tint: .reading), waiting)
        XCTAssertGreaterThan(waiting.floor, 0)
        XCTAssertEqual(waiting.delays[4], 0, "the pulse starts at the centre")
        XCTAssertGreaterThan(waiting.period, PixelSpriteWave.working.period)
    }

    func testDoneAndFailedHoldStillOnTheirSignatures() {
        XCTAssertTrue(PixelSpriteWave.completed.isStill)
        XCTAssertTrue(PixelSpriteWave.failed.isStill)
        XCTAssertEqual(PixelSpriteWave.flow(for: .completed, tint: .making), PixelSpriteWave.completed)
        XCTAssertEqual(PixelSpriteWave.flow(for: .failed, tint: .making), PixelSpriteWave.failed)
        // Done is the whole block lit and cut round (the owner, 2026-11-25:
        // "不要十字了吧，要全满的9宫格", then "是不是做成圆形更好？"); failed
        // keeps its X.
        XCTAssertEqual(PixelSpriteWave.completed.delays.map { $0 != nil }, Array(repeating: true, count: 9))
        XCTAssertEqual(PixelSpriteWave.failed.delays.map { $0 != nil }, [true, false, true, false, true, false, true, false, true])
        XCTAssertEqual(PixelSpriteWave.brightness(of: PixelSpriteWave.completed, cell: 4, time: 0.37), 1)
        for cell in 0..<9 {
            XCTAssertEqual(PixelSpriteWave.brightness(of: PixelSpriteWave.completed, cell: cell, time: 0.37), 1)
        }
        XCTAssertEqual(PixelSpriteWave.tonePosition(of: PixelSpriteWave.completed, brightness: 1), 1, "every cell rests on the light step")
        XCTAssertEqual(PixelSpriteWave.brightness(of: PixelSpriteWave.failed, cell: 1, time: 0.37), 0)
        XCTAssertTrue(PixelSpriteWave.completed.isRound, "a disc, not a square")
        for flow in [PixelSpriteWave.working, PixelSpriteWave.waiting, PixelSpriteWave.failed, PixelSpriteWave.idle] {
            XCTAssertFalse(flow.isRound, "only done is round: the others keep their square pixels")
        }
    }

    func testWaveHoldsBrightAndDarkPlateausAndSlidesBetweenThem() {
        let samples = (0..<100).map { PixelSpriteWave.brightness(phase: Double($0) / 100) }
        XCTAssertEqual(samples[0], 1, accuracy: 0.001)
        XCTAssertEqual(samples[50], 0, accuracy: 0.001)
        XCTAssertGreaterThan(samples.filter { $0 > 0.98 }.count, 20, "a bright plateau, a third of the loop")
        XCTAssertGreaterThan(samples.filter { $0 < 0.02 }.count, 15, "a dark plateau")
        XCTAssertTrue(samples.allSatisfy { (0...1).contains($0) })
        for index in 0..<49 {
            XCTAssertGreaterThanOrEqual(samples[index], samples[index + 1], "falls monotonically through the first half")
        }
    }

    func testCellsLagByTheirDelay() {
        let flow = PixelSpriteWave.working
        let first = PixelSpriteWave.brightness(of: flow, cell: 0, time: 0.2)
        let lagged = PixelSpriteWave.brightness(of: flow, cell: 5, time: 0.2 + flow.delays[5]!)
        XCTAssertEqual(first, lagged, accuracy: 0.0001)
    }
}
