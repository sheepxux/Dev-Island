import AppKit
import XCTest
import IslandCore
@testable import IslandAppLib

@MainActor
final class NativeQuestionTextEditorTests: XCTestCase {
    func testMarkedTextConsumesCommandReturnWithoutSending() {
        let (window, editor) = makeFocusedEditor()
        defer { window.close() }
        var submissions = 0
        editor.onSubmit = { submissions += 1 }
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())

        XCTAssertTrue(editor.performKeyEquivalent(with: key(command: true)))
        editor.keyDown(with: key(command: true))
        XCTAssertEqual(submissions, 0)
        XCTAssertTrue(editor.hasMarkedText(), "The shortcut must not dismiss the IME candidate session")

        editor.unmarkText()
        XCTAssertTrue(editor.performKeyEquivalent(with: key(command: true)))
        XCTAssertEqual(submissions, 1)
    }

    func testPlainReturnInsertsANewlineWithoutSending() {
        let (window, editor) = makeFocusedEditor()
        defer { window.close() }
        var submissions = 0
        editor.onSubmit = { submissions += 1 }
        editor.string = "First line"
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))

        editor.keyDown(with: key(command: false))

        XCTAssertEqual(editor.string, "First line\n")
        XCTAssertEqual(submissions, 0)
    }

    func testCommittingIMETextClearsCompositionAndAllowsExplicitSend() {
        let (window, editor) = makeFocusedEditor()
        defer { window.close() }
        var composing = false
        var submissions = 0
        editor.onCompositionChange = { composing = $0 }
        editor.onSubmit = { submissions += 1 }
        let insertion = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0), replacementRange: insertion)
        XCTAssertTrue(composing)

        editor.insertText("拼音", replacementRange: insertion)

        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertFalse(composing)
        XCTAssertEqual(editor.string, "拼音")
        XCTAssertEqual(submissions, 0)
        XCTAssertTrue(editor.performKeyEquivalent(with: key(command: true)))
        XCTAssertEqual(submissions, 1)
    }

    func testRepeatAndDisabledSubmissionCannotSend() {
        let (window, editor) = makeFocusedEditor()
        defer { window.close() }
        var submissions = 0
        editor.onSubmit = { submissions += 1 }
        XCTAssertTrue(editor.performKeyEquivalent(with: key(command: true, repeated: true)))
        XCTAssertEqual(submissions, 0)

        editor.submissionEnabled = false
        XCTAssertTrue(editor.performKeyEquivalent(with: key(command: true)))
        editor.keyDown(with: key(command: true))
        XCTAssertEqual(submissions, 0)

        editor.submissionEnabled = true
        editor.isEditable = false
        XCTAssertTrue(editor.performKeyEquivalent(with: key(command: true)))
        XCTAssertEqual(submissions, 0)
    }

    func testInactiveSurfaceDoesNotClaimCommandReturn() {
        let (window, editor) = makeFocusedEditor()
        defer { window.close() }
        var submissions = 0
        editor.onSubmit = { submissions += 1 }
        editor.shortcutEnabled = false

        _ = editor.performKeyEquivalent(with: key(command: true))

        XCTAssertEqual(submissions, 0)
    }

    func testOnlyFocusedEditorClaimsShortcutEvenWhenSubmissionIsDisabled() {
        let (window, primary) = makeFocusedEditor()
        defer { window.close() }
        let secondary = makeEditor()
        window.contentView?.addSubview(secondary)
        var primarySubmissions = 0
        var secondarySubmissions = 0
        primary.onSubmit = { primarySubmissions += 1 }
        secondary.onSubmit = { secondarySubmissions += 1 }
        secondary.submissionEnabled = false
        XCTAssertTrue(window.makeFirstResponder(secondary))

        XCTAssertFalse(primary.performKeyEquivalent(with: key(command: true)))
        XCTAssertTrue(secondary.performKeyEquivalent(with: key(command: true)))
        secondary.keyDown(with: key(command: true))
        XCTAssertEqual(primarySubmissions, 0)
        XCTAssertEqual(secondarySubmissions, 0)

        secondary.submissionEnabled = true
        XCTAssertTrue(secondary.performKeyEquivalent(with: key(command: true)))
        XCTAssertEqual(secondarySubmissions, 1)
        XCTAssertTrue(window.makeFirstResponder(primary))
        XCTAssertFalse(secondary.performKeyEquivalent(with: key(command: true)))
        XCTAssertTrue(primary.performKeyEquivalent(with: key(command: true)))
        XCTAssertEqual(primarySubmissions, 1)
        XCTAssertEqual(secondarySubmissions, 1)
    }

    func testDetachedEditorDoesNotClaimOrSubmitShortcut() {
        let editor = makeEditor()
        var submissions = 0
        editor.onSubmit = { submissions += 1 }

        XCTAssertFalse(editor.performKeyEquivalent(with: key(command: true)))
        editor.keyDown(with: key(command: true))

        XCTAssertEqual(submissions, 0)
    }

    func testEditorIdentitySeparatesNativeQuestionsAndInvalidatesChangedContent() {
        let original = question(id: "native-q-1", prompt: "Choose a plan", value: "exact-a")
        let duplicateText = question(id: "native-q-2", prompt: "Choose a plan", value: "exact-a")
        let updatedValue = question(id: "native-q-1", prompt: "Choose a plan", value: "exact-b")
        let same = NativeQuestionEditorIdentity(groupID: "group", question: original)

        XCTAssertEqual(same, NativeQuestionEditorIdentity(groupID: "group", question: original))
        XCTAssertNotEqual(same, NativeQuestionEditorIdentity(groupID: "other", question: original))
        XCTAssertNotEqual(same, NativeQuestionEditorIdentity(groupID: "group", question: duplicateText))
        XCTAssertNotEqual(same, NativeQuestionEditorIdentity(groupID: "group", question: updatedValue))
    }

    func testNativeQuestionStatusCopyIsLocalized() {
        XCTAssertEqual(L10n.string("Result not yet confirmed", language: .simplifiedChinese), "结果待确认")
        XCTAssertEqual(L10n.string("Continue in Codex", language: .simplifiedChinese), "在 Codex 中继续")
        XCTAssertEqual(L10n.string("Question handled", language: .simplifiedChinese), "问题已处理")
    }

    private func makeEditor() -> NativeQuestionNSTextView {
        _ = NSApplication.shared
        let editor = NativeQuestionNSTextView(frame: NSRect(x: 0, y: 0, width: 350, height: 94))
        editor.isRichText = false
        editor.isEditable = true
        editor.submissionEnabled = true
        editor.shortcutEnabled = true
        return editor
    }

    private func makeFocusedEditor() -> (NSWindow, NativeQuestionNSTextView) {
        let editor = makeEditor()
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 350, height: 200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
        window.contentView?.addSubview(editor)
        XCTAssertTrue(window.makeFirstResponder(editor))
        return (window, editor)
    }

    private func key(command: Bool, repeated: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero,
                        modifierFlags: command ? [.command] : [], timestamp: 0,
                        windowNumber: 0, context: nil, characters: "\r",
                        charactersIgnoringModifiers: "\r", isARepeat: repeated, keyCode: 36)!
    }

    private func question(id: String, prompt: String, value: String) -> CodexNativeQuestion {
        CodexNativeQuestion(id: id, header: "Plan", prompt: prompt,
                            options: [CodexNativeQuestionOption(id: "a", value: value, label: "A")])
    }
}
