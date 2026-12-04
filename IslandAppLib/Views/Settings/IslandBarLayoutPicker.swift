import SwiftUI

/// Display › Layout: two cards under the live preview, one chosen. Vibe
/// Island has the same choice in the same place (seen hands-on, 1.0.57);
/// the little drawings and the words are this project's own.
struct IslandBarLayoutPicker: View {
    @Binding var selection: String
    @Environment(\.devIslandLanguage) private var language

    private var style: IslandBarLayoutStyle { IslandBarLayoutStyle(rawValue: selection) ?? .clean }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(IslandBarLayoutStyle.allCases, id: \.self) { option in
                card(option)
            }
        }
        .padding(.vertical, 4)
    }

    static func title(_ style: IslandBarLayoutStyle) -> String {
        style == .clean ? "Clean" : "Detailed"
    }

    static func subtitle(_ style: IslandBarLayoutStyle) -> String {
        style == .clean ? "Narrow, clear of the menu bar's icons" : "Wider, with a longer status line"
    }

    private func card(_ option: IslandBarLayoutStyle) -> some View {
        let isSelected = option == style
        return Button {
            selection = option.rawValue
        } label: {
            VStack(spacing: 6) {
                IslandBarLayoutThumbnail(style: option)
                VStack(spacing: 1) {
                    Text(L10n.string(Self.title(option), language: language))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(L10n.string(Self.subtitle(option), language: language))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(isSelected ? 0.06 : 0.03))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.10),
                                  lineWidth: isSelected ? 1.5 : 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string(Self.title(option), language: language))
        .accessibilityValue(L10n.string(Self.subtitle(option), language: language))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A small drawing of the collapsed island in one layout: its light, the
/// centre line (longer in the detailed one) and the count.
struct IslandBarLayoutThumbnail: View {
    let style: IslandBarLayoutStyle

    static let height: CGFloat = 14
    /// In proportion to the islands themselves: 194 and 328 pt.
    static func width(_ style: IslandBarLayoutStyle) -> CGFloat { style == .clean ? 58 : 98 }

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Palette.stateRunning)
                .frame(width: 4, height: 4)
            Spacer(minLength: 4)
            Capsule()
                .fill(Color.white.opacity(0.75))
                .frame(width: style == .clean ? 16 : 44, height: 2.5)
            Spacer(minLength: 4)
            Capsule()
                .fill(Color.white.opacity(0.9))
                .frame(width: 4, height: 4)
        }
        .padding(.horizontal, 6)
        .frame(width: Self.width(style), height: Self.height)
        .background(
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: 6, bottomTrailing: 6, topTrailing: 0),
                                   style: .continuous)
                .fill(Palette.notchBlack)
        )
        .accessibilityHidden(true)
    }
}
