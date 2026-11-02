import AppKit
import CoreImage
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

    /// Thought: one solid blob of touching cells (a block, an L, a C, a T)
    /// that re-forms every frame, the way the reference sprite does. Four
    /// frames of a 30 fps clip per shape.
    static let thinking = Sequence(frames: [
        [0, 3, 3, 1, 3, 3, 1, 1, 0],
        [3, 3, 3, 3, 2, 3, 1, 1, 1],
        [3, 3, 3, 3, 1, 0, 3, 1, 0],
        [3, 3, 3, 3, 0, 0, 3, 3, 3],
        [3, 2, 1, 3, 0, 0, 3, 3, 3],
        [0, 0, 3, 0, 1, 3, 3, 3, 3],
        [3, 3, 0, 3, 2, 3, 1, 3, 3],
        [0, 3, 3, 3, 3, 3, 3, 3, 1],
        [3, 0, 0, 3, 3, 1, 3, 2, 3],
        [1, 3, 3, 0, 3, 3, 0, 1, 3],
        [3, 3, 3, 1, 3, 1, 0, 3, 0],
        [3, 1, 0, 3, 3, 3, 3, 1, 0],
        [1, 1, 3, 3, 3, 3, 3, 3, 0],
        [3, 3, 1, 3, 2, 0, 3, 3, 0],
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

    var body: some View {
        PixelSpriteLayerRepresentable(
            configuration: .init(
                ramp: ramp,
                sequence: PixelSpriteFrames.sequence(for: state, tint: tint),
                size: size,
                isAnimated: isAnimated
            )
        )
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
    private static let bloomKey = "dev-island.pixel-sprite.bloom"
    private let cells: [CAGradientLayer] = (0..<9).map { _ in
        let layer = CAGradientLayer()
        layer.type = .radial
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1.05, y: 1.05)
        layer.masksToBounds = false
        return layer
    }
    private var configuration: Configuration?
    private var lastSize: CGSize = .zero

    /// A light blur over the whole sprite: it softens cell edges so lit
    /// neighbours fuse into one shape and dim cells read as its penumbra,
    /// the look of the reference's low-resolution sprite scaled up.
    private static let blurFilterName = "pixelSpriteBlur"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.name = Self.blurFilterName
            blur.setValue(0.6, forKey: kCIInputRadiusKey)
            layer?.filters = [blur]
        }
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
        cells.forEach {
            $0.shadowColor = newConfiguration.ramp.mid.cgColor
            $0.shadowOffset = .zero
        }
        updateGeometry()
        installFrameAnimations()
        CATransaction.commit()
    }

    func stopAnimations() {
        cells.forEach {
            $0.removeAnimation(forKey: Self.colorsKey)
            $0.removeAnimation(forKey: Self.bloomKey)
        }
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

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.setValue(cell * 0.2, forKeyPath: "filters.\(Self.blurFilterName).inputRadius")
        for row in 0..<3 {
            for column in 0..<3 {
                let layer = cells[row * 3 + column]
                layer.frame = CGRect(
                    x: originX + CGFloat(column) * cell,
                    y: originY + CGFloat(row) * cell,
                    width: cell,
                    height: cell
                )
                layer.shadowRadius = max(1, cell * 0.9)
                layer.shadowPath = CGPath(
                    rect: CGRect(origin: .zero, size: CGSize(width: cell, height: cell)),
                    transform: nil
                )
            }
        }
        CATransaction.commit()
    }

    /// The fill a level is drawn with and how much it blooms. Every level
    /// is flat: a gradient inside each cell would draw its edges, and the
    /// reference's lit cells fuse into one shape. Off cells are clear and
    /// cast nothing; dim cells are the deep tone; lit cells the core.
    private func appearance(level: Int, ramp: PixelSpriteRamp) -> (colors: [CGColor], bloom: Float) {
        switch level {
        case 3: return ([ramp.high.cgColor, ramp.high.cgColor], 0.85)
        case 2: return ([ramp.mid.cgColor, ramp.mid.cgColor], 0.45)
        case 1: return ([ramp.shadow.cgColor, ramp.shadow.cgColor], 0)
        default:
            let clear = CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 0])
                ?? NSColor.clear.cgColor
            return ([clear, clear], 0)
        }
    }

    private func installFrameAnimations() {
        guard let configuration else { return }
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

        for index in 0..<9 {
            let cell = cells[index]
            let rest = appearance(level: resting[index], ramp: configuration.ramp)
            cell.colors = rest.colors
            cell.shadowOpacity = rest.bloom
            guard shouldAnimate else { continue }

            // Discrete mode holds each frame and cuts to the next: the
            // pixel-art step that eased colour would smear away.
            let looks = frames.map { appearance(level: $0[index], ramp: configuration.ramp) }
            let localNow = cell.convertTime(mediaTime, from: nil)

            let colors = CAKeyframeAnimation(keyPath: "colors")
            colors.values = looks.map(\.colors)
            colors.keyTimes = keyTimes
            colors.duration = period
            colors.calculationMode = .discrete
            colors.repeatCount = .infinity
            colors.isRemovedOnCompletion = false
            colors.beginTime = localNow - synchronizedPhase * period
            cell.add(colors, forKey: Self.colorsKey)

            let bloom = CAKeyframeAnimation(keyPath: "shadowOpacity")
            bloom.values = looks.map { NSNumber(value: $0.bloom) }
            bloom.keyTimes = keyTimes
            bloom.duration = period
            bloom.calculationMode = .discrete
            bloom.repeatCount = .infinity
            bloom.isRemovedOnCompletion = false
            bloom.beginTime = colors.beginTime
            cell.add(bloom, forKey: Self.bloomKey)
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
