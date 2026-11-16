import AppKit

/// What Esc does while the island is open and Dev Island is the active app.
///
/// Esc collapses the island and decides nothing. One Esc is not the
/// island's to take, though: while an input method is composing, Esc
/// belongs to it. It discards the half-typed candidate, and the text the
/// user has already written stays as it is. Taking that key would collapse
/// the island under someone who only meant to retype a word, and would leave
/// the composition open behind it. The next Esc, with nothing being
/// composed, collapses as always.
///
/// This is about Dev Island's own text fields. When another app is active
/// the island cannot see whether that app is composing, and Esc there still
/// collapses an open island.
public enum IslandEscapeKeyPolicy {
    /// The key code of Escape.
    public static let escapeKeyCode: UInt16 = 53

    /// Whether Esc should collapse the island, given what has keyboard
    /// focus. `false` means the event must be passed on untouched.
    @MainActor
    public static func collapsesIsland(firstResponder: NSResponder?) -> Bool {
        guard let input = firstResponder as? NSTextInputClient else { return true }
        return !input.hasMarkedText()
    }

    /// The same question for a key event: the responder is the one the
    /// event is on its way to.
    @MainActor
    public static func collapsesIsland(for event: NSEvent, keyWindow: NSWindow?) -> Bool {
        collapsesIsland(firstResponder: (event.window ?? keyWindow)?.firstResponder)
    }

    /// The whole of what the local key monitor does with one key-down.
    /// Returns the event to let it continue on its way, or `nil` after
    /// taking it: an Esc nobody is composing with collapses the island and
    /// goes no further.
    @MainActor
    public static func localMonitorResult(
        for event: NSEvent, keyWindow: NSWindow?, collapse: () -> Void
    ) -> NSEvent? {
        guard event.keyCode == escapeKeyCode,
              collapsesIsland(for: event, keyWindow: keyWindow) else { return event }
        collapse()
        return nil
    }
}
