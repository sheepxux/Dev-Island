import AppKit
import QuartzCore
import SwiftUI

/// The live island's mark: a 3×3 grid of flat square pixels lit by a wave
/// of light that travels across them. Measured off the reference clip at
/// 30 fps: each cell brightens and darkens on a smooth plateau wave with
/// a period just under a second, cells further along the travel direction
/// lag by a fixed delay, the dark trough is nearly black, and the tone
/// passes from a deep shadow through the state's hue to a light core
/// (`BarState.spriteRamp`; running is blue). The "shapes" a viewer sees
/// are the wave caught mid-travel. Idle shows no mark, work goes round
/// the block, waiting pulses, done and failed hold still. Thought and
/// every kind of tool move and are lit alike: the hue says the state.
enum PixelSpriteWave {
    /// A flow: which cells take part, how long each lags the first, the
    /// period of the wave and how deep its trough goes.
    struct Flow: Equatable {
        /// Row-major; `nil` cells stay dark.
        let delays: [Double?]
        let period: TimeInterval
        /// The trough's tone on the ramp (0 is the shadow); the crest is 1.
        let floor: Double
        /// The lit cells are cut to the circle inscribed in the block, so
        /// a full block reads as a disc.
        var isRound: Bool = false

        var isStill: Bool { period == 0 }
    }

    /// Working: the light goes round the block, clockwise through the
    /// eight outer cells, an eighth of the loop apart. The owner asked for
    /// this on 2026-11-25 in place of the diagonal and sideways sweeps
    /// ("转圈"), pointing at two frames of the reference clip: a square
    /// with one corner dark, then an L of five lit cells. With the wave's
    /// plateaus about five outer cells are lit at a time and three are
    /// dark, so the dark notch is what the eye follows round. The centre
    /// keeps time with the top-right corner, as it does in those frames.
    static let working = Flow(delays: [
        0.00, 0.12, 0.24,
        0.84, 0.24, 0.36,
        0.72, 0.60, 0.48,
    ], period: 0.96, floor: 0.0)

    /// The outer cells in the order the light visits them.
    static let ringOrder = [0, 1, 2, 5, 8, 7, 6, 3]

    /// Waiting: a slow pulse that spreads from the centre outward and never
    /// goes dark, so it asks without flashing.
    static let waiting = Flow(delays: [
        0.36, 0.24, 0.36,
        0.24, 0.00, 0.24,
        0.36, 0.24, 0.36,
    ], period: 1.8, floor: 0.3)

    /// Resting signatures for the states that hold still. Done is a disc:
    /// the whole block lit and cut round. The owner asked for the full
    /// block in place of the plus (2026-11-25: "不要十字了吧，要全满的9宫格",
    /// about the done state) and, on seeing it as a square, for a circle
    /// ("我觉得是不是做成圆形更好？"). Failed keeps its X of five cells.
    static let completed = Flow(delays: Array(repeating: 0, count: 9), period: 0, floor: 1, isRound: true)
    static let failed = Flow(delays: [0, nil, 0, nil, 0, nil, 0, nil, 0], period: 0, floor: 1)
    static let idle = Flow(delays: Array(repeating: 0, count: 9), period: 0, floor: 0.35)

    static func flow(for state: BarState, tint: IslandLiveTint) -> Flow {
        switch state {
        case .running:
            return working
        case .waiting: return waiting
        case .completed: return completed
        case .failed: return failed
        case .idle: return idle
        }
    }

    /// The wave itself: a raised cosine squashed into plateaus, so a cell
    /// holds bright for about a third of the period, dark for a little
    /// less, and slides between the two in roughly a third of a second.
    /// `phase` is 0…1 across one period; the result is 0…1.
    static func brightness(phase: Double) -> Double {
        let raised = 0.5 + 0.5 * cos(2 * Double.pi * phase)
        let t = min(1, max(0, (raised - 0.18) / 0.64))
        return t * t * (3 - 2 * t)
    }

    /// Brightness of one cell at `time` seconds into the loop.
    static func brightness(of flow: Flow, cell: Int, time: TimeInterval) -> Double {
        guard let delay = flow.delays[cell] else { return 0 }
        guard !flow.isStill else { return 1 }
        let phase = ((time - delay) / flow.period).truncatingRemainder(dividingBy: 1)
        return brightness(phase: phase < 0 ? phase + 1 : phase)
    }

    /// Where on the ramp a brightness lands: the trough sits at `floor`,
    /// the crest at the core.
    static func tonePosition(of flow: Flow, brightness: Double) -> Double {
        flow.floor + (1 - flow.floor) * brightness
    }
}

/// The three tones the ramp passes through: the deep shadow of a dark
/// cell, the state's hue in the middle (`BarState.spriteRamp`; running is
/// blue), and the light core of a lit one.
struct PixelSpriteRamp: Equatable {
    let shadow: DotMatrixColor
    let mid: DotMatrixColor
    let high: DotMatrixColor

    init(shadow: Color, mid: Color, high: Color) {
        self.shadow = DotMatrixColor(shadow)
        self.mid = DotMatrixColor(mid)
        self.high = DotMatrixColor(high)
    }

    /// A continuous read of the ramp: 0 is the shadow, 0.5 the middle, 1
    /// the core.
    func tone(_ position: Double) -> DotMatrixColor {
        let clamped = min(1, max(0, position))
        return clamped < 0.5
            ? shadow.blended(toward: mid, clamped * 2)
            : mid.blended(toward: high, (clamped - 0.5) * 2)
    }
}

/// Compositor-driven pixel sprite. Core Animation owns nine colour
/// keyframe loops sampled from the wave and one halo behind them, so the
/// island never re-renders for a frame.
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
                flow: PixelSpriteWave.flow(for: state, tint: tint),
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
        let flow: PixelSpriteWave.Flow
        let size: CGFloat
        let isAnimated: Bool
    }

    private static let colorsKey = "dev-island.pixel-sprite.colors"
    private static let glowKey = "dev-island.pixel-sprite.glow"
    /// Samples per loop: fine enough that linear interpolation between
    /// them is invisible at the wave's pace.
    static let samplesPerLoop = 48

    private let cells: [CALayer] = (0..<9).map { _ in
        let layer = CALayer()
        layer.masksToBounds = false
        return layer
    }
    /// One soft halo behind the whole lit shape. Its path is the cells that
    /// take part; its strength breathes with the wave.
    private let glow = CALayer()
    /// Holds the nine cells, so a round flow can cut them to a circle
    /// without clipping the halo behind them.
    private let grid = CALayer()
    private let roundMask = CAShapeLayer()
    private var footprintRect: CGRect = .zero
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
        grid.masksToBounds = false
        layer?.addSublayer(grid)
        cells.forEach { grid.addSublayer($0) }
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
        installAnimations()
        CATransaction.commit()
    }

    func stopAnimations() {
        cells.forEach { $0.removeAnimation(forKey: Self.colorsKey) }
        glow.removeAnimation(forKey: Self.glowKey)
    }

    /// Cells are square, touch, and snap to device pixels with shared
    /// edges, so no hairline seam can appear between two lit cells.
    private func updateGeometry() {
        guard let configuration, bounds.width > 0, bounds.height > 0 else { return }
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size

        let footprint = min(bounds.width, bounds.height, configuration.size)
        let cell = footprint / 3
        let originX = (bounds.width - footprint) / 2
        let originY = (bounds.height - footprint) / 2
        let scale = window?.backingScaleFactor ?? 2
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let xEdges = (0...3).map { snapped(originX + CGFloat($0) * cell) }
        let yEdges = (0...3).map { snapped(originY + CGFloat($0) * cell) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for row in 0..<3 {
            for column in 0..<3 {
                let rect = CGRect(
                    x: xEdges[column],
                    y: yEdges[row],
                    width: xEdges[column + 1] - xEdges[column],
                    height: yEdges[row + 1] - yEdges[row]
                )
                cells[row * 3 + column].frame = rect
                cellRects[row * 3 + column] = rect
            }
        }
        footprintRect = CGRect(x: xEdges[0], y: yEdges[0], width: xEdges[3] - xEdges[0], height: yEdges[3] - yEdges[0])
        grid.frame = bounds
        roundMask.frame = grid.bounds
        glow.frame = bounds
        glow.shadowRadius = max(1.5, cell * 0.8)
        // The animations carry geometry, so rebuild them with it.
        installAnimations()
        CATransaction.commit()
    }

    private func glowPath(for flow: PixelSpriteWave.Flow) -> CGPath {
        if flow.isRound { return CGPath(ellipseIn: footprintRect, transform: nil) }
        let path = CGMutablePath()
        for (index, delay) in flow.delays.enumerated() where delay != nil {
            path.addRect(cellRects[index])
        }
        return path
    }

    private func color(of flow: PixelSpriteWave.Flow, cell: Int, time: TimeInterval, ramp: PixelSpriteRamp) -> CGColor {
        guard flow.delays[cell] != nil else {
            return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 0]) ?? NSColor.clear.cgColor
        }
        let brightness = PixelSpriteWave.brightness(of: flow, cell: cell, time: time)
        return ramp.tone(PixelSpriteWave.tonePosition(of: flow, brightness: brightness)).cgColor
    }

    private func installAnimations() {
        guard let configuration, lastSize != .zero else { return }
        stopAnimations()

        let flow = configuration.flow
        let ramp = configuration.ramp
        let animates = configuration.isAnimated && !flow.isStill
        let period = flow.period
        let samples = Self.samplesPerLoop
        let keyTimes = (0...samples).map { NSNumber(value: Double($0) / Double(samples)) }
        let sampleTimes = (0...samples).map { Double($0) / Double(samples) * period }
        // Join the wall-clock phase every other mark shares, so a mark that
        // appears mid-loop is already in step with its neighbours. A still
        // mark rests a little way into the loop, where the wave is mid-way.
        let elapsed = animates
            ? Double(StatusPhase.cyclePhase(Date.timeIntervalSinceReferenceDate, period: period)) * period
            : period * 0.3
        let mediaTime = animates ? CACurrentMediaTime() : 0

        glow.shadowPath = glowPath(for: flow)
        if flow.isRound {
            roundMask.path = CGPath(ellipseIn: footprintRect, transform: nil)
            grid.mask = roundMask
        } else {
            grid.mask = nil
        }
        let meanBrightness: (TimeInterval) -> Double = { time in
            let lit = flow.delays.indices.filter { flow.delays[$0] != nil }
            guard !lit.isEmpty else { return 0 }
            return lit.map { PixelSpriteWave.brightness(of: flow, cell: $0, time: time) }.reduce(0, +) / Double(lit.count)
        }
        glow.shadowOpacity = Float(0.35 + 0.6 * meanBrightness(elapsed))
        if animates {
            let halo = CAKeyframeAnimation(keyPath: "shadowOpacity")
            halo.values = sampleTimes.map { NSNumber(value: 0.35 + 0.6 * meanBrightness($0)) }
            halo.keyTimes = keyTimes
            halo.duration = period
            halo.calculationMode = .linear
            halo.repeatCount = .infinity
            halo.isRemovedOnCompletion = false
            halo.beginTime = glow.convertTime(mediaTime, from: nil) - elapsed
            glow.add(halo, forKey: Self.glowKey)
        }

        for index in 0..<9 {
            let cell = cells[index]
            cell.backgroundColor = color(of: flow, cell: index, time: elapsed, ramp: ramp)
            guard animates else { continue }

            let colors = CAKeyframeAnimation(keyPath: "backgroundColor")
            colors.values = sampleTimes.map { color(of: flow, cell: index, time: $0, ramp: ramp) }
            colors.keyTimes = keyTimes
            colors.duration = period
            colors.calculationMode = .linear
            colors.repeatCount = .infinity
            colors.isRemovedOnCompletion = false
            colors.beginTime = cell.convertTime(mediaTime, from: nil) - elapsed
            cell.add(colors, forKey: Self.colorsKey)
        }
    }
}

extension DotMatrixColor {
    /// Linear mix toward another colour.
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
            PixelSpriteMark(state: .running, tint: tint, ramp: BarState.running.spriteRamp, size: 14)
        }
        ForEach([BarState.waiting, .completed, .failed], id: \.self) { state in
            PixelSpriteMark(state: state, ramp: state.spriteRamp, size: 14)
        }
    }
    .padding(28)
    .background(Palette.notchBlack)
}
#endif
