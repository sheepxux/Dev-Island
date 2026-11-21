import Foundation
import XCTest
@testable import IslandCore

/// "Deny with a reason" sends the user's words to the Agent in the field each
/// vendor documents for a denial, and nowhere else.
final class AgentDenialReasonTests: XCTestCase {
    private func reason(_ text: String) throws -> AgentDenialReason {
        try XCTUnwrap(AgentDenialReason(text))
    }

    private func decision(in output: String) throws -> [String: Any] {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        let specific = try XCTUnwrap(root["hookSpecificOutput"] as? [String: Any])
        return specific
    }

    func testAReasonIsTheUsersTextWithOuterSpaceRemoved() throws {
        XCTAssertEqual(try reason("  Use the staging database instead.\n").text, "Use the staging database instead.")
        XCTAssertEqual(try reason("First line\r\n\tsecond line").text, "First line\n\tsecond line")
    }

    func testEmptyOversizedOrControlTextIsRefusedRatherThanCut() {
        XCTAssertNil(AgentDenialReason(""))
        XCTAssertNil(AgentDenialReason(" \n\t "))
        XCTAssertNil(AgentDenialReason(String(repeating: "a", count: AgentDenialReason.maximumCharacters + 1)))
        XCTAssertNotNil(AgentDenialReason(String(repeating: "a", count: AgentDenialReason.maximumCharacters)))
        // 500 characters of eleven-byte emoji fit the character limit but
        // not the byte budget.
        XCTAssertNil(AgentDenialReason(String(repeating: "👩‍💻", count: 500)))
        XCTAssertNil(AgentDenialReason("stop\u{0007}now"))
        XCTAssertNil(AgentDenialReason("stop\u{0000}now"))
    }

    func testEmojiSequencesAndScriptsWrittenWithFormatCharactersAreOrdinaryText() {
        for text in ["Not from here 🙅‍♂️", "👩‍💻 use the staging branch 🏳️‍🌈", "نمی‌خواهم",
                     "a path\u{200B}copied with a zero-width space", "soft\u{00AD}hyphen"] {
            XCTAssertEqual(AgentDenialReason(text)?.text, text, text)
        }
        XCTAssertEqual(AgentDenialReason("one\rtwo")?.text, "one\ntwo", "an old Mac line ending is a line break")
        XCTAssertNil(AgentDenialReason("bell\u{0007}"), "real control codes are still refused")
        XCTAssertNil(AgentDenialReason("escape\u{001B}[31m"))
    }

    func testAReasonNeedsSomethingTheUserCanSee() {
        for invisible in ["\u{200D}", "\u{200C}", "\u{FEFF}", "\u{2060}", "\u{00AD}", "\u{200E}", "\u{202E}",
                          " \u{200D} \u{200D}\n", "\u{FE0F}", "\u{E0041}\u{E0042}"] {
            XCTAssertNil(AgentDenialReason(invisible), "\(Array(invisible.unicodeScalars)) reads as nothing")
        }
        // Invisible tag characters can spell text of their own.
        XCTAssertNil(AgentDenialReason("use staging\u{E0072}\u{E006D}"))
        // In a flag they are part of what is seen.
        let england = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
        XCTAssertEqual(AgentDenialReason("not from \(england)")?.text, "not from \(england)")
    }

    func testClaudeCodeReadsTheReasonAsTheDenyMessage() throws {
        let sent = try reason(#"Don't touch "prod". Run it against staging\nfirst."#)
        let output = ClaudePermissionHook.response(forActionResponse: .permissionDeniedWithReason(sent))
        let body = try XCTUnwrap(try decision(in: output)["decision"] as? [String: Any])
        XCTAssertEqual(body["behavior"] as? String, "deny")
        XCTAssertEqual(body["message"] as? String, "Denied in Dev Island. The user said: \(sent.text)",
                       "the user's words arrive exactly, quotes and all")
        XCTAssertNil(body["updatedPermissions"])
        XCTAssertNil(body["interrupt"], "a reason lets Claude Code try another way rather than stopping it")
    }

    func testAPlainDenyKeepsItsFixedMessage() throws {
        let output = ClaudePermissionHook.response(forActionResponse: .permission(.deny))
        let body = try XCTUnwrap(try decision(in: output)["decision"] as? [String: Any])
        XCTAssertEqual(body["message"] as? String, "Denied in Dev Island.")
    }

    func testCodexAndQwenUseTheirDocumentedDenyMessage() throws {
        let sent = try reason("Use the existing script in scripts/ci.")
        for output in [
            CodexPermissionHook.response(forActionResponse: .permissionDeniedWithReason(sent)),
            QwenPermissionHook.response(forActionResponse: .permissionDeniedWithReason(sent)),
        ] {
            let body = try XCTUnwrap(try decision(in: output)["decision"] as? [String: Any])
            XCTAssertEqual(body["behavior"] as? String, "deny")
            XCTAssertEqual(body["message"] as? String, "Denied in Dev Island. The user said: \(sent.text)")
            XCTAssertEqual(Set(body.keys), ["behavior", "message"], "Codex fails closed on any other field")
        }
    }

    func testARejectedPlanTellsClaudeWhatToChange() throws {
        let review = try XCTUnwrap(AgentPlanReview(
            markdown: "# Plan\n\n1. Rewrite the parser",
            originalInputJSON: Data(##"{"plan":"# Plan\n\n1. Rewrite the parser"}"##.utf8)
        ))
        let sent = try reason("Keep the parser; add a test for the bug first.")
        let output = ClaudePlanReviewHook.response(for: .planRejectedWithReason(review, sent))
        let specific = try decision(in: output)
        XCTAssertEqual(specific["hookEventName"] as? String, "PreToolUse")
        XCTAssertEqual(specific["permissionDecision"] as? String, "deny")
        XCTAssertEqual(specific["permissionDecisionReason"] as? String,
                       "Plan rejected in Dev Island. The user said: \(sent.text)")
        XCTAssertNil(specific["updatedInput"], "a rejected plan never echoes its input")

        let plain = try decision(in: ClaudePlanReviewHook.response(for: .planReview(.deny, review)))
        XCTAssertEqual(plain["permissionDecisionReason"] as? String, "Plan rejected in Dev Island.")
    }

    func testClaudeCodeRoutesEachReasonToItsOwnHook() throws {
        let encode = try XCTUnwrap(LocalAgentDescriptor.claudeCode.encodeActionResponse)
        let sent = try reason("Not now.")
        XCTAssertTrue(encode(.permissionDeniedWithReason(sent)).contains(#""hookEventName":"PermissionRequest""#))
        let review = try XCTUnwrap(AgentPlanReview(markdown: "Plan", originalInputJSON: Data(#"{"plan":"Plan"}"#.utf8)))
        XCTAssertTrue(encode(.planRejectedWithReason(review, sent)).contains(#""hookEventName":"PreToolUse""#))
    }

    func testAReasonNeverReachesAQuestionHook() throws {
        let sent = try reason("Not now.")
        XCTAssertEqual(ClaudeQuestionHook.response(for: .permissionDeniedWithReason(sent)), "{}")
    }
}

/// The store sends a reason only with the request it was written for.
@MainActor
final class DenialReasonStoreTests: XCTestCase {
    private let session = "11111111-1111-4111-8111-111111111111"

    func testDenyingAPermissionWithAReasonResolvesWithIt() async throws {
        let store = TaskStore.mock(tasks: [])
        let request = AgentActionRequest(source: "claude-code", sessionId: session,
                                         kind: .permission, title: "Approve Bash", message: "Deploy")
        let pending = Task { await store.awaitActionResponse(for: request) }
        await waitUntilPending(store, request.id)

        let sent = try XCTUnwrap(AgentDenialReason("Deploy from CI, not from here."))
        XCTAssertTrue(store.respond(to: request.id, denyingWith: sent))
        let response = await pending.value
        XCTAssertEqual(response, .permissionDeniedWithReason(sent))
        XCTAssertFalse(store.respond(to: request.id, denyingWith: sent), "only once")
    }

    func testRejectingAPlanWithAReasonKeepsThePlan() async throws {
        let store = TaskStore.mock(tasks: [])
        let review = try XCTUnwrap(AgentPlanReview(markdown: "Plan", originalInputJSON: Data(#"{"plan":"Plan"}"#.utf8)))
        let request = AgentActionRequest(source: "claude-code", sessionId: session, kind: .planReview,
                                         title: "Review", message: "Ready", planReview: review)
        let pending = Task { await store.awaitActionResponse(for: request) }
        await waitUntilPending(store, request.id)

        let sent = try XCTUnwrap(AgentDenialReason("Split it into two PRs."))
        XCTAssertTrue(store.respond(to: request.id, denyingWith: sent))
        let response = await pending.value
        XCTAssertEqual(response, .planRejectedWithReason(review, sent))
    }

    func testARefusedCallStopsShowingAsTheCallInFlight() async throws {
        // The Agent sends no event for a call it was refused, so the store
        // drops it itself; an allowed call stays, because it now runs.
        for (name, decide) in [
            ("deny", { (store: TaskStore, id: UUID) in store.respond(to: id, decision: .deny) }),
            ("deny with a reason", { (store: TaskStore, id: UUID) in
                store.respond(to: id, denyingWith: AgentDenialReason("Not on main.")!) }),
            ("allow", { (store: TaskStore, id: UUID) in store.respond(to: id, decision: .allow) }),
        ] as [(String, (TaskStore, UUID) -> Bool)] {
            var task = AgentTask(id: session, source: "claude-code", title: "Project", status: .running,
                                 createdAt: Date(timeIntervalSinceNow: -60), updatedAt: Date(timeIntervalSinceNow: -1),
                                 taskURL: "")
            task.currentActivity = AgentToolActivity(tool: "Bash", subject: "rm -rf build", stage: .started)
            let store = TaskStore.mock(tasks: [task])
            let request = AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                                             title: "Approve Bash", message: "rm -rf build")
            let pending = Task { await store.awaitActionResponse(for: request) }
            await waitUntilPending(store, request.id)
            XCTAssertTrue(decide(store, request.id), name)
            _ = await pending.value
            let after = try XCTUnwrap(store.tasks.first { $0.id == session }, name)
            XCTAssertEqual(after.status, .running, name)
            if name == "allow" {
                XCTAssertEqual(after.currentActivity?.tool, "Bash", "allowed: the call runs now")
            } else {
                XCTAssertNil(after.currentActivity, "\(name): the refused call is not in flight")
            }
        }
    }

    func testOnlyARefusalTurnsTheCallDown() throws {
        let review = try XCTUnwrap(AgentPlanReview(markdown: "Plan", originalInputJSON: Data(#"{"plan":"Plan"}"#.utf8)))
        let reason = try XCTUnwrap(AgentDenialReason("No"))
        XCTAssertTrue(TaskStore.turnsDown(.permission(.deny)))
        XCTAssertTrue(TaskStore.turnsDown(.permissionDeniedWithReason(reason)))
        XCTAssertTrue(TaskStore.turnsDown(.planReview(.deny, review)))
        XCTAssertTrue(TaskStore.turnsDown(.planRejectedWithReason(review, reason)))
        XCTAssertFalse(TaskStore.turnsDown(.permission(.allow)))
        XCTAssertFalse(TaskStore.turnsDown(.planReview(.allow, review)))
        XCTAssertFalse(TaskStore.turnsDown(nil))
    }

    func testTheStoreNotesWhenTheFrontRequestLeavesOnItsOwn() async throws {
        let store = TaskStore.mock(tasks: [])
        func request(_ session: String) -> AgentActionRequest {
            AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                               title: "Approve Bash", message: "Run")
        }
        let front = request("11111111-1111-4111-8111-111111111111")
        let behind = request("22222222-2222-4222-8222-222222222222")
        let third = request("33333333-3333-4333-8333-333333333333")
        let waits = [front, behind, third].map { request in Task { await store.awaitActionResponse(for: request) } }
        for request in [front, behind, third] { await waitUntilPending(store, request.id) }
        XCTAssertNil(store.frontActionRequestLeftUnattendedAt)

        // A request behind the front leaving changes nothing at the front.
        waits[1].cancel()
        _ = await waits[1].value
        XCTAssertNil(store.frontActionRequestLeftUnattendedAt)

        // The user answering the front request is not it leaving on its own.
        XCTAssertTrue(store.respond(to: front.id, decision: .allow))
        _ = await waits[0].value
        XCTAssertNil(store.frontActionRequestLeftUnattendedAt)

        // The new front request is withdrawn by its Agent.
        let before = Date()
        waits[2].cancel()
        _ = await waits[2].value
        let left = try XCTUnwrap(store.frontActionRequestLeftUnattendedAt)
        XCTAssertGreaterThanOrEqual(left, before)
    }

    func testHandingARequestBackIsTheUsersDoing() async throws {
        let store = TaskStore.mock(tasks: [])
        let request = AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                                         title: "Approve Bash", message: "Run")
        let pending = Task { await store.awaitActionResponse(for: request) }
        await waitUntilPending(store, request.id)
        XCTAssertTrue(store.deferActionRequestToAgent(request.id))
        _ = await pending.value
        XCTAssertNil(store.frontActionRequestLeftUnattendedAt)
    }

    func testAQuestionCannotBeDeniedWithAReason() async throws {
        let store = TaskStore.mock(tasks: [])
        let request = AgentActionRequest(
            source: "claude-code", sessionId: session, kind: .question, title: "Q", message: "Q",
            questions: [AgentQuestion(question: "Which?", header: "Pick", options: [.init(label: "A"), .init(label: "B")])]
        )
        let pending = Task { await store.awaitActionResponse(for: request) }
        await waitUntilPending(store, request.id)

        XCTAssertFalse(store.respond(to: request.id, denyingWith: try XCTUnwrap(AgentDenialReason("No"))))
        XCTAssertTrue(store.respond(to: request.id, answers: [AgentQuestionAnswer(question: "Which?", selectedLabels: ["A"])]))
        _ = await pending.value
    }

    private func waitUntilPending(_ store: TaskStore, _ id: UUID) async {
        let deadline = Date().addingTimeInterval(5)
        while !store.pendingActionRequests.contains(where: { $0.id == id }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}
