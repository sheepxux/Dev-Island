import XCTest
@testable import IslandAppLib

/// The sprite's flows are authored data fitted to the reference clip;
/// these keep them well formed and keep each loop reading as its own
/// travelling light rather than a blink.
final class PixelSpriteWaveTests: XCTestCase {
    private let work: [(IslandLiveTint, PixelSpriteWave.Flow)] = [
        (.thinking, PixelSpriteWave.thinking),
        (.reading, PixelSpriteWave.reading),
        (.making, PixelSpriteWave.making),
        (.running, PixelSpriteWave.running),
    ]

    func testEveryFlowHasNineCellsAndDelaysInsideItsPeriod() {
        let all = work.map(\.1) + [PixelSpriteWave.waiting, PixelSpriteWave.completed,
                                   PixelSpriteWave.failed, PixelSpriteWave.idle]
        for flow in all {
            XCTAssertEqual(flow.delays.count, 9)
            XCTAssertTrue((0...1).contains(flow.floor))
            for delay in flow.delays.compactMap({ $0 }) {
                XCTAssertGreaterThanOrEqual(delay, 0)
                if !flow.isStill { XCTAssertLessThan(delay, flow.period, "a lag past the period is the same lag again") }
            }
        }
    }

    func testEachKindOfWorkTravelsItsOwnWayAndLightsEveryCell() {
        for (tint, flow) in work {
            XCTAssertEqual(PixelSpriteWave.flow(for: .running, tint: tint), flow)
            XCTAssertGreaterThan(flow.period, 0)
            XCTAssertTrue(flow.delays.allSatisfy { $0 != nil }, "\(tint) leaves cells dark")
            XCTAssertEqual(flow.floor, 0, "\(tint): the trough is nearly black, as in the reference")
            XCTAssertGreaterThan(Set(flow.delays.compactMap { $0 }).count, 2, "\(tint) blinks instead of travelling")
        }
        XCTAssertEqual(Set(work.map { $0.1.delays }).count, work.count, "every kind of work flows differently")
    }

    func testThinkingEntersAtTheBottomRightAndLeavesAtTheTopLeft() {
        let delays = PixelSpriteWave.thinking.delays.map { $0! }
        XCTAssertEqual(delays[8], 0)
        XCTAssertEqual(delays.max(), delays[0])
        for row in 0..<3 {
            XCTAssertGreaterThan(delays[row * 3], delays[row * 3 + 2], "light reaches the right column first")
        }
    }

    func testReadingRunsDownRowsAndACommandSweepsAcrossColumns() {
        let reading = PixelSpriteWave.reading.delays.map { $0! }
        for row in 0..<3 {
            XCTAssertEqual(Set(reading[row * 3..<row * 3 + 3]).count, 1, "a whole row lights together")
        }
        XCTAssertLessThan(reading[0], reading[3])
        XCTAssertLessThan(reading[3], reading[6])

        let running = PixelSpriteWave.running.delays.map { $0! }
        for column in 0..<3 {
            XCTAssertEqual(Set([running[column], running[3 + column], running[6 + column]]).count, 1)
        }
        XCTAssertLessThan(running[0], running[1])
        XCTAssertLessThan(running[1], running[2])
    }

    func testWaitingNeverGoesDarkAndIsSlowerThanAnyWork() {
        let waiting = PixelSpriteWave.waiting
        XCTAssertGreaterThan(waiting.floor, 0)
        XCTAssertEqual(waiting.delays[4], 0, "the pulse starts at the centre")
        XCTAssertGreaterThan(waiting.period, work.map { $0.1.period }.max()!)
    }

    func testStillStatesHoldTheirSignatures() {
        XCTAssertTrue(PixelSpriteWave.completed.isStill)
        XCTAssertTrue(PixelSpriteWave.failed.isStill)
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
