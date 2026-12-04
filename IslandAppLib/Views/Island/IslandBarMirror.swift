import IslandCore
import Observation
import SwiftUI

/// Everything the compact island's bar is drawn from, at one moment.
///
/// The island builds one of these for its own bar and leaves a copy in
/// `IslandBarMirror`, so Settings can draw the same bar, from the same
/// values, in its live preview (contract v7.2.97).
struct IslandBarSnapshot: Equatable {
    var state: BarState
    var summary: TaskStatusSummary
    var title: String
    var attentionCount: Int
    var source: String?
    var layout: NotchMetrics.Layout
    var bandWidth: CGFloat
    var liveTint: IslandLiveTint
    var liveIsCompacting: Bool
    var centerStatus: String?
    var resultMark: ResultMark?
    var usage: IslandBarUsage? = nil

    /// The island with nothing going on: what the preview shows before the
    /// island itself has drawn.
    static func idle(layout: NotchMetrics.Layout) -> IslandBarSnapshot {
        IslandBarSnapshot(
            state: .idle, summary: TaskStatusSummary(), title: "No sessions", attentionCount: 0, source: nil,
            layout: layout, bandWidth: layout.collapsedWidth(showsSession: false), liveTint: .thinking,
            liveIsCompacting: false, centerStatus: nil, resultMark: nil)
    }

    /// The bar itself. The island draws it without a backdrop, on its
    /// morphing surface; the preview lets it draw its own.
    func bar(drawsBackdrop: Bool, liveIsAnimated: Bool, liveAccessibilityLabel: String? = nil) -> NotchBarView {
        NotchBarView(
            state: state,
            summary: summary,
            title: title,
            attentionCount: attentionCount,
            source: source,
            layout: layout,
            showsContent: true,
            drawsBackdrop: drawsBackdrop,
            bandWidth: bandWidth,
            liveTint: liveTint,
            liveIsCompacting: liveIsCompacting,
            liveIsAnimated: liveIsAnimated,
            liveAccessibilityLabel: liveAccessibilityLabel,
            centerStatus: centerStatus,
            resultMark: resultMark,
            usage: usage
        )
    }
}

/// What the island's bar shows now. Written by the island, read by
/// Settings' live preview. Nothing leaves the app.
@MainActor
@Observable
final class IslandBarMirror {
    static let shared = IslandBarMirror()
    var snapshot: IslandBarSnapshot?
}
