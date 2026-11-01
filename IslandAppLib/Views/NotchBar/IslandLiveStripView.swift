import AppKit
import SwiftUI

/// The two lines under the menu-bar band while a session is live: where
/// the work is above, what it is doing below beside a shimmering mark. Both
/// are centred, so the island grows and shrinks around them symmetrically
/// as one line replaces another.
struct IslandLiveStripView: View {
    let presentation: IslandLiveActivityPresentation
    /// Continuous loops run only while the compact silhouette is at rest.
    var isLive: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(spacing: 3) {
            if let context = presentation.context {
                swapping(id: context) {
                    Text(context)
                        .font(Typo.liveContext)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            HStack(spacing: NotchMetrics.liveMarkSpacing) {
                AnimatedDotMatrixMark(
                    color: presentation.state.color,
                    size: NotchMetrics.liveMarkSize,
                    motion: markMotion,
                    pattern: markPattern,
                    intensity: presentation.state.matrixIntensity,
                    isAnimated: isLive && !reduceMotion && markMotion != .still
                )
                swapping(id: presentation.status) {
                    Text(presentation.status)
                        .font(Typo.liveStatus)
                        .foregroundStyle(Palette.textPrimary)
                }
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.horizontal, NotchMetrics.liveStripInset)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .frame(height: NotchMetrics.liveStripHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.accessibilityLabel(language: language))
    }

    /// A new line sharpens in while the old one blurs out, in place. Under
    /// Reduce Motion the swap is a plain cross-fade.
    private func swapping<Content: View>(id: String, @ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            content()
                .id(id)
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
        }
        .animation(reduceMotion ? Motion.colorTransition : Motion.liveLineSwap, value: id)
    }

    /// Running shimmers; waiting keeps the island's attention ripple; a
    /// finished state rests on its signature.
    private var markMotion: DotMatrixMark.MotionStyle {
        switch presentation.state {
        case .running: return .twinkle
        case .waiting: return .attention
        case .idle, .completed, .failed: return .still
        }
    }

    private var markPattern: DotMatrixMark.Pattern {
        presentation.state == .running ? .orbit : presentation.state.matrixPattern
    }
}

/// The strip's width has to be known to the silhouette and the window's
/// click-through region before SwiftUI lays the text out, so the lines are
/// measured here with the AppKit twins of their fonts.
enum IslandLiveStripMetrics {
    /// Sub-point differences between AppKit and SwiftUI text measurement
    /// must never show up as a mid-truncated line.
    static let measurementSlack: CGFloat = 4

    static func contentWidth(_ presentation: IslandLiveActivityPresentation) -> CGFloat {
        let context = presentation.context.map { width(of: $0, font: Typo.liveContextNSFont) } ?? 0
        let status = width(of: presentation.status, font: Typo.liveStatusNSFont)
            + NotchMetrics.liveMarkSize + NotchMetrics.liveMarkSpacing
        return ceil(max(context, status)) + measurementSlack
    }

    private static func width(of text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }
}

#if PREVIEWS
#Preview("Live strip") {
    VStack(spacing: 12) {
        ForEach([BarState.running, .waiting, .completed, .failed], id: \.self) { state in
            IslandLiveStripView(presentation: .init(
                context: "Claude Code · dev-island · main",
                status: state == .running ? "Working" : state == .waiting ? "Needs you" : "Done",
                state: state
            ))
            .frame(width: 300)
            .background(Palette.notchBlack)
        }
    }
    .padding(24)
    .background(Color.gray.opacity(0.3))
}
#endif
