import XCTest
@testable import IslandAppLib
import IslandCore

/// The words and draft rules around "deny with a reason".
final class DenialReasonPresentationTests: XCTestCase {
    private let session = "33333333-3333-4333-8333-333333333333"

    func testPermissionAndPlanAskForDifferentThings() {
        XCTAssertEqual(DenialReasonPresentation.entryTitle(for: .permission, agent: "Claude Code", language: .english),
                       "Deny and tell Claude Code why…")
        XCTAssertEqual(DenialReasonPresentation.fieldLabel(for: .permission, agent: "Codex", language: .english),
                       "Tell Codex what to do instead")
        XCTAssertEqual(DenialReasonPresentation.entryTitle(for: .planReview, agent: "Claude Code", language: .english),
                       "Reject and say what to change…")
        XCTAssertEqual(DenialReasonPresentation.fieldLabel(for: .planReview, agent: "Claude Code", language: .english),
                       "Tell Claude Code what to change")
        XCTAssertEqual(DenialReasonPresentation.sendTitle(for: .permission, language: .english), "Deny and send")
        XCTAssertEqual(DenialReasonPresentation.sendTitle(for: .planReview, language: .english), "Reject and send")
    }

    func testSimplifiedChineseCopy() {
        XCTAssertEqual(DenialReasonPresentation.entryTitle(for: .permission, agent: "Claude Code", language: .simplifiedChinese),
                       "拒绝并告诉 Claude Code 原因…")
        XCTAssertEqual(DenialReasonPresentation.fieldLabel(for: .planReview, agent: "Claude Code", language: .simplifiedChinese),
                       "告诉 Claude Code 要改什么")
        XCTAssertEqual(DenialReasonPresentation.sendTitle(for: .permission, language: .simplifiedChinese), "拒绝并发送")
        for key in [DenialReasonPresentation.entryHelpKey(for: .permission), DenialReasonPresentation.entryHelpKey(for: .planReview),
                    DenialReasonPresentation.sendHelpKey(for: .permission), DenialReasonPresentation.sendHelpKey(for: .planReview)] {
            XCTAssertNotEqual(L10n.string(key, language: .simplifiedChinese), key, "\(key) is translated")
        }
    }

    func testOnlyASendableReasonEnablesSending() {
        XCTAssertNil(DenialReasonPresentation.reason(from: "   "))
        XCTAssertEqual(DenialReasonPresentation.reason(from: " Use staging. ")?.text, "Use staging.")
        let tooLong = String(repeating: "x", count: AgentDenialReason.maximumCharacters + 1)
        XCTAssertTrue(DenialReasonPresentation.isTooLong(tooLong))
        XCTAssertNil(DenialReasonPresentation.reason(from: tooLong), "a long reason is refused, never cut short")
        XCTAssertFalse(DenialReasonPresentation.isTooLong("Use staging."))
    }

    func testDraftsLastOnlyAsLongAsTheirRequest() {
        let permission = AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                                            title: "Approve Bash", message: "Deploy")
        let other = AgentActionRequest(source: "codex", sessionId: session, kind: .permission,
                                       title: "Approve Bash", message: "Lint")
        var cache = DenialReasonDraftCache()
        cache.save("Deploy from CI.", for: permission.id)
        cache.save("Not now.", for: other.id)
        cache.reconcile([permission, other])
        XCTAssertEqual(cache[permission.id], "Deploy from CI.")

        cache.reconcile([other])
        XCTAssertNil(cache[permission.id], "a resolved request takes its draft with it")
        XCTAssertEqual(cache[other.id], "Not now.")

        cache.save(nil, for: other.id)
        XCTAssertNil(cache[other.id])
    }

    func testTheReceiptSaysTheReasonWent() {
        let permission = AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                                            title: "Approve Bash", message: "Deploy")
        let receipt = ActionResponseReceiptPresentation.denialWithReason(for: permission, language: .english)
        XCTAssertEqual(receipt.title, "Request denied")
        XCTAssertEqual(receipt.detail, "Your reason was sent to Claude Code")
    }
}

/// Rows name a live session by its own name or first prompt, and keep the
/// project beside it wherever no heading already shows it.
final class TaskSessionTitlePresentationTests: XCTestCase {
    private func task(sessionTitle: AgentSessionTitle?) -> AgentTask {
        AgentTask(id: "44444444-4444-4444-8444-444444444444", source: "claude-code", title: "app",
                  status: .running, createdAt: Date(timeIntervalSince1970: 0),
                  updatedAt: Date(timeIntervalSince1970: 0), taskURL: "file:///Users/dev/app/",
                  sessionTitle: sessionTitle)
    }

    func testTheSessionsOwnTitleLeadsTheRow() {
        let titled = task(sessionTitle: AgentSessionTitle(prompt: "Fix the login bug"))
        XCTAssertEqual(TaskCardPresentation.title(for: titled, projectContextTitle: "app", language: .english),
                       "Fix the login bug")
        XCTAssertEqual(TaskCardPresentation.title(for: titled, projectContextTitle: nil, language: .english),
                       "Fix the login bug")
        XCTAssertEqual(TaskCardPresentation.liveTitle(for: titled), "Fix the login bug")
    }

    func testWithoutOneTheRowKeepsItsEarlierTitle() {
        let untitled = task(sessionTitle: nil)
        XCTAssertEqual(TaskCardPresentation.liveTitle(for: untitled), "app")
        XCTAssertEqual(TaskCardPresentation.title(for: untitled, projectContextTitle: nil, language: .english), "app")
        XCTAssertEqual(TaskCardPresentation.title(for: untitled, projectContextTitle: "app", language: .english),
                       "Session · #44444444")
    }

    func testARequestCardNamesProjectAndSessionTogether() {
        XCTAssertEqual(
            TaskCardPresentation.sessionContext(for: task(sessionTitle: AgentSessionTitle(named: "auth-refactor")),
                                                language: .english),
            "app · auth-refactor"
        )
        XCTAssertEqual(TaskCardPresentation.sessionContext(for: task(sessionTitle: nil), language: .english), "app")
    }
}
