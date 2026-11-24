import IslandCore
import SwiftUI

/// Vibe Island's approval focus. When the panel opens by itself for a
/// request, it shows that one request, oldest first, and a row to see every
/// session; answering it brings the next queued request into focus, and the
/// panel stays open while one waits. Opening the panel any other way shows
/// everything, as before.
enum AttentionFocusPolicy {
    /// A waiting request holds the panel open against the pointer leaving,
    /// focused or not: the user opened it to answer, and Vibe Island keeps
    /// it there until they have.
    static func holdsPanelOpen(pendingCount: Int) -> Bool { pendingCount > 0 }

    /// Focus holds while the panel opened by itself for a request, the user
    /// has not asked for everything, and a request waits.
    static func isFocusing(opensForAttention: Bool, showsAll: Bool, attentionCount: Int) -> Bool {
        opensForAttention && !showsAll && attentionCount > 0
    }

    /// The requests a focus shows, in queue order: the oldest, which the
    /// panel's keys act on; the one the system-wide decision chord would act
    /// on when that is another, so the chord never decides a request the
    /// user cannot see; and any holding a reply being written, so a draft is
    /// never hidden while it pauses the shortcuts of the card on show.
    static func shownItems<Item, ID: Hashable>(_ items: [Item], id: (Item) -> ID, chordTarget: ID?,
                                               drafted: Set<ID> = []) -> [Item] {
        guard let first = items.first else { return [] }
        var shown: Set<ID> = drafted
        shown.insert(id(first))
        if let chordTarget { shown.insert(chordTarget) }
        return items.filter { shown.contains(id($0)) }
    }

    /// What the focus leaves out: the other requests and every session row
    /// but the one the open was for.
    static func hiddenCount(attention: Int, shown: Int, waiting: Int, shownWaiting: Int,
                            fallbackQuestions: Int, grouped: Int) -> Int {
        max(0, attention - shown) + max(0, waiting - shownWaiting) + fallbackQuestions + grouped
    }

    /// The session a brief reveal shows alone: the one the island opened
    /// for, while nothing waits on the user (a request is always shown),
    /// the user has not asked for everything, and the session is still in
    /// the list. Nil shows the full list.
    static func resultFocus<Row>(_ focus: TaskIdentity?, rows: [Row], identity: (Row) -> TaskIdentity,
                                 focusesAttention: Bool, showsAll: Bool, pendingCount: Int) -> Row? {
        guard let focus, !focusesAttention, !showsAll, pendingCount == 0 else { return nil }
        return rows.first { identity($0) == focus }
    }

    static func showAllTitle(sessionCount: Int, language: DevIslandLanguage) -> String {
        sessionCount > 1
            ? L10n.format("Show all %lld sessions", language: language, Int64(sessionCount))
            : L10n.string("Show all sessions", language: language)
    }
}

enum HiddenSessionsPresentation {
    static func showTitle(count: Int, language: DevIslandLanguage) -> String {
        count > 1
            ? L10n.format("Show %lld hidden sessions", language: language, Int64(count))
            : L10n.string("Show 1 hidden session", language: language)
    }
}

/// The row under a focused request: "Show all N sessions", brighter under
/// the pointer. The list's last row uses it too, to bring hidden sessions
/// back.
struct AttentionShowAllRow: View {
    let title: String
    var symbol = "chevron.down"
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.devIslandLanguage) private var language
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(verbatim: title)
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(Typo.islandMeta(textSize))
            .foregroundStyle(isHovering ? Palette.textPrimary : Palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background {
                RoundedRectangle(cornerRadius: NotchMetrics.panelRowRadius, style: .continuous)
                    .fill(Palette.textPrimary.opacity(isHovering ? 0.045 : 0))
            }
            .contentShape(Rectangle())
            .animation(Motion.hoverHighlight, value: isHovering)
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { isHovering = $0 }
        .pointingHandCursor()
        .padding(.top, 2)
    }
}
