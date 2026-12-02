import IslandCore
import SwiftUI

/// What Fading Glass's fixed line says (contract v7.2.93): every state that
/// has sessions, with its count, in the order the island gives attention.
enum IslandPanelFooterPresentation {
    struct Segment: Equatable, Identifiable {
        let status: TaskStatus
        let count: Int
        /// The word the header uses for the same state.
        let word: String

        var id: String { status.rawValue }
    }

    static func segments(_ summary: TaskStatusSummary) -> [Segment] {
        [
            Segment(status: .waiting, count: summary.waiting, word: "Needs you"),
            Segment(status: .failed, count: summary.failed, word: "Failed"),
            Segment(status: .running, count: summary.running, word: "Running"),
            Segment(status: .completed, count: summary.completed, word: "Completed"),
        ]
        .filter { $0.count > 0 }
    }
}

enum IslandPanelFooterMetrics {
    /// As tall as the fade is long: the list ends where the black starts to
    /// thin, so no row stands on glass.
    static let height = CGFloat(IslandGlassStyle.fadeReach)
    /// From the bottom edge to the line's own bottom. The room above it is
    /// left empty.
    static let lineBottom: CGFloat = 22
    static let dotSize: CGFloat = 7
    static let dotGap: CGFloat = 6
    static let segmentGap: CGFloat = 14
}

/// The fixed line at the bottom of the open panel in Fading Glass: counts
/// by state on the left, whatever the caller places on the right (usage,
/// once the user turned it on). It stands on the part of the panel that
/// lets the desktop through, so the session list above it stays on black
/// and never scrolls under glass.
///
/// The header already reads the counts to VoiceOver; this line is for the
/// eye and is left out of the accessibility tree.
struct IslandPanelFooter<Trailing: View>: View {
    let summary: TaskStatusSummary
    @ViewBuilder var trailing: Trailing
    @Environment(\.devIslandLanguage) private var language

    var body: some View {
        let segments = IslandPanelFooterPresentation.segments(summary)
        HStack(spacing: IslandPanelFooterMetrics.segmentGap) {
            if segments.isEmpty {
                Text(L10n.string("No sessions", language: language))
                    .font(Typo.islandFooter)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
            } else {
                ForEach(segments) { segment in
                    HStack(spacing: IslandPanelFooterMetrics.dotGap) {
                        Circle()
                            .fill(segment.status.color)
                            .frame(width: IslandPanelFooterMetrics.dotSize, height: IslandPanelFooterMetrics.dotSize)
                        // `verbatim`: an interpolated literal is a
                        // localization key (see the header's counts).
                        Text(verbatim: "\(segment.count)")
                            .font(Typo.islandFooter)
                            .monospacedDigit()
                            .foregroundStyle(Palette.textPrimary)
                        Text(L10n.string(segment.word, language: language))
                            .font(Typo.islandFooter)
                            .foregroundStyle(Palette.textPrimary)
                    }
                    .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .lineLimit(1)
        // The desktop shows through here, and it can be light: a soft dark
        // edge keeps light text readable on it.
        .shadow(color: .black.opacity(0.6), radius: 3, y: 0.5)
        .padding(.leading, NotchMetrics.panelInset + TaskCardMetrics.horizontalPadding)
        .padding(.trailing, 18)
        .padding(.bottom, IslandPanelFooterMetrics.lineBottom)
        .frame(maxWidth: .infinity)
        .frame(height: IslandPanelFooterMetrics.height, alignment: .bottom)
    }
}

private struct IslandPanelListMaxHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = NotchMetrics.panelTaskListMaxHeight
}

extension EnvironmentValues {
    /// The height the panel's list may take. Less than
    /// `NotchMetrics.panelTaskListMaxHeight` while the fixed line has its
    /// share of the panel.
    var islandPanelListMaxHeight: CGFloat {
        get { self[IslandPanelListMaxHeightKey.self] }
        set { self[IslandPanelListMaxHeightKey.self] = newValue }
    }
}
