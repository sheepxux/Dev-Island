import AppKit
import QuartzCore
import SwiftUI

/// The live island's mark: a 3×3 cluster of square pixels that animates
/// the way pixel art does, in discrete frames, never by easing. Each frame
/// lights a different cluster at four brightness levels, with a soft bloom
/// behind the lit cells, so the mark reads as a small sprite thinking
/// rather than a loading spinner.
///
/// Frames are authored, not random, so the loop is identical for every
/// mark and every launch, and the pure frame data is testable.
enum PixelSpriteFrames {
    /// Brightness levels a cell can take, as opacity. Level 0 is off; the
    /// dim levels keep the cluster's silhouette readable between flashes.
    static let levels: [Double] = [0, 0.32, 0.82, 1]

    /// One frame: nine levels, row-major.
    typealias Frame = [Int]

    /// A working session: one solid blob of lit cells (a block, an L, a C,
    /// a T) that re-forms every frame, the way the reference sprite does.
    /// The lit cells always touch, dim cells sketch the rest of the square,
    /// and a slightly softer cell inside a blob gives it texture. Each frame
    /// holds for `workingFrameDuration`, four frames of a 30 fps clip.
    static let working: [Frame] = [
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
    ]
    static let workingFrameDuration: TimeInterval = 0.13

    /// Waiting on the user: the centre pulses outward, slower and calmer
    /// than work, so it asks without flashing.
    static let waiting: [Frame] = [
        [1, 2, 1, 2, 3, 2, 1, 2, 1],
        [2, 3, 2, 3, 3, 3, 2, 3, 2],
        [1, 2, 1, 2, 3, 2, 1, 2, 1],
        [0, 1, 0, 1, 3, 1, 0, 1, 0],
    ]
    static let waitingFrameDuration: TimeInterval = 0.34

    /// Resting signatures for the states that hold still.
    static let completed: Frame = [0, 3, 0, 3, 3, 3, 0, 3, 0]
    static let failed: Frame = [3, 0, 3, 0, 3, 0, 3, 0, 3]
    static let idle: Frame = [1, 1, 1, 1, 2, 1, 1, 1, 1]

    static func frames(for state: BarState) -> [Frame] {
        switch state {
        case .running: return working
        case .waiting: return waiting
        case .completed: return [completed]
        case .failed: return [failed]
        case .idle: return [idle]
        }
    }

    static func frameDuration(for state: BarState) -> TimeInterval {
        switch state {
        case .running: return workingFrameDuration
        case .waiting: return waitingFrameDuration
        case .idle, .completed, .failed: return 0
        }
    }

    /// Under Reduce Motion, and before a loop starts, the mark rests on the
    /// frame with the most light so the cluster is fully legible.
    static func restingFrame(for state: BarState) -> Frame {
        frames(for: state).max { lhs, rhs in lhs.reduce(0, +) < rhs.reduce(0, +) } ?? idle
    }
}

/// Compositor-driven pixel sprite. Core Animation owns nine opacity
/// keyframe animations in discrete mode, so the stepped frames never ask
/// SwiftUI to re-render the island.
struct PixelSpriteMark: View {
    let state: BarState
    var color: Color
    var size: CGFloat
    var isAnimated: Bool = true

    var body: some View {
        PixelSpriteLayerRepresentable(
            configuration: .init(
                color: DotMatrixColor(color),
                size: size,
                state: state,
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
        let color: DotMatrixColor
        let size: CGFloat
        let state: BarState
        let isAnimated: Bool
    }

    private static let animationKey = "dev-island.pixel-sprite.opacity"
    private static let colorAnimationKey = "dev-island.pixel-sprite.color"
    private let cells: [CALayer] = (0..<9).map { _ in CALayer() }
    private var configuration: Configuration?
    private var lastSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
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
        let previous = configuration
        configuration = newConfiguration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cells.forEach {
            $0.backgroundColor = newConfiguration.color.cgColor
            $0.shadowColor = newConfiguration.color.cgColor
            $0.shadowOffset = .zero
            $0.shadowOpacity = 0.72
            $0.masksToBounds = false
        }
        updateGeometry()
        CATransaction.commit()

        if let previous, previous.color != newConfiguration.color {
            for cell in cells {
                let animation = CABasicAnimation(keyPath: "backgroundColor")
                animation.fromValue = (cell.presentation() ?? cell).backgroundColor ?? previous.color.cgColor
                animation.toValue = newConfiguration.color.cgColor
                animation.duration = Motion.colorTransitionDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                cell.add(animation, forKey: Self.colorAnimationKey)
            }
        }

        if previous == nil || previous?.state != newConfiguration.state
            || previous?.isAnimated != newConfiguration.isAnimated {
            installFrameAnimations()
        }
    }

    func stopAnimations() {
        cells.forEach {
            $0.removeAnimation(forKey: Self.animationKey)
            $0.removeAnimation(forKey: Self.colorAnimationKey)
        }
    }

    /// Cells are square and touch: the blob reads as one lit shape whose
    /// internal brightness steps give it texture, not as nine dots. The
    /// bloom spills past the cell by most of a cell, so lit edges glow
    /// into the black around them.
    private func updateGeometry() {
        guard let configuration, bounds.width > 0, bounds.height > 0 else { return }
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size

        let footprint = min(bounds.width, bounds.height, configuration.size)
        let seam: CGFloat = 0
        let cell = (footprint - 2 * seam) / 3
        let originX = (bounds.width - footprint) / 2
        let originY = (bounds.height - footprint) / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for row in 0..<3 {
            for column in 0..<3 {
                let layer = cells[row * 3 + column]
                layer.frame = CGRect(
                    x: originX + CGFloat(column) * (cell + seam),
                    y: originY + CGFloat(row) * (cell + seam),
                    width: cell,
                    height: cell
                )
                layer.cornerRadius = 0
                layer.shadowRadius = max(1, cell * 0.9)
                layer.shadowPath = CGPath(
                    rect: CGRect(origin: .zero, size: CGSize(width: cell, height: cell)),
                    transform: nil
                )
            }
        }
        CATransaction.commit()
    }

    private func installFrameAnimations() {
        guard let configuration else { return }
        cells.forEach { $0.removeAnimation(forKey: Self.animationKey) }

        let frames = PixelSpriteFrames.frames(for: configuration.state)
        let frameDuration = PixelSpriteFrames.frameDuration(for: configuration.state)
        let shouldAnimate = configuration.isAnimated && frames.count > 1 && frameDuration > 0
        let resting = PixelSpriteFrames.restingFrame(for: configuration.state)
        let period = frameDuration * Double(frames.count)
        let synchronizedPhase = shouldAnimate
            ? Double(StatusPhase.cyclePhase(Date.timeIntervalSinceReferenceDate, period: period))
            : 0
        let mediaTime = shouldAnimate ? CACurrentMediaTime() : 0

        for index in 0..<9 {
            let cell = cells[index]
            cell.opacity = Float(PixelSpriteFrames.levels[resting[index]])
            guard shouldAnimate else { continue }

            // Discrete mode holds each frame and cuts to the next: the
            // pixel-art step that eased opacity would smear away.
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = frames.map { NSNumber(value: Float(PixelSpriteFrames.levels[$0[index]])) }
            animation.keyTimes = (0..<frames.count).map {
                NSNumber(value: Double($0) / Double(frames.count))
            }
            animation.duration = period
            animation.calculationMode = .discrete
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            let localNow = cell.convertTime(mediaTime, from: nil)
            animation.beginTime = localNow - synchronizedPhase * period
            cell.add(animation, forKey: Self.animationKey)
        }
    }
}

#if PREVIEWS
#Preview("Pixel sprite marks") {
    HStack(spacing: 22) {
        ForEach([BarState.running, .waiting, .completed, .failed, .idle], id: \.self) { state in
            PixelSpriteMark(state: state, color: state.color, size: 14)
        }
    }
    .padding(28)
    .background(Palette.notchBlack)
}
#endif
