import XCTest
@testable import IslandAppLib

/// The sprite's flows are authored data fitted to the reference clip;
/// these keep them well formed and keep the five states apart: thought
/// and a tool call travel differently, waiting pulses, done holds still.
final class PixelSpriteWaveTests: XCTestCase {
    func testEveryFlowHasNineCellsAndDelaysInsideItsPeriod() {
        let all = [PixelSpriteWave.thinking, PixelSpriteWave.tool, PixelSpriteWave.waiting,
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

    func testEveryToolKindSharesOneFlowAndOnlyThoughtDiffers() {
        for tint in [IslandLiveTint.reading, .making, .running] {
            XCTAssertEqual(PixelSpriteWave.flow(for: .running, tint: tint), PixelSpriteWave.tool,
                           "\(tint): every tool moves alike, and the hue is the state's")
        }
        XCTAssertEqual(PixelSpriteWave.flow(for: .running, tint: .thinking), PixelSpriteWave.thinking)
        XCTAssertNotEqual(PixelSpriteWave.thinking.delays, PixelSpriteWave.tool.delays)
        for flow in [PixelSpriteWave.thinking, PixelSpriteWave.tool] {
            XCTAssertGreaterThan(flow.period, 0)
            XCTAssertTrue(flow.delays.allSatisfy { $0 != nil }, "work lights every cell")
            XCTAssertEqual(flow.floor, 0, "the trough is nearly black, as in the reference")
            XCTAssertGreaterThan(Set(flow.delays.compactMap { $0 }).count, 2, "blinks instead of travelling")
        }
    }

    func testThinkingEntersAtTheBottomRightAndLeavesAtTheTopLeft() {
        let delays = PixelSpriteWave.thinking.delays.map { $0! }
        XCTAssertEqual(delays[8], 0)
        XCTAssertEqual(delays.max(), delays[0])
        for row in 0..<3 {
            XCTAssertGreaterThan(delays[row * 3], delays[row * 3 + 2], "light reaches the right column first")
        }
    }

    func testAToolCallSweepsAcrossColumns() {
        let delays = PixelSpriteWave.tool.delays.map { $0! }
        for column in 0..<3 {
            XCTAssertEqual(Set([delays[column], delays[3 + column], delays[6 + column]]).count, 1, "a whole column lights together")
        }
        XCTAssertLessThan(delays[0], delays[1])
        XCTAssertLessThan(delays[1], delays[2])
    }

    func testWaitingNeverGoesDarkAndIsSlowerThanWork() {
        let waiting = PixelSpriteWave.waiting
        XCTAssertEqual(PixelSpriteWave.flow(for: .waiting, tint: .reading), waiting)
        XCTAssertGreaterThan(waiting.floor, 0)
        XCTAssertEqual(waiting.delays[4], 0, "the pulse starts at the centre")
        XCTAssertGreaterThan(waiting.period, max(PixelSpriteWave.thinking.period, PixelSpriteWave.tool.period))
    }

    func testDoneAndFailedHoldStillOnTheirSignatures() {
        XCTAssertTrue(PixelSpriteWave.completed.isStill)
        XCTAssertTrue(PixelSpriteWave.failed.isStill)
        XCTAssertEqual(PixelSpriteWave.flow(for: .completed, tint: .making), PixelSpriteWave.completed)
        XCTAssertEqual(PixelSpriteWave.flow(for: .failed, tint: .making), PixelSpriteWave.failed)
        XCTAssertEqual(PixelSpriteWave.completed.delays.map { $0 != nil }, [false, true, false, true, true, true, false, true, false])
        XCTAssertEqual(PixelSpriteWave.failed.delays.map { $0 != nil }, [true, false, true, false, true, false, true, false, true])
        XCTAssertEqual(PixelSpriteWave.brightness(of: PixelSpriteWave.completed, cell: 4, time: 0.37), 1)
        XCTAssertEqual(PixelSpriteWave.brightness(of: PixelSpriteWave.completed, cell: 0, time: 0.37), 0)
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
        let flow = PixelSpriteWave.thinking
        let first = PixelSpriteWave.brightness(of: flow, cell: 8, time: 0.2)
        let lagged = PixelSpriteWave.brightness(of: flow, cell: 5, time: 0.2 + flow.delays[5]!)
        XCTAssertEqual(first, lagged, accuracy: 0.0001)
    }
}
