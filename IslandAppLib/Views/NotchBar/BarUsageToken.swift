import SwiftUI

/// One usage window at the leading end of the collapsed island: the
/// provider's mark, the window, the percent (`IslandBarUsage`).
///
/// The mark is white, not the provider's own colour as Vibe Island draws
/// it: Claude's is orange, and on this island orange means "needs you".
/// The percent is white, and red from the user's alert threshold on, as
/// in the panel's usage strip. An old reading is all quiet.
struct BarUsageToken: View {
    let usage: IslandBarUsage

    /// The mark's badge edge: its glyph comes out at the light's 10 pt.
    static let logoSize: CGFloat = 16
    static let logoGap: CGFloat = UsageHeaderStripMetrics.logoGap
    static let tokenGap: CGFloat = UsageHeaderStripMetrics.tokenGap
    static let quietOpacity = 0.55

    var body: some View {
        let quiet = Palette.textPrimary.opacity(Self.quietOpacity)
        HStack(spacing: Self.logoGap) {
            AgentLogoBadge(source: usage.source, size: Self.logoSize,
                           ink: usage.isFresh ? Palette.textPrimary : quiet, badge: nil)
            HStack(spacing: Self.tokenGap) {
                Text(verbatim: usage.label)
                    .font(Typo.islandUsage)
                    .foregroundStyle(quiet)
                Text(verbatim: usage.percent)
                    .font(Typo.islandUsageStrong)
                    .foregroundStyle(Self.percentColor(usage))
                    .contentTransition(.numericText())
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityHidden(true)
    }

    static func percentColor(_ usage: IslandBarUsage) -> Color {
        guard usage.isFresh else { return Palette.textPrimary.opacity(quietOpacity) }
        return usage.level == .high ? Palette.stateFailed : Palette.textPrimary
    }

    /// The token's width, measured with the AppKit twins of its fonts: the
    /// island's width is known before SwiftUI lays the slot out.
    static func width(_ usage: IslandBarUsage) -> CGFloat {
        let label = (usage.label as NSString).size(withAttributes: [.font: Typo.islandUsageNSFont]).width
        let percent = (usage.percent as NSString).size(withAttributes: [.font: Typo.islandUsageStrongNSFont]).width
        return logoSize + logoGap + label + tokenGap + percent
    }
}
