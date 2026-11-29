import AppKit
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
        // The plus stays: the owner tried a full block and a disc on
        // 2026-11-25 and asked for it back.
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
        let flow = PixelSpriteWave.working
        let first = PixelSpriteWave.brightness(of: flow, cell: 0, time: 0.2)
        let lagged = PixelSpriteWave.brightness(of: flow, cell: 5, time: 0.2 + flow.delays[5]!)
        XCTAssertEqual(first, lagged, accuracy: 0.0001)
    }

    /// Contract v7.2.89: the block's four outer corners round as a notch's
    /// lower corners do, and only those four.
    func testTheBlocksOuterCornersRoundAsTheNotchsDo() {
        XCTAssertEqual(PixelSpriteWave.outerCornerRatio, 8.4 / 32, accuracy: 0.0001)
        XCTAssertEqual(PixelSpriteWave.outerCornerRadius(forSide: 13), 3.41, accuracy: 0.01, "on the island")
        XCTAssertEqual(PixelSpriteWave.outerCornerRadius(forSide: 12), 3.15, accuracy: 0.01, "on the tile's badge")
        XCTAssertEqual(Set(PixelSpriteWave.outerCorners.keys), [0, 2, 6, 8])
        XCTAssertEqual(Set(PixelSpriteWave.outerCorners.values.map(\.rawValue)).count, 4,
                       "each corner cell rounds a different corner")
        XCTAssertLessThan(PixelSpriteWave.outerCornerRadius(forSide: 13), 13.0 / 3,
                          "a corner never rounds past its own cell")
    }

    /// The drawn block: at each outer corner the very tip is empty while the
    /// cell's middle and its inner corner stay lit, and the centre is square.
    @MainActor
    func testTheDrawnBlockIsEmptyAtItsOuterTipsOnly() throws {
        let side: CGFloat = 13
        let view = PixelSpriteLayerView()
        view.frame = NSRect(x: 0, y: 0, width: side, height: side)
        view.apply(.init(ramp: BarState.failed.spriteRamp, flow: PixelSpriteWave.idle, size: side, isAnimated: false))
        view.layout()
        let layer = try XCTUnwrap(view.layer)
        let scale = 8
        let width = Int(side) * scale
        var data = [UInt8](repeating: 0, count: width * width * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: width, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            layer.render(in: context)
        }
        func alpha(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
            data[(Int(y * CGFloat(scale)) * width + Int(x * CGFloat(scale))) * 4 + 3]
        }
        let tip: CGFloat = 0.3, cell = side / 3
        for (x, y) in [(tip, tip), (side - tip, tip), (tip, side - tip), (side - tip, side - tip)] {
            XCTAssertEqual(alpha(x, y), 0, "the outer tip at (\(x), \(y)) is rounded away")
        }
        for (x, y) in [(cell / 2, cell / 2), (cell - tip, cell - tip), (side - cell + tip, side - cell + tip)] {
            XCTAssertGreaterThan(alpha(x, y), 200, "the corner cell's middle and inner corner stay lit")
        }
        for (x, y) in [(cell + tip, cell + tip), (cell * 2 - tip, cell * 2 - tip), (side / 2, tip)] {
            XCTAssertGreaterThan(alpha(x, y), 200, "the centre and the edge cells stay square")
        }
    }
}
