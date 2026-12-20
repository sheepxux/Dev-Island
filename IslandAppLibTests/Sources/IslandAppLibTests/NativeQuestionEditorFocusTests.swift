import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib

/// Real hosted bindings and AppKit scrolling with simulated window eligibility.
/// The window is never ordered front; this is not genuine foreground UI evidence.
@MainActor
final class NativeQuestionEditorFocusTests: XCTestCase {
    func testMountWithoutRequestKeepsFocusAndReadingPosition() throws {
        let host = Host()
        defer { host.close() }
        let editor = try host.editor()
        host.settle()
        XCTAssertFalse(host.window.firstResponder === editor)
        XCTAssertEqual(host.offsets, [0, 0])
        XCTAssertEqual(host.model.consumptions, 0)
        XCTAssertEqual(editor.string, host.model.text)
    }
    func testExplicitRequestRevealsWholeEditorOnceAndPreservesTextAndSelection() throws {
        let host = Host(token: UUID())
        defer { host.close() }
        let editor = try host.editor()
        let inner = try XCTUnwrap(editor.enclosingScrollView)
        let selection = NSRange(location: 2, length: 4)
        editor.setSelectedRange(selection)
        XCTAssertNotNil(host.model.focusRequestID, "The request has not reached its deferred callback")
        XCTAssertFalse(host.window.firstResponder === editor)
        host.settle()
        XCTAssertTrue(host.window.firstResponder === editor)
        XCTAssertNil(host.model.focusRequestID)
        XCTAssertEqual(host.model.consumptions, 1)
        for scroll in [host.outer, host.session] {
            let input = scroll.contentView.convert(inner.bounds, from: inner)
            XCTAssertTrue(scroll.contentView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(input),
                          "The entire editor must be visible through every ancestor reader")
        }
        XCTAssertTrue(host.offsets.allSatisfy { $0 > 0 })
        XCTAssertEqual(editor.string, host.model.text)
        XCTAssertEqual(editor.selectedRange(), selection)

        XCTAssertTrue(host.window.makeFirstResponder(nil))
        host.scrollToTop()
        host.model.help = "Updated context"
        host.settle()
        XCTAssertFalse(host.window.firstResponder === editor, "An ordinary update cannot replay a consumed request")
        XCTAssertEqual(host.offsets, [0, 0])
        XCTAssertEqual(host.model.consumptions, 1)
        XCTAssertEqual(editor.selectedRange(), selection)
    }
    func testInvalidatedQueuedRequestsCannotStealFocusOrReplayWhenEligibleAgain() throws {
        for reason in ["cleared", "disabled", "removed", "non-key"] {
            let host = Host(token: UUID())
            defer { host.close() }
            let editor = try host.editor()
            editor.setSelectedRange(NSRange(location: 1, length: 3))
            XCTAssertNotNil(host.model.focusRequestID)
            XCTAssertFalse(host.window.firstResponder === editor)
            switch reason {
            case "cleared": host.model.focusRequestID = nil
            case "disabled": host.model.editable = false; host.render(); XCTAssertFalse(editor.isEditable)
            case "removed": host.view.removeFromSuperview(); XCTAssertNil(editor.window)
            default: host.window.eligible = false
            }
            host.settle()
            XCTAssertFalse(host.window.firstResponder === editor, reason)
            XCTAssertEqual(host.offsets, [0, 0], reason)
            host.model.editable = true
            host.window.eligible = true
            if host.view.superview == nil { host.document.addSubview(host.view) }
            host.settle()
            XCTAssertFalse(host.window.firstResponder === editor, "No late retry after \(reason)")
            XCTAssertEqual(host.offsets, [0, 0], reason)
            XCTAssertEqual(editor.string, host.model.text)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 3))
        }
    }

    @MainActor private final class Model: ObservableObject {
        @Published var text = "Draft text\nSecond line"
        @Published var editable = true
        @Published var help = "Editor help"
        @Published var focusRequestID: UUID? {
            didSet { if oldValue != nil && focusRequestID == nil { consumptions += 1 } }
        }
        var consumptions = 0
        init(token: UUID?) { focusRequestID = token }
    }
    private struct Fixture: View {
        @ObservedObject var model: Model
        var body: some View {
            NativeQuestionTextEditor(text: $model.text, focusRequestID: $model.focusRequestID,
                isEditable: model.editable, accessibilityLabel: "Answer",
                accessibilityHelp: model.help, onSubmit: {})
                .frame(width: 360, height: 100, alignment: .top)
        }
    }
    private final class Window: NSWindow {
        var eligible = true
        var visibleForTest = true
        override var isKeyWindow: Bool { eligible }
        override var isVisible: Bool { visibleForTest }
    }
    private final class Document: NSView { override var isFlipped: Bool { true } }
    @MainActor private final class Host {
        let model: Model
        let view: NSHostingView<Fixture>
        let window: Window
        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let document = Document(frame: NSRect(x: 0, y: 0, width: 400, height: 1_000))
        let session = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
        let sessionDocument = Document(frame: NSRect(x: 0, y: 0, width: 420, height: 1_100))
        init(token: UUID? = nil) {
            _ = NSApplication.shared
            model = Model(token: token)
            view = NSHostingView(rootView: Fixture(model: model))
            view.frame = NSRect(x: 12, y: 780, width: 360, height: 100)
            window = Window(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: 220),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            outer.documentView = document
            document.addSubview(view)
            outer.setFrameOrigin(NSPoint(x: 10, y: 700))
            sessionDocument.addSubview(outer)
            session.documentView = sessionDocument
            window.contentView = session
            render()
        }
        var offsets: [CGFloat] { [outer.contentView.bounds.minY, session.contentView.bounds.minY] }
        func render() { view.layoutSubtreeIfNeeded(); view.displayIfNeeded() }
        func settle() {
            for _ in 0..<3 {
                render()
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            render()
        }
        func editor() throws -> NativeQuestionNSTextView {
            func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
            return try XCTUnwrap(descendants(view).compactMap { $0 as? NativeQuestionNSTextView }.first)
        }
        func scrollToTop() {
            for scroll in [outer, session] {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        func close() { window.eligible = false; window.visibleForTest = false; window.contentView = nil; window.close() }
    }
}
