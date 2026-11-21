import SwiftUI

private struct IslandDecisionKeysLiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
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

    /// The card to claim for, or nil while this row must not hold the keys.
    static func claimed(
        _ id: IslandAttentionItem.ID,
        isActive: Bool,
        keysAreLive: Bool
    ) -> IslandAttentionItem.ID? {
        isActive && keysAreLive ? id : nil
    }

    private var claimed: IslandAttentionItem.ID? {
        Self.claimed(id, isActive: isActive, keysAreLive: keysAreLive)
    }

    func body(content: Content) -> some View {
        content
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
