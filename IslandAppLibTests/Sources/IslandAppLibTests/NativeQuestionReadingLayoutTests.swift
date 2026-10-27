import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Real NSScrollView/NSTextView regressions with an in-memory coordinator.
/// Page changes below exercise model-driven rendering, not button activation.
/// Genuine button, status-frame and receipt acceptance belongs to the separate
/// normal-app harness: SwiftUI does not expose its AX tree in this XCTest host.
@MainActor
final class NativeQuestionReadingLayoutTests: XCTestCase {
    func testCoordinatorPageChangesStartLongQuestionsAtTopAndRetainDrafts() throws {
        for kind in [CodexQuestionKind.asynchronous, .blocking] {
            for language in [DevIslandLanguage.english, .simplifiedChinese] {
                for size in IslandExpandedTextSize.allCases {
                    let host = Host(kind: kind, language: language, size: size)
                    defer { host.close() }
                    let originalDrafts = host.entry?.drafts
                    XCTAssertEqual(host.questions[0].prompt, host.questions[1].prompt)
                    XCTAssertNotEqual(host.questions[0].id, host.questions[1].id)
                    try host.assertLongReader()
                    try host.assertAtTop()
                    let firstEditor = try host.editor()
                    XCTAssertTrue(host.window.makeFirstResponder(firstEditor))
                    try host.scroll(to: 1)

                    // This deliberately tests coordinator updates, not Next's guard/action.
                    host.coordinator.setPage(groupID: "reading-group", index: 1)
                    host.layout()
                    XCTAssertEqual(host.entry?.pageIndex, 1)
                    try host.assertLongReader()
                    try host.assertAtTop()
                    let secondEditor = try host.editor()
                    XCTAssertEqual(secondEditor.string, "Second draft 第二题")
                    XCTAssertFalse(secondEditor === firstEditor)
                    XCTAssertFalse(host.window.firstResponder === secondEditor,
                                   "A new question must not autofocus its editor and hide the prompt")
                    try host.scroll(to: 1)
                    host.coordinator.setPage(groupID: "reading-group", index: 0)
                    host.layout()
                    try host.assertAtTop()
                    XCTAssertEqual(try host.editor().string, "First draft 第一题")
                    XCTAssertEqual(host.entry?.drafts, originalDrafts,
                                   "Both stored answer modes, selected options and text must survive the page change")
                    XCTAssertEqual(host.model.sendCount, 0)
                    XCTAssertEqual(host.transport.sendCount, 0)
                }
            }
        }
    }

    func testChangedQuestionPayloadStartsAtPromptWhileKeepingTheSameNativeID() throws {
        for changesPrompt in [true, false] {
            let host = Host(kind: .asynchronous, count: 1)
            defer { host.close() }
            let old = host.questions[0]
            let updatedOptions = old.options.enumerated().map { index, option in
                CodexNativeQuestionOption(id: option.id, value: option.value, label: option.label,
                    detail: !changesPrompt && index == 0 ? "Updated option detail 更新后的选项说明" : option.detail)
            }
            let updated = CodexNativeQuestion(id: old.id, header: old.header,
                prompt: changesPrompt ? "Updated requirements 更新后的要求\n" + old.prompt : old.prompt,
                options: updatedOptions, allowsFreeText: old.allowsFreeText,
                allowsMultipleSelection: old.allowsMultipleSelection)
            let group = CodexNativeQuestionGroup(id: "reading-group", hostID: "local", conversationID: "reading-thread",
                turnID: "reading-turn", sourceItemID: "reading-item", kind: .asynchronous, questions: [updated])
            try host.assertLongReader()
            try host.scroll(to: 1)
            XCTAssertGreaterThan(try host.distanceFromTop(), 100)
            host.apply(revision: 2, group: group)
            host.layout()
            XCTAssertEqual(host.entry?.currentQuestion, updated)
            try host.assertLongReader()
            try host.assertAtTop()
            // Changed question semantics may invalidate its old draft. That is
            // the coordinator's existing rule, not same-question IME continuity.
            XCTAssertEqual(host.model.sendCount, 0)
            XCTAssertEqual(host.transport.sendCount, 0)
        }
    }

    func testSameQuestionSnapshotDraftAndReadingPreferencesPreserveEditorAndSelection() throws {
        let host = Host(kind: .asynchronous)
        defer { host.close() }
        let editor = try host.editor()
        XCTAssertTrue(host.window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.insertText(" user edit ", replacementRange: NSRange(location: NSNotFound, length: 0))
        host.layout()
        XCTAssertEqual(host.entry?.currentDraft?.text, editor.string)
        editor.setSelectedRange(NSRange(location: 3, length: 4))
        try host.scroll(to: 0.4)
        let selected = editor.selectedRange()
        let draft = host.entry?.currentDraft
        let offset = try host.distanceFromTop()

        host.apply(revision: 2)
        host.layout()
        try host.assertEditor(editor, selection: selected, marked: false)
        XCTAssertEqual(try host.distanceFromTop(), offset, accuracy: 2)
        host.coordinator.setCapabilities(blocking: false, asynchronous: false)
        host.layout()
        try host.assertEditor(editor, selection: selected, marked: false)
        XCTAssertGreaterThan(try host.distanceFromTop(), 100,
                             "Showing a same-question availability notice must not reset reading")
        host.model.size = .larger
        host.model.language = .simplifiedChinese
        host.model.contextTitle += " · 同一会话"
        host.layout()
        try host.assertEditor(editor, selection: selected, marked: false)
        XCTAssertGreaterThan(try host.distanceFromTop(), 100)
        XCTAssertEqual(editor.font?.pointSize, IslandExpandedTextSize.larger.editorPointSize)
        XCTAssertEqual(host.entry?.currentDraft, draft)
        XCTAssertEqual(host.model.sendCount, 0)
        XCTAssertEqual(host.transport.sendCount, 0)
    }

    func testSameQuestionUpdatesPreserveMarkedTextUntilNativeCommit() throws {
        let host = Host(kind: .asynchronous)
        defer { host.close() }
        let editor = try host.editor()
        XCTAssertTrue(host.window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        host.layout()
        let selection = editor.selectedRange()
        let markedRange = editor.markedRange()
        let text = editor.string
        let draft = host.entry?.currentDraft
        try host.scroll(to: 0.4)
        host.apply(revision: 2)
        host.coordinator.setCapabilities(blocking: false, asynchronous: false)
        host.model.size = .larger
        host.model.language = .simplifiedChinese
        host.layout()
        try host.assertEditor(editor, selection: selection, marked: true)
        XCTAssertEqual(editor.markedRange(), markedRange)
        XCTAssertEqual(editor.string, text)
        XCTAssertEqual(host.entry?.currentDraft, draft)
        XCTAssertGreaterThan(try host.distanceFromTop(), 100)
        XCTAssertEqual(editor.font?.pointSize, IslandExpandedTextSize.standard.editorPointSize,
                       "Defer font mutation until the IME candidate commits")

        editor.insertText("拼音", replacementRange: NSRange(location: NSNotFound, length: 0))
        host.layout()
        XCTAssertTrue(try host.editor() === editor)
        XCTAssertTrue(host.window.firstResponder === editor)
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.font?.pointSize, IslandExpandedTextSize.larger.editorPointSize)
        XCTAssertEqual(host.entry?.currentDraft?.text, editor.string)
        XCTAssertTrue(editor.string.contains("拼音"))
        XCTAssertEqual(host.entry?.drafts["question-b"]?.text, "Second draft 第二题")
        XCTAssertEqual(host.model.sendCount, 0)
        XCTAssertEqual(host.transport.sendCount, 0)
    }

    @MainActor private final class Model: ObservableObject {
        @Published var language: DevIslandLanguage
        @Published var size: IslandExpandedTextSize
        @Published var contextTitle = "Review the full migration plan and retain every draft · 检查完整迁移计划与所有已填写答案"
        let coordinator: CodexQuestionCoordinator
        var sendCount = 0
        init(coordinator: CodexQuestionCoordinator, language: DevIslandLanguage, size: IslandExpandedTextSize) {
            self.coordinator = coordinator; self.language = language; self.size = size
        }
        func send() {
            sendCount += 1
            Task { await coordinator.submit(groupID: "reading-group") }
        }
    }

    @MainActor private struct Fixture: View {
        @ObservedObject var model: Model
        var body: some View {
            LocalizedAppRoot(language: model.language) {
                NativeQuestionSurface(coordinator: model.coordinator, groupID: "reading-group",
                    contextTitle: model.contextTitle, isLive: true, isKeyboardPrimary: true, height: 300,
                    onSend: { model.send() }, onOpenCodex: {}, onBack: {})
                    .environment(\.islandExpandedTextSize, model.size)
                    .frame(width: 400, height: 300)
            }
        }
    }

    @MainActor private final class Transport {
        var snapshot: CodexQuestionSnapshot?
        var sendCount = 0
    }

    @MainActor private final class Host {
        let window: NSWindow
        let view: NSHostingView<Fixture>
        let model: Model
        let coordinator: CodexQuestionCoordinator
        let transport: Transport
        let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "reading-owner")
        let kind: CodexQuestionKind
        let questions: [CodexNativeQuestion]

        init(kind: CodexQuestionKind, count: Int = 2, language: DevIslandLanguage = .english,
             size: IslandExpandedTextSize = .standard) {
            _ = NSApplication.shared
            self.kind = kind
            let longPrompt = "Read the whole question · 阅读完整问题\n" + (1...28).map {
                "\($0). Review this requirement before answering. 请检查这一条完整要求。"
            }.joined(separator: "\n")
            questions = ["question-a", "question-b"].prefix(count).map {
                CodexNativeQuestion(id: $0, header: "Reading fixture", prompt: longPrompt, options: [
                    .init(id: "option-a", value: "exact-a", label: "First option 第一项"),
                    .init(id: "option-b", value: "exact-b", label: "Second option 第二项")
                ], allowsFreeText: true)
            }
            let transport = Transport()
            self.transport = transport
            let coordinator = CodexQuestionCoordinator(sender: { _ in
                transport.sendCount += 1
                return .accepted
            }, refresh: { _, _ in transport.snapshot })
            self.coordinator = coordinator
            model = Model(coordinator: coordinator, language: language, size: size)
            view = NSHostingView(rootView: Fixture(model: model))
            view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            coordinator.setCapabilities(blocking: true, asynchronous: true)
            apply(revision: 1)
            for (index, question) in questions.enumerated() {
                coordinator.selectOption(groupID: "reading-group", questionID: question.id, optionID: "option-a")
                coordinator.setText(groupID: "reading-group", questionID: question.id,
                                    text: index == 0 ? "First draft 第一题" : "Second draft 第二题")
            }
            window.contentView = view
            layout()
        }

        var entry: CodexQuestionEntry? { coordinator.entry(id: "reading-group") }
        func apply(revision: Int, group replacement: CodexNativeQuestionGroup? = nil) {
            let group = replacement ?? CodexNativeQuestionGroup(id: "reading-group", hostID: "local",
                conversationID: "reading-thread", turnID: "reading-turn", sourceItemID: "reading-item",
                kind: kind, questions: questions, requestID: kind == .blocking ? .integer(7) : nil)
            let next = CodexQuestionSnapshot(hostID: "local", conversationID: "reading-thread", revision: revision,
                binding: binding, groups: [group], currentTurnID: "reading-turn", currentTurnIsRunning: true)
            transport.snapshot = next
            coordinator.apply(snapshot: next)
        }
        func layout() {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.035))
            view.layoutSubtreeIfNeeded()
        }
        var views: [NSView] {
            func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
            return descendants(view)
        }
        func reader(file: StaticString = #filePath, line: UInt = #line) throws -> NSScrollView {
            let readers = views.compactMap { $0 as? NSScrollView }.filter { !($0.documentView is NativeQuestionNSTextView) }
            XCTAssertEqual(readers.count, 1, "Exclude the editor's internal scroll view", file: file, line: line)
            return try XCTUnwrap(readers.first, file: file, line: line)
        }
        func editor(file: StaticString = #filePath, line: UInt = #line) throws -> NativeQuestionNSTextView {
            try XCTUnwrap(views.compactMap { $0 as? NativeQuestionNSTextView }.first, file: file, line: line)
        }
        func bounds(_ scroll: NSScrollView) throws -> (top: CGFloat, bottom: CGFloat) {
            let document = try XCTUnwrap(scroll.documentView)
            return document.isFlipped
                ? (document.bounds.minY, document.bounds.maxY - scroll.contentView.bounds.height)
                : (document.bounds.maxY - scroll.contentView.bounds.height, document.bounds.minY)
        }
        func scroll(to fraction: CGFloat) throws {
            let scroll = try reader()
            let range = try bounds(scroll)
            let destination = range.top + (range.bottom - range.top) * fraction
            scroll.contentView.scroll(to: NSPoint(x: 0, y: destination))
            scroll.reflectScrolledClipView(scroll.contentView)
            layout()
            XCTAssertEqual(scroll.contentView.bounds.minY, destination, accuracy: 2,
                           "The precondition must move the actual reading viewport")
        }
        func distanceFromTop() throws -> CGFloat {
            let scroll = try reader()
            return abs(scroll.contentView.bounds.minY - (try bounds(scroll)).top)
        }
        func assertLongReader(file: StaticString = #filePath, line: UInt = #line) throws {
            let scroll = try reader(file: file, line: line)
            let document = try XCTUnwrap(scroll.documentView, file: file, line: line)
            XCTAssertGreaterThan(document.bounds.height, scroll.contentView.bounds.height * 2,
                                 "Both pages must exceed twice the viewport; natural clamping is not a reset", file: file, line: line)
        }
        func assertAtTop(file: StaticString = #filePath, line: UInt = #line) throws {
            XCTAssertEqual(try distanceFromTop(), 0, accuracy: 2,
                           "A newly shown question must begin at its prompt", file: file, line: line)
        }
        func assertEditor(_ original: NativeQuestionNSTextView, selection: NSRange, marked: Bool,
                          file: StaticString = #filePath, line: UInt = #line) throws {
            XCTAssertTrue(try editor(file: file, line: line) === original,
                          "Same-question updates must retain the NSTextView", file: file, line: line)
            XCTAssertTrue(window.firstResponder === original, file: file, line: line)
            XCTAssertEqual(original.selectedRange(), selection, file: file, line: line)
            XCTAssertEqual(original.hasMarkedText(), marked, file: file, line: line)
        }
        func close() { window.contentView = nil; window.close() }
    }
}
