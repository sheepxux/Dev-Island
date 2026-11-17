import SwiftUI

/// Leading slot of the collapsed bar: who the island is talking about.
struct CompactAgentMark: View {
    let source: String

    var body: some View {
        AgentLogoBadge(
            source: source,
            size: CompactSlotMetrics.logoBadge,
            ink: Palette.textPrimary,
            badge: nil
        )
        .id(source)
        .transition(.opacity)
        .accessibilityHidden(true)
    }
}

/// Trailing slot of the collapsed bar: the state as one SF Symbol, driven
/// by the system's symbol effects the way the Dynamic Island reports a
/// Live Activity. Waiting is the only state that carries a number, because
/// it is the only one asking for something.
struct CompactStatusSymbol: View {
    let state: BarState
    /// Pending questions and approvals shown in the waiting capsule.
    let count: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch state {
            case .idle:
                EmptyView()
            case .running:
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.textPrimary)
                    .symbolEffect(
                        .variableColor.iterative.dimInactiveLayers.nonReversing,
                        options: .repeating,
                        isActive: !reduceMotion
                    )
                    .transition(swap)
            case .waiting:
                WaitingCountCapsule(count: max(count, 1))
                    .transition(swap)
            case .completed:
                ArrivingSymbol(name: "checkmark.circle.fill", tint: Palette.stateCompleted)
                    .transition(swap)
            case .failed:
                ArrivingSymbol(name: "xmark.circle.fill", tint: Palette.stateFailed)
                    .transition(swap)
            }
        }
        .frame(minWidth: CompactSlotMetrics.symbol, minHeight: CompactSlotMetrics.symbol)
        .animation(reduceMotion ? Motion.colorTransition : Motion.symbolSwap, value: state)
        .accessibilityHidden(true)
    }

    private var swap: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
    }
}

/// The orange count. A new request makes it hop once; the digits roll
/// rather than cut.
private struct WaitingCountCapsule: View {
    let count: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // `verbatim`: see the panel header's counts.
        Text(verbatim: "\(count)")
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Palette.notchBlack)
            .contentTransition(.numericText(value: Double(count)))
            .padding(.horizontal, 6)
            .frame(minWidth: CompactSlotMetrics.countHeight, minHeight: CompactSlotMetrics.countHeight)
            .background(Capsule(style: .continuous).fill(Palette.stateWaiting))
            .fixedSize()
            .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion ? 0 : count) { content, scale in
                content.scaleEffect(scale)
            } keyframes: { _ in
                SpringKeyframe(1.18, duration: 0.12)
                SpringKeyframe(1.0, duration: 0.34, spring: .bouncy)
            }
            .animation(Motion.symbolSwap, value: count)
    }
}

/// A terminal state lands with one bounce and then holds still.
private struct ArrivingSymbol: View {
    let name: String
    let tint: Color

    @State private var hasArrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(Palette.notchBlack, tint)
            .symbolEffect(.bounce, value: hasArrived)
            .onAppear {
                guard !reduceMotion else { return }
                hasArrived = true
            }
    }
}

enum CompactSlotMetrics {
    /// `AgentLogoBadge` draws its glyph at about 62% of this edge.
    static let logoBadge: CGFloat = 28
    static let symbol: CGFloat = 20
    static let countHeight: CGFloat = 20
}
