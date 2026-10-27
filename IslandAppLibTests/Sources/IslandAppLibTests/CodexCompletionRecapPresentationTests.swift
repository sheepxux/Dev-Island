import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

final class CodexCompletionRecapPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)

    func testOnlyTheMatchingCompletedRootCanShowAnUnexpiredReply() throws {
        let task = task()
        let recap = try recap()
        XCTAssertNotNil(CodexCompletionRecapPresentation.identity(task: task, recap: recap, now: now))
        XCTAssertNil(CodexCompletionRecapPresentation.identity(task: task, recap: nil, now: now))
        for changed in [self.task(status: .running), self.task(status: .waiting), self.task(status: .failed),
                        self.task(source: "claude-code"), self.task(id: "other"), self.task(parent: "root"),
                        self.task(updatedAt: now.addingTimeInterval(1))] {
            XCTAssertNil(CodexCompletionRecapPresentation.identity(task: changed, recap: recap, now: now))
        }
        XCTAssertNil(CodexCompletionRecapPresentation.identity(task: task, recap: recap,
            now: now.addingTimeInterval(-1)))
        XCTAssertNil(CodexCompletionRecapPresentation.identity(task: task, recap: recap, now: recap.expiresAt))
    }

    func testEveryTextBlockLosesEveryLinkSchemeButKeepsReadableFormattingAndCode() async {
        let markdown = """
        # [Heading](https://example.invalid/heading)

        **Bold** and [local file](file:///private/example) and [mail](mailto:fixture@example.invalid).

        - [Custom](hermes://open/fixture)
        1. [Web](https://example.invalid) ![image alt](https://example.invalid/pixel.png)

        ```swift
        print("https://example.invalid/code")
        ```
        """
        let original = PlanMarkdownDocument.render(markdown)
        XCTAssertTrue(texts(original).contains { $0.runs.contains { $0.link != nil } },
                      "The fixture must actually exercise link attributes")
        let document = await CodexCompletionRecapPresentation.render(markdown)
        XCTAssertTrue(document.isComplete)
        for text in texts(document) {
            XCTAssertTrue(text.runs.allSatisfy { $0.link == nil })
        }
        XCTAssertTrue(texts(document).map { String($0.characters) }.joined().contains("local file"))
        XCTAssertTrue(texts(document).contains { $0.runs.contains {
            $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        } })
        XCTAssertEqual(document.blocks.last, .code("print(\"https://example.invalid/code\")"))
    }

    func testNewTurnAndSameTurnNewCompletionRejectOldAsyncDeliveryAndCollapseExpansion() throws {
        let first = CodexCompletionRecapIdentity(try recap(turn: "first"))
        let second = CodexCompletionRecapIdentity(try recap(turn: "second"))
        var state = CodexCompletionRecapRenderingState()
        state.reconcile(first)
        XCTAssertFalse(state.isExpanded, "Mounting a reply does not open it")
        state.toggle(first)
        let operation = try XCTUnwrap(state.begin(first))
        state.reconcile(second)
        XCTAssertFalse(state.isExpanded)
        XCTAssertFalse(state.accept(.render("Old private reply"), identity: first, operationID: operation))
        XCTAssertNil(state.document)

        state.toggle(second)
        let current = try XCTUnwrap(state.begin(second))
        XCTAssertTrue(state.accept(.render("Current"), identity: second, operationID: current))
        let revised = CodexCompletionRecapIdentity(try recap(turn: "second", date: now.addingTimeInterval(1)))
        state.reconcile(revised)
        XCTAssertFalse(state.isExpanded)
        XCTAssertNil(state.document)
    }

    func testHideExpiryAndCollapseReleaseTextAndDoNotLetOldWorkReviveIt() throws {
        let identity = CodexCompletionRecapIdentity(try recap())
        var state = CodexCompletionRecapRenderingState()
        state.toggle(identity)
        let old = try XCTUnwrap(state.begin(identity))
        state.invalidate()
        XCTAssertFalse(state.accept(.render("Late"), identity: identity, operationID: old))
        state.reconcile(identity)
        XCTAssertFalse(state.isExpanded, "Reopening starts collapsed")
        state.toggle(identity)
        let current = try XCTUnwrap(state.begin(identity))
        XCTAssertTrue(state.accept(.render("Visible"), identity: identity, operationID: current))
        state.toggle(identity)
        XCTAssertNil(state.document)
        XCTAssertNil(state.operationID)
        state.reconcile(nil)
        XCTAssertNil(state.identity)
    }

    func testOnlyAnExpandedRecapIntersectingTheSessionViewportCanHoldTheIslandOpen() {
        let viewport = CGSize(width: 400, height: 280)
        XCTAssertTrue(CodexCompletionRecapPresentation.isVisible(CGRect(x: 0, y: 200, width: 400, height: 309), in: viewport))
        XCTAssertFalse(CodexCompletionRecapPresentation.isVisible(CGRect(x: 0, y: 281, width: 400, height: 309), in: viewport))
        XCTAssertFalse(CodexCompletionRecapPresentation.isVisible(CGRect(x: 0, y: -309, width: 400, height: 309), in: viewport))
        XCTAssertFalse(CodexCompletionRecapPresentation.isVisible(.zero, in: viewport))
        var policy = IslandReceiptCompletionPolicy(pendingAttentionCount: 0, hasHookReceipt: false,
            hasCodexReceipt: false, hasHermesReceipt: false, hasOpenClawReceipt: false)
        XCTAssertTrue(policy.canCollapse)
        policy.hasVisibleExpandedRecap = true
        XCTAssertFalse(policy.canCollapse, "An unrelated receipt must not close a reply the user is reading")
    }

    func testExcessiveMarkdownBlocksFallBackWithoutBuildingAnUnboundedViewTree() async {
        let document = await CodexCompletionRecapPresentation.render(
            String(repeating: "- item\n", count: PlanMarkdownDocument.maximumRenderedBlocks + 1))
        XCTAssertFalse(document.isComplete)
        XCTAssertTrue(document.blocks.isEmpty)
    }

    func testCompactPreviewIsBoundedLiteralTextWithCodeFencesRemoved() throws {
        let recap = try XCTUnwrap(CodexCompletionRecap(taskIdentity: task().identity, turnID: "fixture",
            markdown: "```text\n完整回复 https://example.invalid\n```\n" + String(repeating: "说明", count: 400),
            completedAt: now))
        let preview = CodexCompletionRecapPresentation.preview(recap)
        XCTAssertTrue(preview.hasPrefix("完整回复 https://example.invalid"))
        XCTAssertFalse(preview.contains("```"))
        XCTAssertLessThanOrEqual(preview.count, 320)
    }

    private func texts(_ document: PlanMarkdownDocument) -> [AttributedString] {
        document.blocks.compactMap {
            switch $0 {
            case .heading(_, let text), .paragraph(let text), .unorderedListItem(let text),
                 .orderedListItem(_, let text): return text
            case .code: return nil
            }
        }
    }

    private func task(id: String = "fixture", source: String = "codex", status: TaskStatus = .completed,
                      parent: String? = nil, updatedAt: Date? = nil) -> AgentTask {
        AgentTask(id: id, source: source, title: "Synthetic task", status: status,
            createdAt: now.addingTimeInterval(-60), updatedAt: updatedAt ?? now, taskURL: "",
            parentIdentity: parent.map { TaskIdentity(source: source, id: $0) })
    }

    private func recap(turn: String = "fixture-turn", date: Date? = nil) throws -> CodexCompletionRecap {
        try XCTUnwrap(CodexCompletionRecap(taskIdentity: task().identity, turnID: turn,
            markdown: "Synthetic final reply", completedAt: date ?? now))
    }
}
