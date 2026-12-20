import AppKit
import XCTest
@testable import IslandAppLib

/// Esc collapses the island, except the one Esc an input method is waiting
/// for. These drive a real text view's marked text; they do not stand in
/// for typing with a system input method.
@MainActor
final class IslandEscapeKeyPolicyTests: XCTestCase {
    private let noReplacement = NSRange(location: NSNotFound, length: 0)

    func testTheKeyIsEscape() {
        XCTAssertEqual(IslandEscapeKeyPolicy.escapeKeyCode, 53)
    }

    func testEscCollapsesWhateverElseHasFocus() {
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: nil))
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: NSView()))
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: NSButton()))

        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: editor), "an empty editor")
        editor.string = "已经写好的理由"
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: editor), "text that is already written")
    }

    func testWhileAnInputMethodIsComposingEscIsItsToTake() {
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        editor.string = "已经写好的"
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.setMarkedText("li you", selectedRange: NSRange(location: 6, length: 0), replacementRange: noReplacement)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: editor))

        // The input method discards the candidate; what was written stays.
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: noReplacement)
        editor.unmarkText()
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "已经写好的")
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(firstResponder: editor), "the next Esc collapses")
    }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 350, height: 200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
        return window
    }

    private func key(_ keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: keyCode == 53 ? "\u{1B}" : "a",
            charactersIgnoringModifiers: keyCode == 53 ? "\u{1B}" : "a", isARepeat: false, keyCode: keyCode))
    }

    /// The editor the island uses for answers and for the reason of a
    /// denial, focused in a window, asked through the key event itself.
    func testTheIslandsOwnEditorAndTheEventOnItsWayToIt() throws {
        let editor = NativeQuestionNSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        let window = window()
        defer { window.close() }
        window.contentView?.addSubview(editor)
        XCTAssertTrue(window.makeFirstResponder(editor))
        let escape = try key(53, in: window)

        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(for: escape, keyWindow: window))
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0), replacementRange: noReplacement)
        XCTAssertFalse(IslandEscapeKeyPolicy.collapsesIsland(for: escape, keyWindow: window))
        editor.unmarkText()
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(for: escape, keyWindow: window))

        // Focus elsewhere in the same window: nothing is being composed there.
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0), replacementRange: noReplacement)
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(for: escape, keyWindow: window))
    }

    /// The question is about the window the key is going to, not about
    /// whichever window the app happens to call key.
    func testTheWindowTheEventIsGoingToIsTheOneAsked() throws {
        let composing = window(), plain = window()
        defer { composing.close(); plain.close() }
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        composing.contentView?.addSubview(editor)
        XCTAssertTrue(composing.makeFirstResponder(editor))
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0), replacementRange: noReplacement)

        let toComposing = try key(53, in: composing)
        let toPlain = try key(53, in: plain)
        XCTAssertTrue(toComposing.window === composing)
        XCTAssertTrue(toPlain.window === plain)
        XCTAssertFalse(IslandEscapeKeyPolicy.collapsesIsland(for: toComposing, keyWindow: plain))
        XCTAssertFalse(IslandEscapeKeyPolicy.collapsesIsland(for: toComposing, keyWindow: nil))
        XCTAssertTrue(IslandEscapeKeyPolicy.collapsesIsland(for: toPlain, keyWindow: composing))
    }

    /// What the monitor does with a key, start to finish: take an Esc and
    /// collapse, or hand the event on exactly as it came.
    func testTheMonitorTakesOnlyAnEscNobodyIsComposingWith() throws {
        let window = window()
        defer { window.close() }
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        window.contentView?.addSubview(editor)
        XCTAssertTrue(window.makeFirstResponder(editor))
        var collapses = 0

        let letter = try key(0, in: window)
        XCTAssertTrue(IslandEscapeKeyPolicy.localMonitorResult(for: letter, keyWindow: window) { collapses += 1 } === letter)
        XCTAssertEqual(collapses, 0, "any other key is not the monitor's business")

        let escape = try key(53, in: window)
        XCTAssertNil(IslandEscapeKeyPolicy.localMonitorResult(for: escape, keyWindow: window) { collapses += 1 })
        XCTAssertEqual(collapses, 1)

        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0), replacementRange: noReplacement)
        XCTAssertTrue(IslandEscapeKeyPolicy.localMonitorResult(for: escape, keyWindow: window) { collapses += 1 } === escape,
                      "the input method gets the very event")
        XCTAssertEqual(collapses, 1, "and the island stays open")

        editor.unmarkText()
        XCTAssertNil(IslandEscapeKeyPolicy.localMonitorResult(for: escape, keyWindow: window) { collapses += 1 })
        XCTAssertEqual(collapses, 2)
    }
}
