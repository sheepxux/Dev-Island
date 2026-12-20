import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Render-only fixtures: no task store, live Hook or decision is involved.
@MainActor
final class ActionRequestReadingLayoutTests: XCTestCase {
    func testFullPermissionCommandScrollsAndButtonsKeepTheirSizeInBothReadingModes() throws {
        let command = (1...32).map { "verify --argument-\($0) '完整参数 with spaces'" }.joined(separator: "\n")
            + "\nFULL_COMMAND_END"
        let request = AgentActionRequest(source: "claude-code", sessionId: "reading-fixture", kind: .permission,
            title: "Review this complete command", message: "检查命令后再决定。Review every argument.", detail: command)
        var buttonSizes: [[CGSize]] = []
        for size in IslandExpandedTextSize.allCases {
            let host = Host(request: request, size: size)
            defer { host.close() }
            let text = try XCTUnwrap(host.views.first { view in
                let value = view.accessibilityValue()
                return (value as? String ?? (value as? NSAttributedString)?.string) == command
            }, "The complete command, including the last argument, must remain available for selection")
            XCTAssertTrue(text.acceptsFirstResponder)
            let frames = try checkReaderAndFooter(host)
            buttonSizes.append(frames.map(\.size))
            XCTAssertLessThanOrEqual(host.frame(text).maxY, try host.readerFrame().maxY + 1,
                                    "The last command line must be reachable after scrolling")
        }
        XCTAssertEqual(buttonSizes.first, buttonSizes.last, "Reading size does not enlarge action controls")
    }

    func testLongQuestionAndDescriptionsScrollWithoutMovingSubmitButtons() throws {
        let detail = String(repeating: "完整说明保留可读。Long option detail remains readable. ", count: 8)
        let question = AgentQuestion(question: "选择你要执行的下一步。Choose the next step after reviewing the options.",
            header: "Next step", options: (1...6).map { .init(label: "选项 \($0) · Option \($0)", description: detail) })
        let request = AgentActionRequest(source: "claude-code", sessionId: "reading-fixture", kind: .question,
            title: "Question", message: "", questions: [question])
        for size in IslandExpandedTextSize.allCases {
            let host = Host(request: request, size: size)
            defer { host.close() }
            _ = try checkReaderAndFooter(host)
        }
    }

    func testQuestionPagingStartsAtTopAndReturningRetainsAnswer() throws {
        let detail = String(repeating: "Long option detail. 完整选项说明。", count: 30)
        let questions = ["First question", "Second question"].map {
            AgentQuestion(question: $0, header: "Choose", options: (1...4).map {
                .init(label: "Answer \($0)", description: detail)
            })
        }
        let model = PageModel(questions)
        let view = NSHostingView(rootView: PageFixture(model: model))
        view.frame = NSRect(x: 0, y: 0, width: 396, height: 210)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 396, height: 210),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }

        func reader() throws -> NSScrollView {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            view.layoutSubtreeIfNeeded()
            func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
            return try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }.first)
        }
        func scrollToBottom(_ scroll: NSScrollView) throws {
            let document = try XCTUnwrap(scroll.documentView)
            let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - scroll.contentView.bounds.height
            let bottom = document.isFlipped ? document.bounds.maxY - scroll.contentView.bounds.height : document.bounds.minY
            XCTAssertGreaterThan(abs(bottom - top), 200)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
            XCTAssertEqual(scroll.contentView.bounds.minY, bottom, accuracy: 1)
        }
        func assertAtTop(_ scroll: NSScrollView, file: StaticString = #filePath, line: UInt = #line) throws {
            let document = try XCTUnwrap(scroll.documentView, file: file, line: line)
            let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - scroll.contentView.bounds.height
            XCTAssertEqual(scroll.contentView.bounds.minY, top, accuracy: 1,
                           "A newly shown question must expose its prompt and first option", file: file, line: line)
        }

        let firstReader = try reader()
        try assertAtTop(firstReader)
        try scrollToBottom(firstReader)
        model.draft.toggle(questions[0].options[0], in: questions[0])
        XCTAssertEqual(model.draft.advanceOrSubmit(), .advanced)
        let secondReader = try reader()
        try assertAtTop(secondReader)
        try scrollToBottom(secondReader)
        XCTAssertTrue(model.draft.goBack())
        try assertAtTop(reader())
        XCTAssertTrue(model.draft.isSelected(questions[0].options[0], in: questions[0]),
                      "Resetting only the reading area must preserve the user's answer")
    }

    func testFreeTextEditorStaysBoundedAndFooterRemainsVisibleWithLongOptions() throws {
        let question = AgentQuestion(question: "你希望采用哪种方案？", header: "方案",
            options: (1...4).map { .init(label: "方案 \($0)", description: String(repeating: "详细说明。", count: 40)) })
        let request = AgentActionRequest(source: "claude-code", sessionId: "free-text-layout", kind: .question,
            title: "Question", message: "", questions: [question])
        let text = (1...12).map { "自定义回答，第 \($0) 行。" }.joined(separator: "\n")
        var draft = QuestionAnswerDraft(questions: [question])
        draft.useFreeText(in: question)
        draft.setText(text, in: question)
        for size in IslandExpandedTextSize.allCases {
            let host = Host(request: request, size: size, draft: draft)
            defer { host.close() }
            let editor = try XCTUnwrap(host.views.compactMap { $0 as? NativeQuestionNSTextView }.first)
            XCTAssertEqual(editor.string, text)
            let scroll = try XCTUnwrap(editor.enclosingScrollView)
            XCTAssertLessThanOrEqual(scroll.frame.height, NativeQuestionNSTextView.maximumEditorHeight)
            _ = try checkReaderAndFooter(host)
        }
    }

    /// A request whose command fills the reading area and that carries a
    /// suggested rule: the card with the most below its reader.
    private func longCommandRequest(rules: Int) throws -> AgentActionRequest {
        let command = (1...40).map { "git commit --argument-\($0) 'a long commit message'" }.joined(separator: " \\\n")
        let payload: [String: Any] = [
            "hook_event_name": "PermissionRequest",
            "session_id": "11111111-1111-4111-8111-111111111111",
            "cwd": "/Users/dev/Code/app",
            "tool_name": "Bash",
            "tool_input": ["command": command, "description": "Commit the staged changes"],
            "permission_suggestions": [[
                "type": "addRules", "behavior": "allow", "destination": "localSettings",
                "rules": (1...rules).map { ["toolName": "Bash", "ruleContent": "git commit --with-a-long-rule-number-\($0):*"] },
            ]],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try XCTUnwrap(LocalAgentDescriptor.claudeCode.decodeActionRequest?(data))
    }

    func testALongCommandWithASuggestedRuleKeepsEveryDecisionInsideTheList() throws {
        for rules in [1, 8] {
            let request = try longCommandRequest(rules: rules)
            XCTAssertNotNil(request.suggestedAllowRule)
            let host = Host(request: request, size: .standard)
            defer { host.close() }
            host.layout()
            let body = try host.readerFrame()
            let footer = host.footerFrames(below: body)
            XCTAssertGreaterThanOrEqual(footer.count, 3, "Always allow, Deny and Allow once")
            for frame in footer {
                XCTAssertLessThanOrEqual(frame.maxY, Host.cardTop + NotchMetrics.panelTaskListMaxHeight,
                                         "with \(rules) rule(s) a decision sits below the visible list")
            }
            XCTAssertGreaterThanOrEqual(body.height, ActionRequestReadingMetrics.minimumHeight - 1,
                                        "the command stays readable")
            // In the taller list (488 pt since the panel took Vibe Island's
            // size) this card fits with its reading area whole; the cap
            // itself is held by `testTheReadingCapLeavesRoomForTheRestOfTheCard`.
            XCTAssertLessThanOrEqual(body.height, ActionRequestReadingMetrics.maximumHeight,
                                     "the reading area never grows past its cap")
        }
    }

    func testWritingAReasonKeepsItsButtonsInsideTheList() throws {
        let request = try longCommandRequest(rules: 1)
        let reason = (1...8).map { "第 \($0) 行理由。" }.joined(separator: "\n")
        let host = Host(request: request, size: .standard, denialDraft: reason)
        defer { host.close() }
        host.layout()
        let body = try host.readerFrame()
        let footer = host.footerFrames(below: body).filter { $0.height == IslandPillMetrics.height }
        XCTAssertEqual(footer.count, 2, "Cancel and Deny and send; the decision row is replaced")
        for frame in footer {
            XCTAssertLessThanOrEqual(frame.maxY, Host.cardTop + NotchMetrics.panelTaskListMaxHeight)
        }
    }

    func testTheReadingCapLeavesRoomForTheRestOfTheCard() {
        let full = ActionRequestReadingMetrics.maximumHeight
        XCTAssertEqual(ActionRequestReadingMetrics.cap(for: .init(card: 0, reader: 0)), full, "nothing measured yet")
        XCTAssertEqual(ActionRequestReadingMetrics.cap(for: .init(card: 313, reader: 210), listHeight: 320), full)
        XCTAssertEqual(ActionRequestReadingMetrics.cap(for: .init(card: 404, reader: 210), listHeight: 320), 122)
        XCTAssertEqual(ActionRequestReadingMetrics.cap(for: .init(card: 700, reader: 210), listHeight: 320),
                       ActionRequestReadingMetrics.minimumHeight, "never below what can be read")
        // The cap depends only on what is outside the reader, so it settles.
        XCTAssertEqual(ActionRequestReadingMetrics.cap(for: .init(card: 316, reader: 122), listHeight: 320), 122)
    }

    private final class PageModel: ObservableObject {
        @Published var draft: QuestionAnswerDraft
        init(_ questions: [AgentQuestion]) { draft = .init(questions: questions) }
    }

    private struct PageFixture: View {
        @ObservedObject var model: PageModel
        var body: some View {
            if let question = model.draft.currentQuestion {
                ActionRequestReadingArea(identity: question.id) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(question.question).font(Typo.islandHeadline(.larger))
                        ForEach(question.options) { option in
                            Text(option.label).font(Typo.islandBody(.larger))
                            Text(option.description ?? "").font(Typo.islandMeta(.larger))
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    private func checkReaderAndFooter(_ host: Host) throws -> [CGRect] {
        let scroll = try XCTUnwrap(host.views.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        let body = host.frame(scroll)
        XCTAssertLessThanOrEqual(body.height, 211)
        XCTAssertGreaterThan(document.frame.height, body.height * 2)
        let before = host.footerFrames(below: body)
        XCTAssertEqual(before.count, 2, "Only the two action controls should live below the reader")
        for frame in before {
            XCTAssertTrue(host.view.bounds.contains(frame), "The action footer must fit inside the island host")
            XCTAssertFalse(frame.intersects(body))
        }
        let bottom = document.isFlipped ? max(0, document.bounds.maxY - scroll.contentView.bounds.height) : document.bounds.minY
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.layout()
        XCTAssertEqual(host.footerFrames(below: body), before)
        XCTAssertEqual(host.decisions, 0)
        return before
    }

    @MainActor
    private final class Host {
        let window: NSWindow
        let view: NSHostingView<AnyView>
        var decisions = 0

        /// The padding above the card inside this host.
        static let cardTop: CGFloat = 12

        init(request: AgentActionRequest, size: IslandExpandedTextSize, draft: QuestionAnswerDraft? = nil,
             denialDraft: String? = nil) {
            _ = NSApplication.shared
            view = NSHostingView(rootView: AnyView(EmptyView()))
            view.frame = NSRect(x: 0, y: 0, width: 420, height: 380)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: 380),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view.rootView = AnyView(LocalizedAppRoot(language: .simplifiedChinese) {
                ActionRequestSurface(request: request, now: request.createdAt, isLive: false,
                    initialQuestionDraft: draft,
                    initialDenialDraft: denialDraft,
                    onDecision: { [weak self] _ in self?.decisions += 1 },
                    onAnswer: { [weak self] _ in self?.decisions += 1 })
                    .environment(\.islandExpandedTextSize, size)
                    .frame(width: 396)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(width: 420, height: 380, alignment: .top)
            })
            window.contentView = view
            layout()
        }

        func layout() {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            view.layoutSubtreeIfNeeded()
        }
        var views: [NSView] {
            func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
            return descendants(view)
        }
        func frame(_ child: NSView) -> CGRect { view.convert(child.bounds, from: child) }
        func readerFrame() throws -> CGRect { frame(try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)) }
        func footerFrames(below body: CGRect) -> [CGRect] {
            var frames: [CGRect] = []
            for child in views {
                // Offscreen option rows remain laid out below the clipped
                // reader, but are not part of the fixed action footer.
                guard child.enclosingScrollView == nil else { continue }
                let rect = frame(child)
                guard rect.minY > body.maxY, rect.height >= 24, rect.height <= 40, rect.width > 20,
                      !frames.contains(rect) else { continue }
                frames.append(rect)
            }
            return frames.sorted { $0.minX < $1.minX }
        }
        func close() { window.contentView = nil; window.close() }
    }
}
