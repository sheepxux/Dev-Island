import AppKit
import QuartzCore
import XCTest
@testable import IslandAppLib

/// The state glyph's loop runs on the compositor, so it is checked the way
/// the compositor would draw it: the layer's clock is stopped and scrubbed
/// through one period, and the presentation copy is read at each phase.
@MainActor
final class IslandStateGlyphMotionTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        super.tearDown()
    }

    /// A glyph in an offscreen window: only a committed layer tree has a
    /// presentation copy to read.
    private func scrubbedGlyph(_ kind: IslandStateGlyphKind, animated: Bool = true,
                               color: NSColor = .systemOrange) -> (IslandStateGlyphLayerView, CALayer)
    {
        _ = NSApplication.shared
        let height = IslandBarMetrics.markSize
        let frame = NSRect(x: 0, y: 0, width: IslandStateGlyph.width(forHeight: height), height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = IslandStateGlyphLayerView(frame: frame)
        window.contentView = view
        windows.append(window)
        let layer = view.glyphLayer
        view.wallClock = { 0 }
        layer.speed = 0
        layer.timeOffset = 0
        view.apply(.init(kind: kind, color: color, height: height, isAnimated: animated))
        CATransaction.flush()
        return (view, layer)
    }

    private func presentation(of layer: CALayer, atPhase phase: Double, period: TimeInterval,
                              file: StaticString = #filePath, line: UInt = #line) throws -> CALayer {
        layer.timeOffset = phase * period
        CATransaction.flush()
        return try XCTUnwrap(layer.presentation(), "the model layer would hide a loop that never runs",
                             file: file, line: line)
    }

    func testEveryLoopHasOneMoreKeyTimeThanValues() {
        for kind in [IslandStateGlyphKind.question, .cursor, .exclamation] {
            let motion = IslandStateGlyphLayerView.motion(for: kind, cell: 3)
            XCTAssertEqual(motion.calculationMode, .discrete)
            XCTAssertEqual(motion.keyTimes?.count, (motion.values?.count ?? 0) + 1,
                           "discrete key times bound each value's span")
            XCTAssertEqual(motion.keyTimes?.first, 0)
            XCTAssertEqual(motion.keyTimes?.last, 1)
            XCTAssertEqual(motion.repeatCount, kind.repeatCount)
            XCTAssertLessThanOrEqual(motion.preferredFrameRateRange.maximum, 15, "steps need no full-rate frames")
        }
    }

    func testOnlyWaitingLoopsForAsLongAsItLasts() {
        XCTAssertEqual(IslandStateGlyphKind.question.repeatCount, .infinity)
        for kind in [IslandStateGlyphKind.cursor, .exclamation] {
            let span = try? XCTUnwrap(kind.loopSpan)
            XCTAssertEqual(span, 30)
            XCTAssertEqual(kind.repeatCount, kind.repeatCount.rounded(), "whole loops: it ends lit")
            XCTAssertGreaterThanOrEqual(Double(kind.repeatCount) * kind.period, 30)
            XCTAssertTrue(IslandStateGlyphLayerView.motion(for: kind, cell: 3).isRemovedOnCompletion,
                          "then the loop is gone and the glyph rests on its model value")
        }
    }

    func testTheGlyphRestsLitOnceItsLoopsAreDone() throws {
        let (view, layer) = scrubbedGlyph(.cursor)
        defer { view.stopAnimations() }
        let period = IslandStateGlyphKind.cursor.period
        let loops = Double(IslandStateGlyphKind.cursor.repeatCount)
        XCTAssertEqual(try presentation(of: layer, atPhase: loops - 0.25, period: period).opacity, 0, "still blinking")
        XCTAssertEqual(try presentation(of: layer, atPhase: loops + 0.75, period: period).opacity, 1, "at rest, lit")
    }

    func testTheCursorBlinksOnThenOff() throws {
        let (view, layer) = scrubbedGlyph(.cursor)
        defer { view.stopAnimations() }
        XCTAssertNotNil(layer.animation(forKey: IslandStateGlyphLayerView.motionKey))
        let period = IslandStateGlyphKind.cursor.period
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.1, period: period).opacity, 1)
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.45, period: period).opacity, 1)
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.55, period: period).opacity, 0, "off for the second half")
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.95, period: period).opacity, 0)
        XCTAssertEqual(try presentation(of: layer, atPhase: 1.1, period: period).opacity, 1, "and on again: it loops")
    }

    func testTheQuestionMarkRisesAPixelAndSettles() throws {
        let (view, layer) = scrubbedGlyph(.question)
        defer { view.stopAnimations() }
        let period = IslandStateGlyphKind.question.period
        let cell = IslandBarMetrics.markSize / 5
        func lift(_ phase: Double) throws -> CGFloat {
            -(try presentation(of: layer, atPhase: phase, period: period).value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0)
        }
        XCTAssertEqual(try lift(0.2), 0, accuracy: 0.01)
        XCTAssertEqual(try lift(0.6), cell, accuracy: 0.6, "one pixel up, in a discrete step")
        XCTAssertEqual(try lift(0.9), 0, accuracy: 0.01)
    }

    func testTheExclamationDimsAndReturns() throws {
        let (view, layer) = scrubbedGlyph(.exclamation)
        defer { view.stopAnimations() }
        let period = IslandStateGlyphKind.exclamation.period
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.2, period: period).opacity, 1)
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.6, period: period).opacity, 0.45, accuracy: 0.01)
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.9, period: period).opacity, 1)
    }

    func testALayoutPassKeepsTheLoopRunning() throws {
        let (view, layer) = scrubbedGlyph(.cursor)
        defer { view.stopAnimations() }
        let before = try XCTUnwrap(layer.animation(forKey: IslandStateGlyphLayerView.motionKey))
        layer.timeOffset = 0.3
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        let after = try XCTUnwrap(layer.animation(forKey: IslandStateGlyphLayerView.motionKey))
        XCTAssertEqual(after.beginTime, before.beginTime, "the same size: the loop is not restarted")
    }

    func testTheLoopKeepsStepWithTheWallClock() throws {
        _ = NSApplication.shared
        let height = IslandBarMetrics.markSize
        let frame = NSRect(x: 0, y: 0, width: IslandStateGlyph.width(forHeight: height), height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let view = IslandStateGlyphLayerView(frame: frame)
        window.contentView = view
        let period = IslandStateGlyphKind.cursor.period
        // Three quarters into a loop by the wall clock: the cursor is off
        // the moment it appears, as every other glyph's cursor would be.
        view.wallClock = { 10 * period + 0.75 * period }
        view.glyphLayer.speed = 0
        view.glyphLayer.timeOffset = 0
        view.apply(.init(kind: .cursor, color: .systemGreen, height: height, isAnimated: true))
        CATransaction.flush()
        defer { view.stopAnimations() }
        XCTAssertEqual(try presentation(of: view.glyphLayer, atPhase: 0, period: period).opacity, 0)
        XCTAssertEqual(try presentation(of: view.glyphLayer, atPhase: 0.3, period: period).opacity, 1,
                       "and on again where the next loop begins")
    }

    func testAStillGlyphHasNoLoop() throws {
        let (view, layer) = scrubbedGlyph(.cursor, animated: false)
        XCTAssertNil(layer.animation(forKey: IslandStateGlyphLayerView.motionKey),
                     "Reduce Motion and a morphing silhouette hold the glyph still")
        XCTAssertEqual(try presentation(of: layer, atPhase: 0.75, period: 1).opacity, 1, "and visible")
        view.stopAnimations()
    }

    func testDrawnPixelsMatchTheGrid() throws {
        for kind in [IslandStateGlyphKind.question, .cursor, .exclamation] {
            let (view, layer) = scrubbedGlyph(kind, animated: false)
            XCTAssertEqual(layer.sublayers?.count, kind.cells.filter { $0 }.count)
            view.stopAnimations()
        }
    }

    /// Frames of each loop, eight per period, for reading by eye. Written
    /// only when `DEV_ISLAND_VISUAL_SNAPSHOT_DIR` is set.
    func testCaptureGlyphFrames() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_VISUAL_SNAPSHOT_DIR"],
              !path.isEmpty else { return }
        let kinds: [(IslandStateGlyphKind, NSColor)] = [
            (.question, NSColor(Palette.stateWaiting)),
            (.cursor, NSColor(Palette.stateCompleted)),
            (.exclamation, NSColor(Palette.stateFailed)),
        ]
        let frames = 8
        let scale: CGFloat = 4
        let cellWidth: CGFloat = 24, rowHeight: CGFloat = 28
        let size = CGSize(width: CGFloat(frames) * cellWidth * scale, height: CGFloat(kinds.count) * rowHeight * scale)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return XCTFail("no bitmap context")
        }
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        context.scaleBy(x: scale, y: scale)
        for (row, entry) in kinds.enumerated() {
            let (view, layer) = scrubbedGlyph(entry.0, color: entry.1)
            for frame in 0..<frames {
                let shown = try presentation(of: layer, atPhase: Double(frame) / Double(frames),
                                         period: entry.0.period)
                context.saveGState()
                // Layer space is flipped (y down); the bitmap is not.
                context.translateBy(x: CGFloat(frame) * cellWidth + 8,
                                    y: CGFloat(kinds.count - row) * rowHeight - 6)
                context.scaleBy(x: 1, y: -1)
                context.setAlpha(CGFloat(shown.opacity))
                let lift = shown.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
                context.translateBy(x: 0, y: lift)
                for pixel in shown.sublayers ?? [] {
                    context.setFillColor(pixel.backgroundColor ?? NSColor.white.cgColor)
                    context.fill(pixel.frame)
                }
                context.restoreGState()
            }
            view.stopAnimations()
        }
        guard let image = context.makeImage() else { return XCTFail("no image") }
        let destination = URL(fileURLWithPath: path).appendingPathComponent("65-state-glyph-frames.png")
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try XCTUnwrap(data).write(to: destination)
    }
}
