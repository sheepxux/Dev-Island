import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib

@MainActor
final class IslandExpandedTextSizeTests: XCTestCase {
    func testStandardRetainsExistingTypeScaleAndUnknownPreferenceFallsBack() {
        XCTAssertEqual(IslandExpandedTextSize(storedValue: "unknown"), .standard)
        XCTAssertEqual(IslandExpandedTextSize(storedValue: "larger"), .larger)
        XCTAssertEqual(Typo.islandHeadline(.standard), Typo.islandHeadline)
        XCTAssertEqual(Typo.islandTitle(.standard), Typo.islandTitle)
        XCTAssertEqual(Typo.islandBody(.standard), Typo.islandBody)
        XCTAssertEqual(Typo.islandMeta(.standard), Typo.islandMeta)
        XCTAssertEqual(Typo.islandLabel(.standard), Typo.islandLabel)
        XCTAssertEqual(Typo.islandCode(.standard), Typo.islandCode)
        XCTAssertNotEqual(Typo.islandBody(.larger), Typo.islandBody)
        XCTAssertEqual(IslandExpandedTextSize.standard.editorPointSize, 16)
        XCTAssertEqual(IslandExpandedTextSize.larger.editorPointSize, 18)
    }

    func testChangingReadingSizeKeepsNativeEditorDraftSelectionAndComposition() throws {
        _ = NSApplication.shared
        let model = EditorModel()
        let view = NSHostingView(rootView: EditorFixture(model: model))
        view.frame = NSRect(x: 0, y: 0, width: 380, height: 140)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 380, height: 140),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }
        layout(view)
        let editor = try XCTUnwrap(nativeViews(view).compactMap { $0 as? NativeQuestionNSTextView }.first)
        XCTAssertEqual(editor.font?.pointSize, 16)
        editor.setSelectedRange(NSRange(location: 2, length: 3))
        model.size = .larger
        layout(view)
        XCTAssertTrue(nativeViews(view).contains { $0 === editor }, "Changing size must not rebuild the answer editor")
        XCTAssertEqual(editor.string, model.text)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 3))
        XCTAssertEqual(editor.font?.pointSize, 18)

        editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        model.size = .standard
        layout(view)
        XCTAssertTrue(editor.hasMarkedText(), "Reading size must not end a Chinese input-method composition")
        XCTAssertEqual(editor.font?.pointSize, 18, "Defer font mutation while text is marked")
        editor.insertText("拼音", replacementRange: NSRange(location: NSNotFound, length: 0))
        layout(view)
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.font?.pointSize, 16)
        XCTAssertEqual(editor.string, model.text)
        XCTAssertEqual(model.submissions, 0)
    }

    private func layout(_ view: NSView) {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        view.layoutSubtreeIfNeeded()
    }

    private func nativeViews(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(nativeViews)
    }

    private final class EditorModel: ObservableObject {
        @Published var text = "Existing answer 草稿"
        @Published var size = IslandExpandedTextSize.standard
        var submissions = 0
    }

    private struct EditorFixture: View {
        @ObservedObject var model: EditorModel
        var body: some View {
            NativeQuestionTextEditor(text: $model.text, accessibilityLabel: "Answer", accessibilityHelp: "Fixture",
                                     onSubmit: { model.submissions += 1 })
                .environment(\.islandExpandedTextSize, model.size)
                .frame(width: 360)
        }
    }
}
