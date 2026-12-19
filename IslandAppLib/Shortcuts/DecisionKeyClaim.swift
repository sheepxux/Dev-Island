import SwiftUI

private struct IslandDecisionRowInViewKey: EnvironmentKey {
    static let defaultValue = true
}

private struct IslandDecisionKeysLiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// False on a card's Allow and Deny while the list has scrolled them
    /// out of sight: no key may answer what cannot be seen.
    var islandDecisionRowInView: Bool {
        get { self[IslandDecisionRowInViewKey.self] }
        set { self[IslandDecisionRowInViewKey.self] = newValue }
    }

    /// True only in the real island's panel. A preview, a snapshot host, the
    /// sandbox window and the Welcome tour never take Control-Y and
    /// Control-N from other apps, because nothing they show can be decided.
    var islandDecisionKeysLive: Bool {
        get { self[IslandDecisionKeysLiveKey.self] }
        set { self[IslandDecisionKeysLiveKey.self] = newValue }
    }
}

/// Claims the system-wide decision keys for a card for exactly as long as
/// its Allow and Deny buttons are on screen and it owns the panel's keys.
///
/// Put it on the row that holds the two buttons, not on the card: the row
/// leaves the tree while a reason is being written, and the keys must go
/// with it. `onPress` is for a card that answers through its own buttons;
/// a hook request is answered by the store and passes nothing.
struct DecisionKeyClaim: ViewModifier {
    let id: IslandAttentionItem.ID
    let isActive: Bool
    var claims: DecisionKeyClaims = .shared
    var onPress: ((GlobalDecisionShortcut) -> Void)?

    @Environment(\.islandDecisionKeysLive) private var keysAreLive
    /// The list is not lazy: a row scrolled out of sight stays in the tree.
    @State private var isInView = true

    /// The card to claim for, or nil while this row must not hold the keys.
    static func claimed(
        _ id: IslandAttentionItem.ID,
        isActive: Bool,
        keysAreLive: Bool,
        isInView: Bool = true
    ) -> IslandAttentionItem.ID? {
        isActive && keysAreLive && isInView ? id : nil
    }

    /// Whether the middle of the button row is inside what the list shows;
    /// outside any list it always is.
    static func isInView(row: CGRect, visible: CGRect?) -> Bool {
        guard let visible else { return true }
        return visible.minY <= row.midY && row.midY <= visible.maxY
    }

    private var claimed: IslandAttentionItem.ID? {
        Self.claimed(id, isActive: isActive, keysAreLive: keysAreLive, isInView: isInView)
    }

    func body(content: Content) -> some View {
        content
            // The panel's own ⌃Y and ⌃N go the same way (they answer when
            // the panel has the keyboard), by the buttons reading this.
            .environment(\.islandDecisionRowInView, isInView)
            .onGeometryChange(for: Bool.self) { proxy in
                Self.isInView(row: CGRect(origin: .zero, size: proxy.size), visible: proxy.bounds(of: .scrollView))
            } action: { isInView = $0 }
            .onAppear {
                if let claimed { claims.claim(claimed) }
            }
            .onChange(of: claimed) { old, new in
                if let old { claims.release(old) }
                if let new { claims.claim(new) }
            }
            .onDisappear {
                claims.release(id)
            }
            .onReceive(claims.presses) { press in
                guard press.owner == claimed, claims.owner == claimed else { return }
                onPress?(press.shortcut)
            }
    }
}
