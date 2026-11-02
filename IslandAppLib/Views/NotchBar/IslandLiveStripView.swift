import AppKit
import SwiftUI

extension IslandLiveTint {
    /// The sprite's hue while the session works. Warm neutral for thought,
    /// a cool white for reading, amber for making, mint for a command: all
    /// light enough to bloom on black, none the orange that means waiting.
    var color: Color {
        switch self {
        case .thinking: return Color(hex: 0xF3E4C4)
        case .reading: return Color(hex: 0xD2E2FF)
        case .making: return Color(hex: 0xFFD28A)
        case .running: return Color(hex: 0xBDEFCB)
        }
    }
}

/// The mark that keeps time beside a live line: a pixel sprite that works
/// in stepped frames while the session works, pulses while it waits, and
/// rests on its signature once it is done.
struct IslandLiveMark: View {
    let state: BarState
    var tint: IslandLiveTint = .thinking
    /// Continuous loops run only while the compact silhouette is at rest.
    var isLive: Bool = true
    var size: CGFloat = NotchMetrics.liveMarkSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PixelSpriteMark(
            state: state,
            color: state == .running ? tint.color : state.color,
            size: size,
            isAnimated: isLive && !reduceMotion
        )
    }
}

/// A new line sharpens in while the old one blurs out, in place. Under
/// Reduce Motion the swap is a plain cross-fade.
private struct IslandLiveSwap<Content: View>: View {
    let id: String
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            content()
                .id(id)
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
        }
        .animation(reduceMotion ? Motion.colorTransition : Motion.liveLineSwap, value: id)
    }
}

/// The live line inside the menu-bar band of a display without a notch:
/// the mark and one line of text where the bar used to show its title.
struct IslandLiveBandLine: View {
    let line: String
    let state: BarState
    var tint: IslandLiveTint = .thinking
    var isLive: Bool = true

    var body: some View {
        HStack(spacing: NotchMetrics.liveMarkSpacing) {
            IslandLiveMark(state: state, tint: tint, isLive: isLive)
            IslandLiveSwap(id: line) {
                Text(line)
                    .font(Typo.barTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The two lines under the menu-bar band of a notched display, where the
/// camera leaves no room for words in the band itself: where the work is
/// above, what it is doing below beside the mark. Both are centred, so the
/// island grows and shrinks around them symmetrically.
struct IslandLiveStripView: View {
    let presentation: IslandLiveActivityPresentation
    var isLive: Bool = true

    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        VStack(spacing: 3) {
            if let context = presentation.context {
                IslandLiveSwap(id: context) {
                    Text(context)
                        .font(Typo.liveContext)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            HStack(spacing: NotchMetrics.liveMarkSpacing) {
                IslandLiveMark(state: presentation.state, tint: presentation.tint, isLive: isLive)
                IslandLiveSwap(id: presentation.status) {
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
}

/// The island's width has to be known to the silhouette and the window's
/// click-through region before SwiftUI lays the text out, so the lines are
/// measured here with the AppKit twins of their fonts.
enum IslandLiveStripMetrics {
    /// Sub-point differences between AppKit and SwiftUI text measurement
    /// must never show up as a mid-truncated line.
    static let measurementSlack: CGFloat = 4

    /// The strip's longer line, mark included.
    static func contentWidth(_ presentation: IslandLiveActivityPresentation) -> CGFloat {
        let context = presentation.context.map { width(of: $0, font: Typo.liveContextNSFont) } ?? 0
        let status = width(of: presentation.status, font: Typo.liveStatusNSFont)
            + NotchMetrics.liveMarkSize + NotchMetrics.liveMarkSpacing
        return ceil(max(context, status)) + measurementSlack
    }

    /// Everything the synthetic band lays out between its horizontal
    /// padding: the Agent mark, the live line, and the trailing slot when a
    /// state symbol occupies it. Mirrors `NotchBarView`'s capsule layout.
    static func bandContentWidth(line: String, showsLeadingMark: Bool, showsStatusSymbol: Bool) -> CGFloat {
        var total = NotchMetrics.liveMarkSize + NotchMetrics.liveMarkSpacing
            + width(of: line, font: Typo.barTitleNSFont)
        if showsLeadingMark {
            total += CompactSlotMetrics.logoBadge + NotchBarView.capsuleSpacing
        }
        if showsStatusSymbol {
            total += CompactSlotMetrics.symbol + NotchBarView.capsuleSpacing
        }
        return ceil(total) + measurementSlack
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
                bandLine: state == .running ? "Read sidebar.tsx · 741 lines" : "dev-island",
                state: state,
                tint: .reading
            ))
            .frame(width: 300)
            .background(Palette.notchBlack)
        }
    }
    .padding(24)
    .background(Color.gray.opacity(0.3))
}
#endif
