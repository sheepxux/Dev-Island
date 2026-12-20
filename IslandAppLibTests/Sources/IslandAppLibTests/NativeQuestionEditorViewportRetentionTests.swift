import AppKit
import XCTest
@testable import IslandAppLib

/// Native geometry and observer regressions, not key-window or OS IME acceptance.
/// Positive cases explicitly inject the focus eligibility input into the helper;
/// the real NSWindow stays unordered and non-key. The ordinary QA App must still
/// verify its production predicate with a genuinely focused, visible editor.
@MainActor
final class NativeQuestionEditorViewportRetentionTests: XCTestCase {
    func testPreviouslyVisibleInputSurvivesTheObservedReadingSizeReflow() throws {
        let host = Host()
        defer { host.close() }
        XCTAssertFalse(host.window.isKeyWindow)
        XCTAssertTrue(host.inputIsVisible)
        XCTAssertTrue(host.selectionIsVisible)
        let text = host.editor.string
        let selection = host.editor.selectedRange()
        let editor = host.editor
        let innerOrigin = host.inner.contentView.bounds.origin

        // Reproduce the real QA geometry: the outer reader was at 944 when
        // Standard -> Larger moved the editor down by 178 points.
        host.reflow()
        XCTAssertFalse(host.inputIsVisible, "The fixture must first reproduce the offscreen input")
        XCTAssertFalse(host.selectionIsVisible)
        XCTAssertEqual(host.readerOrigin, 944, accuracy: 0.5)
        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()

        XCTAssertTrue(host.inputIsVisible, "Reflow must retain the previously visible input in the reader")
        XCTAssertTrue(host.selectionIsVisible, "The selected answer text must be visible again")
        XCTAssertGreaterThan(host.readerOrigin, 944)
        XCTAssertLessThan(host.readerOrigin, host.maximumReaderOrigin - 1,
                          "Retain the input without unconditionally jumping to the document's bottom")
        XCTAssertTrue(host.inner.documentView === editor)
        XCTAssertEqual(editor.string, text)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(host.inner.contentView.bounds.origin, innerOrigin)
        let revealedOrigin = host.readerOrigin
        host.retention.reconcileGeometry()
        XCTAssertEqual(host.readerOrigin, revealedOrigin, accuracy: 0.5,
                       "A settled layout must not keep moving the reader")
    }

    func testNativeFrameObserversRevealWithoutAnExplicitReconcileCall() {
        let host = Host()
        defer { host.close() }
        XCTAssertTrue(host.inputIsVisible)
        host.reflow()
        XCTAssertFalse(host.inputIsVisible)

        host.waitForInputVisibility()

        XCTAssertTrue(host.inputIsVisible,
                      "Ancestor frame notifications must reach the retained native coordinator")
        XCTAssertTrue(host.selectionIsVisible)
    }

    func testViewportHeightReductionRetainsVisibleInputWithoutResettingToPrompt() {
        let host = Host()
        defer { host.close() }
        XCTAssertTrue(host.inputIsVisible)
        host.window.setContentSize(NSSize(width: 400, height: 120))
        host.outer.layoutSubtreeIfNeeded()
        XCTAssertFalse(host.inputIsVisible)

        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()

        XCTAssertTrue(host.inputIsVisible)
        XCTAssertTrue(host.selectionIsVisible)
        XCTAssertGreaterThan(host.readerOrigin, 944)
        XCTAssertEqual(host.editor.string, "First draft 第一题")
    }

    func testAnUnorderedWindowDoesNotBecomeEligibleJustBecauseItHasAFirstResponder() {
        let host = Host(useProductionFocusPredicate: true)
        defer { host.close() }
        XCTAssertTrue(host.window.makeFirstResponder(host.editor))
        XCTAssertTrue(host.window.firstResponder === host.editor)
        XCTAssertFalse(host.window.isKeyWindow,
                       "Do not substitute an offscreen first responder for actual key-window focus")
        host.retention.focusDidChange()
        host.reflow()
        let origin = host.readerOrigin

        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()
        host.drainCallbacks()

        XCTAssertEqual(host.readerOrigin, origin, accuracy: 0.5)
        XCTAssertFalse(host.inputIsVisible)
    }

    func testLostFocusBeforeDeferredLayoutDoesNotPullTheReaderBack() {
        let host = Host()
        defer { host.close() }
        host.reflow()
        host.focus.eligible = false
        host.retention.focusDidChange()
        let origin = host.readerOrigin

        host.retention.reconcileGeometry()
        host.drainCallbacks()

        XCTAssertEqual(host.readerOrigin, origin, accuracy: 0.5)
        XCTAssertFalse(host.inputIsVisible)
    }

    func testScrollingAwayBeforeReflowDoesNotRestoreOldVisibilityEligibility() {
        let host = Host()
        defer { host.close() }
        XCTAssertTrue(host.inputIsVisible)
        host.scrollReader(to: 0)
        XCTAssertFalse(host.inputIsVisible)
        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()
        host.reflow()

        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()
        host.drainCallbacks()

        XCTAssertEqual(host.readerOrigin, 0, accuracy: 0.5,
                       "A focused editor does not override the user's deliberate reading position")
        XCTAssertFalse(host.inputIsVisible)
    }

    func testScrollingAwayWhileReflowIsQueuedCancelsTheOldReveal() {
        let host = Host()
        defer { host.close() }
        host.reflow()
        host.retention.prepareForUpdate()
        // No run-loop turn between scheduling geometry work and the user's
        // origin change: a delayed reveal must not win this race.
        host.scrollReader(to: 0)

        host.retention.reconcileGeometry()
        host.drainCallbacks()

        XCTAssertEqual(host.readerOrigin, 0, accuracy: 0.5)
        XCTAssertFalse(host.inputIsVisible)
    }

    func testPreparingUnchangedGeometryDoesNotMoveReadingOrChangeTheAnswer() {
        let host = Host()
        defer { host.close() }
        let origin = host.readerOrigin
        let text = host.editor.string
        let selection = host.editor.selectedRange()

        // A same-question snapshot can update the representable without
        // changing geometry. The existing four surface tests cover its model.
        for _ in 0..<3 {
            host.retention.prepareForUpdate()
            host.retention.reconcileGeometry()
        }
        host.drainCallbacks()

        XCTAssertEqual(host.readerOrigin, origin, accuracy: 0.5)
        XCTAssertEqual(host.editor.string, text)
        XCTAssertEqual(host.editor.selectedRange(), selection)
    }

    func testInvalidationPreventsQueuedAndLaterAncestorNotificationsFromScrolling() {
        let host = Host()
        defer { host.close() }
        host.reflow()
        host.retention.prepareForUpdate()
        host.retention.invalidate()
        let origin = host.readerOrigin

        // Keep the old coordinator alive so this checks invalidation rather
        // than merely relying on a weak reference becoming nil.
        host.retention.reconcileGeometry()
        host.drainCallbacks()
        host.inner.setFrameOrigin(NSPoint(x: 12, y: 1237))
        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()
        host.drainCallbacks()

        XCTAssertEqual(host.readerOrigin, origin, accuracy: 0.5)
        XCTAssertFalse(host.inputIsVisible)
    }

    func testGeometryRetentionDoesNotRewriteAnActiveMarkedTextSession() {
        let host = Host()
        defer { host.close() }
        host.editor.setSelectedRange(NSRange(location: 3, length: 0))
        host.editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0),
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(host.editor.hasMarkedText())
        let text = host.editor.string
        let selected = host.editor.selectedRange()
        let marked = host.editor.markedRange()
        let font = host.editor.font
        host.retention.focusDidChange()
        XCTAssertTrue(host.inputIsVisible)
        host.reflow()

        host.retention.prepareForUpdate()
        host.retention.reconcileGeometry()
        host.drainCallbacks()

        XCTAssertTrue(host.inputIsVisible)
        XCTAssertTrue(host.editor.hasMarkedText())
        XCTAssertEqual(host.editor.string, text)
        XCTAssertEqual(host.editor.selectedRange(), selected)
        XCTAssertEqual(host.editor.markedRange(), marked)
        XCTAssertEqual(host.editor.font, font)
        // Font deferral/commit through the actual representable remains in
        // testSameQuestionUpdatesPreserveMarkedTextUntilNativeCommit.
    }

    @MainActor private final class FocusInput {
        var eligible = true
    }

    private final class FlippedDocument: NSView {
        override var isFlipped: Bool { true }
    }

    @MainActor private final class Host {
        let window: NSWindow
        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 190))
        let document = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 400, height: 1134))
        let inner = NSScrollView(frame: NSRect(x: 12, y: 1049, width: 359, height: 56))
        let editor = NativeQuestionNSTextView(frame: NSRect(x: 0, y: 0, width: 359, height: 56))
        let focus = FocusInput()
        var retention: NativeQuestionEditorViewportRetention!

        init(useProductionFocusPredicate: Bool = false) {
            _ = NSApplication.shared
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 190),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            outer.borderType = .noBorder
            outer.hasHorizontalScroller = false
            outer.hasVerticalScroller = false
            outer.verticalScrollElasticity = .none
            outer.documentView = document
            inner.borderType = .noBorder
            inner.hasHorizontalScroller = false
            inner.hasVerticalScroller = false
            inner.verticalScrollElasticity = .none
            editor.isRichText = false
            editor.isEditable = true
            editor.isSelectable = true
            editor.isVerticallyResizable = true
            editor.isHorizontallyResizable = false
            editor.autoresizingMask = [.width]
            editor.textContainerInset = NSSize(width: 9, height: 7)
            editor.textContainer?.lineFragmentPadding = 0
            editor.textContainer?.widthTracksTextView = true
            editor.textContainer?.containerSize = NSSize(width: 359, height: CGFloat.greatestFiniteMagnitude)
            editor.font = .systemFont(ofSize: 16)
            editor.string = "First draft 第一题"
            editor.setSelectedRange(NSRange(location: 6, length: 5))
            inner.documentView = editor
            document.addSubview(inner)
            window.contentView = outer
            outer.layoutSubtreeIfNeeded()
            scrollReader(to: 944)
            if useProductionFocusPredicate {
                retention = NativeQuestionEditorViewportRetention(editor: editor, scrollView: inner)
            } else {
                let input = focus
                retention = NativeQuestionEditorViewportRetention(editor: editor, scrollView: inner,
                                                                   isFocused: { _ in input.eligible })
            }
        }

        var readerOrigin: CGFloat { outer.contentView.bounds.minY }
        var maximumReaderOrigin: CGFloat {
            max(document.bounds.minY, document.bounds.maxY - outer.contentView.bounds.height)
        }
        var inputRect: NSRect { document.convert(inner.bounds, from: inner) }
        var inputIsVisible: Bool {
            outer.contentView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(inputRect)
        }
        var selectionIsVisible: Bool {
            guard let layout = editor.layoutManager, let container = editor.textContainer else { return false }
            layout.ensureLayout(for: container)
            let glyphs = layout.glyphRange(forCharacterRange: editor.selectedRange(), actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
            return outer.contentView.bounds.insetBy(dx: -0.5, dy: -0.5)
                .contains(document.convert(rect, from: editor))
        }

        func reflow() {
            document.setFrameSize(NSSize(width: 400, height: 1312))
            inner.setFrameOrigin(NSPoint(x: 12, y: 1227))
            window.setContentSize(NSSize(width: 400, height: 194))
            outer.layoutSubtreeIfNeeded()
        }

        func scrollReader(to y: CGFloat) {
            outer.contentView.scroll(to: NSPoint(x: 0, y: y))
            outer.reflectScrolledClipView(outer.contentView)
        }

        func drainCallbacks() {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            outer.layoutSubtreeIfNeeded()
        }

        func waitForInputVisibility() {
            let deadline = ProcessInfo.processInfo.systemUptime + 1
            while !inputIsVisible && ProcessInfo.processInfo.systemUptime < deadline {
                drainCallbacks()
            }
        }

        func close() {
            retention.invalidate()
            window.contentView = nil
            window.close()
        }
    }
}
