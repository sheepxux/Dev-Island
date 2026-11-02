import AppKit
import QuartzCore
import SwiftUI

/// The live island's mark: a 3×3 grid of flat square pixels lit by a wave
/// of light that travels across them. Measured off the reference clip at
/// 30 fps: each cell brightens and darkens on a smooth plateau wave with
/// a period just under a second, cells further along the travel direction
/// lag by a fixed delay, the dark trough is nearly black, and the tone
/// passes from a deep shadow through a warm middle to a near-white core.
/// The "shapes" a viewer sees are the wave caught mid-travel. Each kind
/// of work has its own direction and pace; the hue follows the work and
/// cross-fades when it changes.
enum PixelSpriteWave {
    /// A flow: which cells take part, how long each lags the first, the
    /// period of the wave and how deep its trough goes.
    struct Flow: Equatable {
        /// Row-major; `nil` cells stay dark.
        let delays: [Double?]
        let period: TimeInterval
        /// The trough's tone on the ramp (0 is the shadow); the crest is 1.
        let floor: Double

        var isStill: Bool { period == 0 }
    }

    /// Thought: light enters at the bottom-right and crosses to the top
    /// left, mostly column by column, the reference's own travel.
    static let thinking = Flow(delays: [
        0.42, 0.26, 0.10,
        0.37, 0.21, 0.05,
        0.32, 0.16, 0.00,
    ], period: 0.88, floor: 0.0)

    /// Reading: the light runs down the rows, the way eyes move down a file.
    static let reading = Flow(delays: [
        0.00, 0.00, 0.00,
        0.22, 0.22, 0.22,
        0.44, 0.44, 0.44,
    ], period: 1.0, floor: 0.0)

    /// Making: cells light in reading order, one after another, like
    /// characters being typed.
    static let making = Flow(delays: [
        0.00, 0.09, 0.18,
        0.27, 0.36, 0.45,
        0.54, 0.63, 0.72,
    ], period: 1.1, floor: 0.0)

    /// A command: the light sweeps left to right, the pace of progress.
    static let running = Flow(delays: [
        0.00, 0.16, 0.32,
        0.00, 0.16, 0.32,
        0.00, 0.16, 0.32,
    ], period: 0.8, floor: 0.0)

    /// Waiting: a slow pulse that spreads from the centre outward and never
    /// goes dark, so it asks without flashing.
    static let waiting = Flow(delays: [
        0.36, 0.24, 0.36,
        0.24, 0.00, 0.24,
        0.36, 0.24, 0.36,
    ], period: 1.8, floor: 0.3)

    /// Resting signatures for the states that hold still.
    static let completed = Flow(delays: [nil, 0, nil, 0, 0, 0, nil, 0, nil], period: 0, floor: 1)
    static let failed = Flow(delays: [0, nil, 0, nil, 0, nil, 0, nil, 0], period: 0, floor: 1)
    static let idle = Flow(delays: Array(repeating: 0, count: 9), period: 0, floor: 0.35)

    static func flow(for state: BarState, tint: IslandLiveTint) -> Flow {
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
/// cell, the warm middle, and the near-white core of a lit one.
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
        glow.frame = bounds
        glow.shadowRadius = max(1.5, cell * 0.8)
        // The animations carry geometry, so rebuild them with it.
        installAnimations()
        CATransaction.commit()
    }

    private func glowPath(for flow: PixelSpriteWave.Flow) -> CGPath {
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
