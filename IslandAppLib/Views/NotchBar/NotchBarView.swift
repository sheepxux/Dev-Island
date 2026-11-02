import SwiftUI
import IslandCore

/// Collapsed bar.
///
/// Two visual modes driven by `NotchMetrics.Layout`:
/// - **Notched display**: a solid black silhouette flush with the screen
///   top, sized to the menubar height. Content lives in side wings
///   flanking the hardware notch — Agent logo left, state symbol right —
///   so nothing renders behind the camera.
/// - **No-notch display** (Mac mini, external displays): a single capsule
///   sitting `topMargin` below the screen edge.
struct NotchBarView: View {
    let state: BarState
    let summary: TaskStatusSummary
    var title: String = "No sessions"
    /// Shared pending-item count, including questions and approvals from all Agents.
    var attentionCount: Int = 0
    /// Agent the bar is reporting on: the first pending request's, else the
    /// primary session's.
    var source: String? = nil
    let layout: NotchMetrics.Layout
    /// Whether to show the status dot + count inside the bar. Normal
    /// collapsed state keeps this on for both hardware-notch and
    /// synthetic-notch displays; previews can still toggle it directly.
    var showsContent: Bool = true
    /// When `false` the view renders content only — no background shape and
    /// no outer glow. Use this when the parent (`IslandRootView`) is drawing
    /// a single morphing shape that spans both bar and panel modes; the
    /// content is laid on top of that shared shape.
    var drawsBackdrop: Bool = true
    /// The band of the live island, with the strip below it: the title
    /// moves down into the strip, and the running ellipsis yields to the
    /// strip's mark so the island shows one running signal, not two. The
    /// waiting count and the finished marks stay in the trailing slot.
    var isLiveBand: Bool = false
    /// Width the band spans. The live island can be wider than the layout's
    /// compact width; the ears keep hugging the notch inside it.
    var bandWidth: CGFloat? = nil
    /// On a display without a notch the live island is the band itself:
    /// this line, with the mark beside it, takes the title's place.
    var liveLine: String? = nil
    /// The mark's hue beside the live line, by the kind of work.
    var liveTint: IslandLiveTint = .thinking
    /// Whether the live mark may loop; off while the silhouette morphs.
    var liveIsAnimated: Bool = true
    @Environment(\.devIslandLanguage) private var language

    /// Gap between the capsule's slots, shared with the band's width
    /// measurement in `IslandLiveStripMetrics`.
    static let capsuleSpacing: CGFloat = 9

    var body: some View {
        if drawsBackdrop {
            ZStack {
                backdrop
                    .animation(Motion.colorTransition, value: state)
                content
                    .opacity(showsContent ? 1 : 0)
            }
            .frame(width: bandWidth ?? layout.totalWidth, height: layout.barHeight)
        } else {
            // Content-only mode: no shape, no glow. Caller composes its own
            // shared backdrop.
            content
                .opacity(showsContent ? 1 : 0)
                .frame(width: bandWidth ?? layout.totalWidth, height: layout.barHeight)
        }
    }

    // MARK: - Backdrop (shape + color)

    @ViewBuilder
    private var backdrop: some View {
        if layout.hasNotch {
            NotchBarShape(
                notchWidth: layout.notchWidth,
                notchHeight: layout.notchHeight
            )
            .fill(Palette.notchBlack)
        } else {
            // Synthetic notch: flat top flush with the screen edge,
            // continuous-curvature rounded bottom corners. Same colour as
            // the hardware notch so the visual language is unified across
            // notched and non-notched Macs.
            UnevenRoundedRectangle(
                cornerRadii: RectangleCornerRadii(
                    topLeading: 0,
                    bottomLeading: NotchMetrics.syntheticCornerRadius,
                    bottomTrailing: NotchMetrics.syntheticCornerRadius,
                    topTrailing: 0
                ),
                style: .continuous
            )
            .fill(Palette.notchBlack)
        }
    }

    /// The title brightens only when the session it names is waiting on
    /// the user or has failed; ordinary progress stays one step quieter.
    private var titleColor: Color {
        switch state {
        case .waiting, .failed: return Palette.textPrimary
        case .idle, .running, .completed: return Palette.textSecondary
        }
    }

    // MARK: - Content (agent logo + state symbol)

    @ViewBuilder
    private var content: some View {
        if layout.hasNotch {
            // Dynamic Island compact layout: the Agent in the leading ear,
            // its state in the trailing one. The notch's own width is left
            // as a transparent gap so nothing renders behind the camera.
            let wingWidth = max(0, (layout.totalWidth - layout.notchWidth) / 2)
            HStack(spacing: 0) {
                ZStack { leadingMark }
                    .frame(width: wingWidth, height: layout.menuBarHeight)

                Color.clear
                    .frame(width: layout.notchWidth, height: layout.menuBarHeight)

                ZStack { statusSymbol }
                    .frame(width: wingWidth, height: layout.menuBarHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(Motion.colorTransition, value: source)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
        } else {
            // Synthetic notch: the same two slots with the current task's
            // label between them, since there is no camera to step around.
            HStack(spacing: Self.capsuleSpacing) {
                leadingMark

                if let liveLine {
                    IslandLiveBandLine(line: liveLine, state: state, tint: liveTint, isLive: liveIsAnimated)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if isLiveBand {
                    // The strip below carries the words; the band keeps
                    // only its two slots, at the island's edges.
                    Spacer(minLength: 0)
                } else {
                    Text(title)
                        .font(Typo.barTitle)
                        .foregroundStyle(titleColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(Motion.colorTransition, value: state)
                }

                statusSymbol
            }
            .frame(maxWidth: .infinity)
            .frame(height: min(28, layout.barHeight), alignment: .center)
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, NotchMetrics.capsuleInset)
            .animation(Motion.colorTransition, value: source)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, accessibilitySummary].joined(separator: L10n.string(", ", language: language)))
        }
    }

    @ViewBuilder
    private var leadingMark: some View {
        if state != .idle, let source {
            CompactAgentMark(source: source)
                .frame(width: CompactSlotMetrics.symbol, height: CompactSlotMetrics.symbol)
        }
    }

    /// The live island carries its state in the sprite's hue and motion
    /// and its count in the line, so the trailing slot stays empty there.
    @ViewBuilder
    private var statusSymbol: some View {
        if isLiveBand {
            EmptyView()
        } else {
            CompactStatusSymbol(
                state: state,
                count: attentionCount > 0 ? attentionCount : summary.waiting
            )
        }
    }

    private var accessibilitySummary: String {
        if attentionCount > 0 {
            return L10n.format("%lld pending items", language: language, Int64(attentionCount))
        }
        return summary.accessibilityLabel(language: language)
    }
}

// MARK: - Previews

#if PREVIEWS
private struct BarPreviewSample {
    let label: String
    let state: BarState
    let count: Int
}

private let barPreviewCases: [BarPreviewSample] = [
    .init(label: "Idle",      state: .idle,      count: 0),
    .init(label: "Running",   state: .running,   count: 1),
    .init(label: "Waiting",   state: .waiting,   count: 2),
    .init(label: "Completed", state: .completed, count: 3),
    .init(label: "Failed",    state: .failed,    count: 1),
]

private let notchedLayout = NotchMetrics.Layout(
    hasNotch: true,
    barHeight: 32,
    notchHeight: 32,
    menuBarHeight: 32,
    notchWidth: NotchMetrics.defaultNotchWidth,
    topMargin: 0
)

private let plainLayout = NotchMetrics.Layout(
    hasNotch: false,
    barHeight: 24,                    // idle within a 28pt menu bar
    notchHeight: 0,
    menuBarHeight: 28,
    notchWidth: NotchMetrics.defaultNotchWidth,
    topMargin: 0
)

#Preview("Bar — notched, five states") {
    VStack(spacing: 18) {
        ForEach(barPreviewCases, id: \.label) { sample in
            VStack(spacing: 6) {
                NotchBarView(
                    state: sample.state,
                    summary: .init(running: sample.state == .running ? sample.count : 0,
                                   waiting: sample.state == .waiting ? sample.count : 0,
                                   failed: sample.state == .failed ? sample.count : 0,
                                   completed: sample.state == .completed ? sample.count : 0),
                    source: "codex",
                    layout: notchedLayout
                )
                Text(sample.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
    .padding(32)
    .background(Color.gray.opacity(0.25))
}

#Preview("Bar — capsule (no notch)") {
    VStack(spacing: 14) {
        ForEach(barPreviewCases, id: \.label) { sample in
            VStack(spacing: 6) {
                NotchBarView(
                    state: sample.state,
                    summary: .init(running: sample.state == .running ? sample.count : 0,
                                   waiting: sample.state == .waiting ? sample.count : 0,
                                   failed: sample.state == .failed ? sample.count : 0,
                                   completed: sample.state == .completed ? sample.count : 0),
                    source: "codex",
                    layout: plainLayout
                )
                Text(sample.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
    .padding(32)
    .background(Color.gray.opacity(0.25))
}
#endif
