import SwiftUI

/// What one usage item in the menu bar draws (`MenuBarUsage`): the
/// provider's mark, then its windows. Two windows are stacked in small
/// type; one window is a single line in the size of the menu bar's own.
///
/// The ink is the environment's: in the menu bar that is the menu bar's
/// own type colour, light on a dark wallpaper and dark on a light one.
/// The percent is red from the user's alert threshold on, as on the
/// island. An old reading is all quiet.
struct MenuBarUsageLabel: View {
    let usage: MenuBarUsage

    /// The mark's badge edge; its glyph comes out near the menu bar's
    /// symbol size.
    static let logoSize: CGFloat = 18
    static let logoGap: CGFloat = 4
    static let lineFontSize: CGFloat = 12
    static let lineTokenGap: CGFloat = 4
    static let stackedFontSize: CGFloat = 8.5
    static let stackedTokenGap: CGFloat = 3
    /// Two rows of the small type sit closer than their line height.
    static let stackedRowSpacing: CGFloat = -1
    /// Room on each side of the label inside its item.
    static let sidePadding: CGFloat = 4

    var body: some View {
        let stacked = usage.quotas.count > 1
        HStack(spacing: Self.logoGap) {
            AgentLogoBadge(source: usage.source, size: Self.logoSize,
                           ink: usage.isFresh ? Color.primary : Color.secondary, badge: nil)
            VStack(alignment: .trailing, spacing: Self.stackedRowSpacing) {
                ForEach(Array(usage.quotas.enumerated()), id: \.offset) { _, quota in
                    row(quota, size: stacked ? Self.stackedFontSize : Self.lineFontSize,
                        gap: stacked ? Self.stackedTokenGap : Self.lineTokenGap)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, Self.sidePadding)
        .accessibilityHidden(true)
    }

    private func row(_ quota: MenuBarUsage.Quota, size: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            Text(verbatim: quota.label)
                .font(.system(size: size, design: .monospaced))
                .foregroundStyle(Color.secondary)
            Text(verbatim: quota.percent)
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .foregroundStyle(Self.percentStyle(quota, isFresh: usage.isFresh))
        }
    }

    enum PercentInk: Equatable { case primary, quiet, alert }

    static func percentInk(_ quota: MenuBarUsage.Quota, isFresh: Bool) -> PercentInk {
        guard isFresh else { return .quiet }
        return quota.level == .high ? .alert : .primary
    }

    private static func percentStyle(_ quota: MenuBarUsage.Quota, isFresh: Bool) -> Color {
        switch percentInk(quota, isFresh: isFresh) {
        case .primary: Color.primary
        case .quiet: Color.secondary
        case .alert: Palette.stateFailed
        }
    }
}
