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
    /// The room kept under the list. Taller than the fade is long (it was
    /// the fade's own length until contract v7.2.103 shortened the fade),
    /// so the list ends on black and no row stands on glass.
    static let height: CGFloat = 100
    /// From the bottom edge to the bottom of the line's plate. The room
    /// above it is left empty.
    static let lineBottom: CGFloat = 17
    static let dotSize: CGFloat = 7
    static let dotGap: CGFloat = 6
    static let segmentGap: CGFloat = 14
    /// The dark plate under each side of the line: the desktop shows
    /// through this part of the panel, and it may be white with text on it.
    static let plateOpacity = 0.62
    static let plateInsetX: CGFloat = 10
    static let plateInsetY: CGFloat = 5
}

/// The fixed line at the bottom of the open panel in Fading Glass: counts
/// by state on the left, whatever the caller places on the right (usage,
/// once the user turned it on), each on a dark plate of its own. It stands on the part of the panel that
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
        HStack(spacing: 0) {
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
          }
          .islandPanelFooterPlate()
          Spacer(minLength: 12)
          trailing
        }
        .lineLimit(1)
        // The words keep the header's column: the plate reaches out past it.
        .padding(.leading, NotchMetrics.panelInset + TaskCardMetrics.horizontalPadding
                 - IslandPanelFooterMetrics.plateInsetX)
        .padding(.trailing, 18 - IslandPanelFooterMetrics.plateInsetX)
        .padding(.bottom, IslandPanelFooterMetrics.lineBottom)
        .frame(maxWidth: .infinity)
        .frame(height: IslandPanelFooterMetrics.height, alignment: .bottom)
    }
}

/// A dark plate under one side of the fixed line. On the owner's screen the
/// line stood over a white page with black text and could not be read
/// (seen in a recording of the real island, 2026-12-02); a shadow on the
/// letters was not enough. Whoever fills the line's right side puts its own
/// plate under what it places there, so an empty side draws nothing.
private struct IslandPanelFooterPlate: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, IslandPanelFooterMetrics.plateInsetX)
            .padding(.vertical, IslandPanelFooterMetrics.plateInsetY)
            .background {
                Capsule().fill(Palette.notchBlack.opacity(IslandPanelFooterMetrics.plateOpacity))
            }
    }
}

extension View {
    func islandPanelFooterPlate() -> some View { modifier(IslandPanelFooterPlate()) }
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
