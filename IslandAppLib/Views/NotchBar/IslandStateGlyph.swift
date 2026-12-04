import AppKit
import QuartzCore
import SwiftUI

/// A small pixel glyph beside the light that says what the state is
/// asking, as Vibe Island pairs its sprite with one: a cursor that blinks
/// while the session has finished and waits for the next prompt, an
/// exclamation mark that pulses after a failure, a question mark that
/// bobs while something waits on the user. Same pixels as the sprite, a
/// 3 × 5 grid as tall as it, in the state's own hue.
enum IslandStateGlyphKind: Hashable {
    case question
    case cursor
    case exclamation

    /// Row-major, 3 columns × 5 rows.
    var cells: [Bool] {
        let rows: [String]
        switch self {
        case .question: rows = ["XXX", "..X", ".X.", "...", ".X."]
        case .cursor: rows = [".X.", ".X.", ".X.", ".X.", ".X."]
        case .exclamation: rows = [".X.", ".X.", ".X.", "...", ".X."]
        }
        return rows.flatMap { $0.map { $0 == "X" } }
    }

    /// The glyph a state shows, or none. Running work is said by the light
    /// alone.
    static func glyph(for state: BarState) -> IslandStateGlyphKind? {
        switch state {
        case .waiting: .question
        case .completed: .cursor
        case .failed: .exclamation
        case .idle, .running: nil
        }
    }

    /// One loop of the glyph's motion, in seconds: a terminal cursor's
    /// blink, a slow pulse, a gentle bob.
    var period: TimeInterval {
        switch self {
        case .cursor: 1.06
        case .exclamation: 1.6
        case .question: 1.2
        }
    }

    /// How long the loop runs before the glyph rests lit, or nil to loop
    /// for as long as the state lasts. A finished or failed session can sit
    /// for hours: its glyph says so for half a minute, then holds still as
    /// the sprite does, so a quiet island asks nothing of the compositor.
    /// Waiting loops on; the waiting sprite moves anyway.
    var loopSpan: TimeInterval? {
        switch self {
        case .question: nil
        case .cursor, .exclamation: 30
        }
    }

    /// Whole loops in `loopSpan`, so the glyph always ends lit.
    var repeatCount: Float {
        loopSpan.map { Float(($0 / period).rounded(.up)) } ?? .infinity
    }
}

/// The glyph as compositor layers: one key-framed loop, so the island
/// never re-renders for it. Still under Reduce Motion or while the
/// silhouette morphs.
struct IslandStateGlyph: View {
    let kind: IslandStateGlyphKind
    let color: Color
    /// The glyph's height: the light's own edge, so the two sit level.
    var height: CGFloat = IslandBarMetrics.markSize
    var isAnimated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func width(forHeight height: CGFloat) -> CGFloat { height / 5 * 3 }

    var body: some View {
        IslandStateGlyphRepresentable(configuration: .init(
            kind: kind, color: NSColor(color), height: height,
            isAnimated: isAnimated && !reduceMotion))
            .frame(width: Self.width(forHeight: height), height: height)
            .accessibilityHidden(true)
    }
}

private struct IslandStateGlyphRepresentable: NSViewRepresentable {
    let configuration: IslandStateGlyphLayerView.Configuration

    func makeNSView(context: Context) -> IslandStateGlyphLayerView {
        let view = IslandStateGlyphLayerView()
        view.apply(configuration)
        return view
    }

    func updateNSView(_ nsView: IslandStateGlyphLayerView, context: Context) {
        nsView.apply(configuration)
    }

    static func dismantleNSView(_ nsView: IslandStateGlyphLayerView, coordinator: ()) {
        nsView.stopAnimations()
    }
}

final class IslandStateGlyphLayerView: NSView {
    struct Configuration: Equatable {
        let kind: IslandStateGlyphKind
        let color: NSColor
        let height: CGFloat
        let isAnimated: Bool
    }

    static let motionKey = "dev-island.state-glyph.motion"
    /// The glyph's pixels; the motion loops on this layer alone.
    let glyphLayer = CALayer()
    /// The wall clock the loop keeps step with, so a glyph that appears
    /// mid-loop, or is rebuilt, joins the beat already running. Tests set
    /// a fixed one.
    var wallClock: () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }
    private var configuration: Configuration?
    private var builtSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(glyphLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    /// Layout passes come often (each time SwiftUI lays the bar out); the
    /// glyph is redrawn only when its size changed, so the loop never
    /// restarts under the user's eye.
    override func layout() {
        super.layout()
        guard bounds.size != builtSize else { return }
        rebuild()
    }

    func apply(_ newConfiguration: Configuration) {
        guard newConfiguration != configuration else { return }
        configuration = newConfiguration
        rebuild()
    }

    func stopAnimations() {
        glyphLayer.removeAnimation(forKey: Self.motionKey)
    }

    private func rebuild() {
        guard let configuration, bounds.width > 0 else { return }
        builtSize = bounds.size
        stopAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyphLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        glyphLayer.frame = bounds
        let scale = window?.backingScaleFactor ?? 2
        let cell = (configuration.height / 5 * scale).rounded() / scale
        for (index, lit) in configuration.kind.cells.enumerated() where lit {
            let pixel = CALayer()
            pixel.backgroundColor = configuration.color.cgColor
            pixel.frame = CGRect(x: CGFloat(index % 3) * cell, y: CGFloat(index / 3) * cell,
                                 width: cell, height: cell)
            glyphLayer.addSublayer(pixel)
        }
        glyphLayer.shadowColor = configuration.color.cgColor
        glyphLayer.shadowOpacity = 0.6
        glyphLayer.shadowRadius = cell
        glyphLayer.shadowOffset = .zero
        CATransaction.commit()
        guard configuration.isAnimated else { return }
        let motion = Self.motion(for: configuration.kind, cell: cell)
        let period = configuration.kind.period
        let elapsed = Double(StatusPhase.cyclePhase(wallClock(), period: period)) * period
        motion.beginTime = glyphLayer.convertTime(CACurrentMediaTime(), from: nil) - elapsed
        glyphLayer.add(motion, forKey: Self.motionKey)
    }

    /// Discrete steps, as a pixel display moves: the cursor is on, then
    /// off; the exclamation dims and returns; the question mark rises a
    /// pixel and settles. In discrete mode each value holds from its key
    /// time to the next, so there is one more key time than values, from 0
    /// to 1; with as many key times as values Core Animation ignores them
    /// and the cursor never goes out.
    static func motion(for kind: IslandStateGlyphKind, cell: CGFloat) -> CAKeyframeAnimation {
        let animation: CAKeyframeAnimation
        switch kind {
        case .cursor:
            animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = [1, 0]
            animation.keyTimes = [0, 0.5, 1]
        case .exclamation:
            animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = [1, 0.45, 1]
            animation.keyTimes = [0, 0.5, 0.75, 1]
        case .question:
            animation = CAKeyframeAnimation(keyPath: "transform.translation.y")
            animation.values = [0, -cell, 0]
            animation.keyTimes = [0, 0.5, 0.75, 1]
        }
        animation.calculationMode = .discrete
        animation.duration = kind.period
        animation.repeatCount = kind.repeatCount
        animation.isRemovedOnCompletion = kind.loopSpan != nil
        // Two to four steps a second need no more than a dozen frames; on
        // its own the glyph keeps the display from running at full rate.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
        return animation
    }
}

/// A result the user has not looked at, once it no longer leads the
/// island: a dot in the result's hue before the number of sessions, the
/// size of the card's unread dot.
struct BarResultDot: View {
    static let diameter: CGFloat = 6
    let mark: ResultMark

    var body: some View {
        Circle()
            .fill(mark.state.color)
            .frame(width: Self.diameter, height: Self.diameter)
            .accessibilityHidden(true)
    }
}

/// The waiting count's companion: an orange bell in a dark disc before the
/// number of sessions, as Vibe Island marks that something waits on you.
struct BarAttentionBell: View {
    /// In step with the 11 pt count beside it.
    static let diameter: CGFloat = 14
    static let spacing: CGFloat = 4

    var body: some View {
        Image(systemName: "bell.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Palette.stateWaiting)
            .frame(width: Self.diameter, height: Self.diameter)
            .background(Circle().fill(Palette.textPrimary.opacity(0.12)))
            .accessibilityHidden(true)
    }
}

/// The detailed layout's bell: in a capsule, with how many wait on the
/// user. Vibe Island's is about 35 × 19 pt with one digit, 7 pt before the
/// count of all sessions (measured 2026-12-03).
struct BarAttentionCapsule: View {
    static let height: CGFloat = 19
    /// Room between the capsule and the count after it.
    static let spacing: CGFloat = 7
    static let horizontalPadding: CGFloat = 7
    static let bellWidth: CGFloat = 10
    static let bellSpacing: CGFloat = 4

    let count: Int

    /// The capsule's width, known before SwiftUI lays it out: the island's
    /// silhouette is sized from it.
    static func width(count: Int) -> CGFloat {
        ceil(2 * horizontalPadding + bellWidth + bellSpacing + IslandBarMetrics.countWidth(count))
    }

    var body: some View {
        HStack(spacing: Self.bellSpacing) {
            Image(systemName: "bell.fill")
                .font(.system(size: 9, weight: .bold))
                .frame(width: Self.bellWidth)
            Text(verbatim: "\(count)")
                .font(Typo.compactCount)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(count)))
                .fixedSize()
        }
        .foregroundStyle(Palette.stateWaiting)
        .frame(width: Self.width(count: count), height: Self.height)
        .background(Capsule().fill(Palette.stateWaiting.opacity(0.22)))
        .animation(Motion.symbolSwap, value: count)
        .accessibilityHidden(true)
    }
}
