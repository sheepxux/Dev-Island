import SwiftUI

/// A receipt earns its reading interval only while its whole row is visible.
/// Scrolling away or entering another editor starts a fresh interval on return.
enum IslandReceiptVisibility {
    static let duration: Duration = .milliseconds(1_200)

    static func contains(_ row: CGRect, viewportHeight: CGFloat) -> Bool {
        guard row.minY.isFinite, row.maxY.isFinite, row.height > 0,
              viewportHeight.isFinite, viewportHeight > 0 else { return false }
        // A row taller than the tray stays until the user explicitly closes
        // the panel; a clipped confirmation has not had a complete reading.
        return row.minY >= -0.5 && row.maxY <= viewportHeight + 0.5
    }
}

struct IslandReceiptTrayHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct IslandReceiptFrameKey: PreferenceKey {
    static var defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}

/// Mounted on the receipt itself, never on the surrounding list. The same
/// cancellable clock serves Hook, Codex, Hermes and OpenClaw confirmations.
struct IslandReceiptDisplayTimer<Identity: Hashable>: ViewModifier {
    let identity: Identity?
    let isLive: Bool
    var viewport: AnyHashable? = nil
    var viewportHeight: CGFloat = 0
    var duration: Duration = IslandReceiptVisibility.duration
    let onElapsed: () -> Void

    @State private var rowFrame: CGRect?

    private struct Clock: Hashable {
        let identity: Identity?
        let isVisible: Bool
    }

    func body(content: Content) -> some View {
        let isVisible = isLive && identity != nil && (viewport == nil
            || rowFrame.map { IslandReceiptVisibility.contains($0, viewportHeight: viewportHeight) } == true)
        content
            .background {
                if let viewport {
                    GeometryReader { proxy in
                        Color.clear.preference(key: IslandReceiptFrameKey.self,
                                               value: proxy.frame(in: .named(viewport)))
                    }
                }
            }
            .onPreferenceChange(IslandReceiptFrameKey.self) { rowFrame = $0 }
            .task(id: Clock(identity: identity, isVisible: isVisible)) {
                guard isVisible else { return }
                do { try await Task.sleep(for: duration) }
                catch { return }
                guard !Task.isCancelled else { return }
                onElapsed()
            }
    }
}
