import AppKit
import QuartzCore
import SwiftUI

/// The live island's mark: a 3×3 cluster of square pixels that animates
/// the way pixel art does, in discrete frames, never by easing. Each cell
/// is lit at one of four levels, and a level is a colour from the state's
/// ramp rather than an opacity: the dim cells are a deep, saturated tone,
/// the bright ones a near-white core fading to the main tone at the cell's
/// edge, with a bloom past the lit edges. Every kind of work has its own
/// flow: thought re-forms a blob, reading scans down, editing fills in,
/// a command sweeps across, waiting breathes.
///
/// Frames are authored, not random, so the loop is identical for every
/// mark and every launch, and the pure frame data is testable.
enum PixelSpriteFrames {
    /// One frame: nine levels, row-major. 0 is off; 1 is the deep shadow
    /// tone; 2 the main tone; 3 the lit core.
    typealias Frame = [Int]
    static let levelCount = 4

    /// A sequence and the time each frame holds.
    struct Sequence: Equatable {
        let frames: [Frame]
        let frameDuration: TimeInterval
    }

    /// Thought: a small creature of touching cells, ears and a body, that
    /// crouches, hops, leans and settles, re-forming every frame the way the
    /// reference sprite does. Four frames of a 30 fps clip per shape.
    static let thinking = Sequence(frames: [
        [3, 0, 3, 2, 3, 2, 3, 3, 3],
        [0, 0, 0, 3, 0, 3, 3, 3, 3],
        [3, 0, 3, 3, 3, 3, 2, 3, 2],
        [0, 3, 0, 3, 3, 3, 3, 2, 3],
        [3, 3, 3, 3, 0, 3, 3, 3, 3],
        [0, 3, 3, 3, 3, 0, 3, 3, 3],
        [3, 3, 0, 0, 3, 3, 3, 3, 3],
        [3, 0, 3, 3, 3, 3, 0, 3, 0],
        [0, 0, 0, 2, 3, 2, 3, 3, 3],
        [0, 3, 0, 2, 3, 2, 3, 3, 3],
        [3, 3, 3, 3, 3, 3, 0, 2, 0],
        [2, 3, 2, 3, 3, 3, 3, 0, 3],
    ], frameDuration: 0.13)

    /// Reading: a lit row scans down the square and wraps, the row above
    /// it still warm, the way eyes move down a file.
    static let reading = Sequence(frames: [
        [3, 3, 3, 2, 2, 2, 1, 1, 1],
        [2, 2, 2, 3, 3, 3, 2, 2, 2],
        [1, 1, 1, 2, 2, 2, 3, 3, 3],
        [2, 2, 2, 1, 1, 1, 3, 3, 3],
        [3, 3, 3, 1, 1, 1, 2, 2, 2],
    ], frameDuration: 0.12)

    /// Making: cells fill in one by one in reading order, the newest lit,
    /// then the finished square flashes and clears to start again.
    static let making = Sequence(frames: [
        [3, 0, 0, 0, 0, 0, 0, 0, 0],
        [2, 3, 0, 0, 0, 0, 0, 0, 0],
        [2, 2, 3, 0, 0, 0, 0, 0, 0],
        [2, 2, 2, 3, 0, 0, 0, 0, 0],
        [2, 2, 2, 2, 3, 0, 0, 0, 0],
        [2, 2, 2, 2, 2, 3, 0, 0, 0],
        [2, 2, 2, 2, 2, 2, 3, 0, 0],
        [2, 2, 2, 2, 2, 2, 2, 3, 0],
        [2, 2, 2, 2, 2, 2, 2, 2, 3],
        [3, 3, 3, 3, 3, 3, 3, 3, 3],
        [1, 1, 1, 1, 1, 1, 1, 1, 1],
    ], frameDuration: 0.1)

    /// A command running: a lit column sweeps left to right with a warm
    /// trail, the pace of a progress indicator.
    static let running = Sequence(frames: [
        [3, 1, 0, 3, 1, 0, 3, 1, 0],
        [2, 3, 1, 2, 3, 1, 2, 3, 1],
        [1, 2, 3, 1, 2, 3, 1, 2, 3],
        [0, 1, 2, 0, 1, 2, 0, 1, 2],
        [1, 0, 1, 1, 0, 1, 1, 0, 1],
    ], frameDuration: 0.09)

    /// Waiting on the user: a ring breathes outward from the centre, slower
    /// and calmer than work, so it asks without flashing.
    static let waiting = Sequence(frames: [
        [1, 1, 1, 1, 3, 1, 1, 1, 1],
        [2, 2, 2, 2, 3, 2, 2, 2, 2],
        [3, 3, 3, 3, 2, 3, 3, 3, 3],
        [2, 2, 2, 2, 1, 2, 2, 2, 2],
        [1, 1, 1, 1, 1, 1, 1, 1, 1],
    ], frameDuration: 0.3)

    /// Resting signatures for the states that hold still.
    static let completed = Sequence(frames: [[1, 3, 1, 3, 3, 3, 1, 3, 1]], frameDuration: 0)
    static let failed = Sequence(frames: [[3, 1, 3, 1, 3, 1, 3, 1, 3]], frameDuration: 0)
    static let idle = Sequence(frames: [[1, 1, 1, 1, 2, 1, 1, 1, 1]], frameDuration: 0)

    static func sequence(for state: BarState, tint: IslandLiveTint) -> Sequence {
        switch state {
        case .running:
            switch tint {
            case .thinking: return thinking
            case .reading: return reading
            case .making: return making
            case .running: return running
            }
        case .waiting: return waiting
        case .completed: return completed
        case .failed: return failed
        case .idle: return idle
        }
    }

    /// Under Reduce Motion, and before a loop starts, the mark rests on the
    /// frame with the most light so the shape is fully legible.
    static func restingFrame(of sequence: Sequence) -> Frame {
        sequence.frames.max { lhs, rhs in lhs.reduce(0, +) < rhs.reduce(0, +) } ?? idle.frames[0]
    }
}

/// The three tones a level is drawn with: the deep shadow for dim cells,
/// the main tone, and the near-white core of a lit cell.
struct PixelSpriteRamp: Equatable {
    let shadow: DotMatrixColor
    let mid: DotMatrixColor
    let high: DotMatrixColor

    init(shadow: Color, mid: Color, high: Color) {
        self.shadow = DotMatrixColor(shadow)
        self.mid = DotMatrixColor(mid)
        self.high = DotMatrixColor(high)
    }
}

/// Compositor-driven pixel sprite. Core Animation owns nine gradient
/// layers whose colours and bloom step through the frames in discrete
/// mode, so the island never re-renders for a frame.
struct PixelSpriteMark: View {
    let state: BarState
    var tint: IslandLiveTint = .thinking
    var ramp: PixelSpriteRamp
    var size: CGFloat
    var isAnimated: Bool = true

    /// Room around the grid for the halo, inside this view's own layer so
    /// no ancestor clips it. The layout footprint stays `size`.
    static func haloInset(for size: CGFloat) -> CGFloat { (size / 3) * 1.5 }

    var body: some View {
        let inset = Self.haloInset(for: size)
        PixelSpriteLayerRepresentable(
            configuration: .init(
                ramp: ramp,
                sequence: PixelSpriteFrames.sequence(for: state, tint: tint),
                size: size,
                isAnimated: isAnimated
            )
        )
        .frame(width: size + 2 * inset, height: size + 2 * inset)
        .padding(-inset)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct PixelSpriteLayerRepresentable: NSViewRepresentable {
    let configuration: PixelSpriteLayerView.Configuration

    func makeNSView(context: Context) -> PixelSpriteLayerView {
        let view = PixelSpriteLayerView()
        view.apply(configuration)
        return view
    }

    func updateNSView(_ nsView: PixelSpriteLayerView, context: Context) {
        nsView.apply(configuration)
    }

    static func dismantleNSView(_ nsView: PixelSpriteLayerView, coordinator: ()) {
        nsView.stopAnimations()
    }
}

final class PixelSpriteLayerView: NSView {
    struct Configuration: Equatable {
        let ramp: PixelSpriteRamp
        let sequence: PixelSpriteFrames.Sequence
        let size: CGFloat
        let isAnimated: Bool
    }

    private static let colorsKey = "dev-island.pixel-sprite.colors"
    private static let glowKey = "dev-island.pixel-sprite.glow"
    private let cells: [CAGradientLayer] = (0..<9).map { _ in
        let layer = CAGradientLayer()
        layer.type = .radial
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1.05, y: 1.05)
        layer.masksToBounds = false
        return layer
    }
    /// One wide, soft halo behind the whole lit shape. Nine per-cell
    /// shadows only give a tight rim; the reference's glow reaches half a
    /// cell out and follows the shape, so this layer's shadow path is the
    /// union of the lit cells and steps with the frames.
    private let glow = CALayer()
    private var configuration: Configuration?
    private var lastSize: CGSize = .zero
    private var cellRects: [CGRect] = Array(repeating: .zero, count: 9)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
        glow.masksToBounds = false
        glow.shadowOffset = .zero
        layer?.addSublayer(glow)
        cells.forEach { layer?.addSublayer($0) }
    }

    convenience init() {
        self.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        updateGeometry()
    }

    func apply(_ newConfiguration: Configuration) {
        guard configuration != newConfiguration else { return }
        configuration = newConfiguration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.shadowColor = newConfiguration.ramp.mid.cgColor
        updateGeometry()
        installFrameAnimations()
        CATransaction.commit()
    }

    func stopAnimations() {
        cells.forEach { $0.removeAnimation(forKey: Self.colorsKey) }
        glow.removeAnimation(forKey: Self.glowKey)
    }

    /// Cells are square and touch: the blob reads as one lit shape whose
    /// internal tones give it texture, not as nine dots. The bloom spills
    /// past a lit cell by most of a cell, so lit edges glow into the black.
    private func updateGeometry() {
        guard let configuration, bounds.width > 0, bounds.height > 0 else { return }
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size

        let footprint = min(bounds.width, bounds.height, configuration.size)
        let cell = footprint / 3
        let originX = (bounds.width - footprint) / 2
        let originY = (bounds.height - footprint) / 2
        // Cell edges snap to device pixels and neighbours share an edge
        // exactly, so no hairline seam can appear between two lit cells:
        // that seam is what turned the blob back into nine grains.
        let scale = window?.backingScaleFactor ?? 2
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let xEdges = (0...3).map { snapped(originX + CGFloat($0) * cell) }
        let yEdges = (0...3).map { snapped(originY + CGFloat($0) * cell) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for row in 0..<3 {
            for column in 0..<3 {
                let layer = cells[row * 3 + column]
                let rect = CGRect(
                    x: xEdges[column],
                    y: yEdges[row],
                    width: xEdges[column + 1] - xEdges[column],
                    height: yEdges[row + 1] - yEdges[row]
                )
                layer.frame = rect
                cellRects[row * 3 + column] = rect
            }
        }
        glow.frame = bounds
        glow.shadowRadius = max(1.5, cell * 0.8)
        glow.shadowOpacity = 0.9
        // The frame animations carry paths in this geometry, so they must
        // be rebuilt whenever it changes.
        installFrameAnimations()
        CATransaction.commit()
    }

    /// The fill a level is drawn with. Every level is flat and no cell
    /// casts a shadow of its own: a gradient or a rim inside each cell
    /// would draw its edges, and the reference's lit cells fuse into one
    /// shape under one halo. Off cells are clear; dim cells the deep tone;
    /// lit cells the core.
    private func fill(level: Int, ramp: PixelSpriteRamp) -> [CGColor] {
        switch level {
        case 3: return [ramp.high.cgColor, ramp.high.cgColor]
        case 2: return [ramp.mid.cgColor, ramp.mid.cgColor]
        case 1: return [ramp.shadow.cgColor, ramp.shadow.cgColor]
        default:
            let clear = CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 0])
                ?? NSColor.clear.cgColor
            return [clear, clear]
        }
    }

    /// The outline the halo follows: every lit cell of a frame, as one path.
    private func glowPath(for frame: PixelSpriteFrames.Frame) -> CGPath {
        let path = CGMutablePath()
        for (index, level) in frame.enumerated() where level >= 2 {
            path.addRect(cellRects[index])
        }
        return path
    }

    private func installFrameAnimations() {
        guard let configuration, lastSize != .zero else { return }
        stopAnimations()

        let sequence = configuration.sequence
        let frames = sequence.frames
        let shouldAnimate = configuration.isAnimated && frames.count > 1 && sequence.frameDuration > 0
        let resting = PixelSpriteFrames.restingFrame(of: sequence)
        let period = sequence.frameDuration * Double(frames.count)
        let synchronizedPhase = shouldAnimate
            ? Double(StatusPhase.cyclePhase(Date.timeIntervalSinceReferenceDate, period: period))
            : 0
        let mediaTime = shouldAnimate ? CACurrentMediaTime() : 0
        let keyTimes = (0..<frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }

        glow.shadowPath = glowPath(for: resting)
        if shouldAnimate {
            let halo = CAKeyframeAnimation(keyPath: "shadowPath")
            halo.values = frames.map { glowPath(for: $0) }
            halo.keyTimes = keyTimes
            halo.duration = period
            halo.calculationMode = .discrete
            halo.repeatCount = .infinity
            halo.isRemovedOnCompletion = false
            halo.beginTime = glow.convertTime(mediaTime, from: nil) - synchronizedPhase * period
            glow.add(halo, forKey: Self.glowKey)
        }

        for index in 0..<9 {
            let cell = cells[index]
            cell.colors = fill(level: resting[index], ramp: configuration.ramp)
            guard shouldAnimate else { continue }

            // Discrete mode holds each frame and cuts to the next: the
            // pixel-art step that eased colour would smear away.
            let colors = CAKeyframeAnimation(keyPath: "colors")
            colors.values = frames.map { fill(level: $0[index], ramp: configuration.ramp) }
            colors.keyTimes = keyTimes
            colors.duration = period
            colors.calculationMode = .discrete
            colors.repeatCount = .infinity
            colors.isRemovedOnCompletion = false
            colors.beginTime = cell.convertTime(mediaTime, from: nil) - synchronizedPhase * period
            cell.add(colors, forKey: Self.colorsKey)
        }
    }
}

extension DotMatrixColor {
    /// Linear mix toward another colour, for the edge of a mid-lit cell.
    func blended(toward other: DotMatrixColor, _ amount: CGFloat) -> DotMatrixColor {
        DotMatrixColor(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount,
            alpha: alpha + (other.alpha - alpha) * amount
        )
    }

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha))
    }
}

#if PREVIEWS
#Preview("Pixel sprite marks") {
    HStack(spacing: 22) {
        ForEach([IslandLiveTint.thinking, .reading, .making, .running], id: \.self) { tint in
            PixelSpriteMark(state: .running, tint: tint, ramp: tint.ramp, size: 14)
        }
        ForEach([BarState.waiting, .completed, .failed], id: \.self) { state in
            PixelSpriteMark(state: state, ramp: state.spriteRamp, size: 14)
        }
    }
    .padding(28)
    .background(Palette.notchBlack)
}
#endif
