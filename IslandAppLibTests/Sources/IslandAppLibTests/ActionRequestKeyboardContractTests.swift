import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
@testable import IslandCore

/// Window-level keyboard contracts for the borderless island surface.
///
/// These tests do not stop at checking presentation policy. They host the
/// real SwiftUI decision surface in an AppKit window, inject key-equivalent
/// events, and verify which callback actually fires. That catches duplicate,
/// disabled, or accidentally destructive shortcuts before a release.
@MainActor
final class ActionRequestKeyboardContractTests: XCTestCase {
    func testPrimaryPermissionControlYAllowsOnce() {
        var decisions: [AgentActionDecision] = []
        let request = permissionRequest(session: "primary-allow")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) }
            )
        )

        XCTAssertTrue(host.perform(controlY(in: host.window)))
        XCTAssertEqual(decisions, [.allow])
    }

    func testPrimaryPermissionControlNDeniesButEscapeNeverDecides() {
        var decisions: [AgentActionDecision] = []
        let request = permissionRequest(session: "primary-deny")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) }
            )
        )

        XCTAssertTrue(host.perform(controlN(in: host.window)))
        XCTAssertEqual(decisions, [.deny])

        decisions.removeAll()
        XCTAssertFalse(host.perform(escape(in: host.window)))
        XCTAssertTrue(decisions.isEmpty)
    }

    /// Contract v7.2.88: the way to the session has no key of its own, so
    /// a card that offers it decides exactly as before.
    func testTheWayToTheSessionTakesNoKeyFromTheDecisions() {
        var decisions: [AgentActionDecision] = []
        var opened = 0
        let request = permissionRequest(session: "primary-with-jump")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) },
                onOpenSession: { opened += 1 }
            )
        )

        XCTAssertTrue(host.perform(controlY(in: host.window)))
        XCTAssertTrue(host.perform(controlN(in: host.window)))
        XCTAssertFalse(host.perform(escape(in: host.window)))
        XCTAssertEqual(decisions, [.allow, .deny])
        XCTAssertEqual(opened, 0)
    }

    func testSecondaryPermissionDoesNotOwnPanelShortcuts() {
        var decisions: [AgentActionDecision] = []
        let request = permissionRequest(session: "secondary")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: false,
                onDecision: { decisions.append($0) }
            )
        )

        XCTAssertFalse(host.perform(controlY(in: host.window)))
        XCTAssertFalse(host.perform(controlN(in: host.window)))
        XCTAssertFalse(host.perform(controlA(in: host.window)))
        XCTAssertTrue(decisions.isEmpty)
    }

    func testPlanReviewRoutesApproveRejectAndContinueToDistinctCallbacks() throws {
        var decisions: [AgentActionDecision] = []
        var deferredCount = 0
        let request = try planReviewRequest()
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                initialPlanDocument: .render(
                    try XCTUnwrap(request.planReview).markdown
                ),
                onDecision: { decisions.append($0) },
                onDeferToAgent: { deferredCount += 1 }
            )
        )

        XCTAssertTrue(host.perform(controlT(in: host.window)))
        XCTAssertEqual(deferredCount, 1)
        XCTAssertTrue(decisions.isEmpty)

        XCTAssertTrue(host.perform(controlN(in: host.window)))
        XCTAssertEqual(decisions, [.deny])
        XCTAssertEqual(deferredCount, 1)

        XCTAssertTrue(host.perform(controlY(in: host.window)))
        XCTAssertEqual(decisions, [.deny, .allow])
        XCTAssertEqual(deferredCount, 1)
    }

    func testPlanReviewCannotDecideBeforeRenderingFinishes() throws {
        var decisions: [AgentActionDecision] = []
        var deferredCount = 0
        let request = try planReviewRequest()
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) },
                onDeferToAgent: { deferredCount += 1 }
            )
        )

        XCTAssertFalse(host.perform(controlN(in: host.window)))
        XCTAssertFalse(host.perform(controlY(in: host.window)))
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertTrue(host.perform(controlT(in: host.window)))
        XCTAssertEqual(deferredCount, 1)
    }

    func testQuestionCannotControlReturnWithoutSelectionAndCanContinueInClaude() {
        var answers: [[AgentQuestionAnswer]] = []
        var deferredCount = 0
        let request = questionRequest()
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { _ in XCTFail("Question must not emit a permission decision") },
                onAnswer: { answers.append($0) },
                onDeferToAgent: { deferredCount += 1 }
            )
        )

        // The primary button is disabled until the visible question has a
        // selection. The key equivalent must remain unhandled and cannot
        // submit an empty answer object.
        XCTAssertFalse(host.perform(controlReturn(in: host.window)))
        XCTAssertTrue(answers.isEmpty)

        XCTAssertTrue(host.perform(controlT(in: host.window)))
        XCTAssertEqual(deferredCount, 1)
        XCTAssertTrue(answers.isEmpty)
    }

    func testControlReturnSubmitsAChosenAnswer() throws {
        var answers: [[AgentQuestionAnswer]] = []
        let request = questionRequest()
        let question = try XCTUnwrap(request.questions.first)
        var draft = QuestionAnswerDraft(questions: request.questions)
        draft.toggle(try XCTUnwrap(question.options.first), in: question)
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                initialQuestionDraft: draft,
                onDecision: { _ in XCTFail("Question must not emit a permission decision") },
                onAnswer: { answers.append($0) }
            )
        )
        host.settle()

        XCTAssertTrue(host.perform(controlReturn(in: host.window)))
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(answers.first?.first?.selectedLabels, ["Unit tests"])
    }

    func testWhileAnAnswerIsTypedControlTStaysWithTheEditor() throws {
        // In a text editor Control-T swaps two characters. Handing the
        // question back to the Agent there would drop what was typed.
        var deferredCount = 0
        let request = questionRequest()
        let question = try XCTUnwrap(request.questions.first)
        var draft = QuestionAnswerDraft(questions: request.questions)
        draft.useFreeText(in: question)
        draft.setText("Run both.", in: question)
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                initialQuestionDraft: draft,
                onDecision: { _ in XCTFail("Question must not emit a permission decision") },
                onDeferToAgent: { deferredCount += 1 }
            )
        )
        host.settle()

        XCTAssertFalse(host.perform(controlT(in: host.window)))
        XCTAssertFalse(host.perform(controlReturn(in: host.window)), "the editor's own key is Command-Return")
        XCTAssertEqual(deferredCount, 0)
    }

    func testControlAAcceptsTheSuggestedRuleAndOnlyThat() {
        var decisions: [AgentActionDecision] = []
        var accepted: [AgentPermissionRule] = []
        let request = permissionRequest(session: "always", suggestedRule: true)
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) },
                onAcceptSuggestedRule: { accepted.append($0) }
            )
        )

        XCTAssertTrue(host.perform(controlA(in: host.window)))
        XCTAssertEqual(accepted.count, 1)
        XCTAssertTrue(decisions.isEmpty)
    }

    func testARequestWithoutASuggestedRuleLeavesControlAAlone() {
        var decisions: [AgentActionDecision] = []
        let request = permissionRequest(session: "no-rule")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) }
            )
        )
        XCTAssertFalse(host.perform(controlA(in: host.window)))
        XCTAssertTrue(decisions.isEmpty)
    }

    func testControlROpensTheReasonEditorAndNothingDecidesWhileWriting() {
        var decisions: [AgentActionDecision] = []
        var reasons: [AgentDenialReason] = []
        var drafts: [String?] = []
        let request = permissionRequest(session: "deny-reason")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) },
                onDenyWithReason: { reasons.append($0) },
                onDenialDraftChange: { drafts.append($0) }
            )
        )

        XCTAssertTrue(host.perform(controlR(in: host.window)))
        host.settle()
        XCTAssertEqual(drafts.last, .some(""), "the editor opened")
        XCTAssertTrue(decisions.isEmpty)

        // The decision row is gone while a reason is written: neither Deny
        // nor Allow once can fire, and an empty reason cannot be sent. In
        // the editor Control-N and Control-Y are editing keys again.
        XCTAssertFalse(host.perform(controlN(in: host.window)))
        XCTAssertFalse(host.perform(controlY(in: host.window)))
        _ = host.perform(commandReturn(in: host.window))
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertTrue(reasons.isEmpty)

        // In the island Escape always and only collapses the panel (the app
        // takes it before any view does), so the editor must not bind it.
        XCTAssertFalse(host.perform(escape(in: host.window)))
        host.settle()
        XCTAssertEqual(drafts.last, .some(""), "the draft is kept for when the panel reopens")
        XCTAssertTrue(decisions.isEmpty)
    }

    func testTheFormerCommandKeysNoLongerDecide() {
        // Until contract v7.2.51 these were Command-Return, Command-D,
        // Command-R and Shift-Command-Return. A hand that still knows them
        // must not allow or deny anything.
        var decisions: [AgentActionDecision] = []
        var accepted: [AgentPermissionRule] = []
        var drafts: [String?] = []
        let request = permissionRequest(session: "former-keys", suggestedRule: true)
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { decisions.append($0) },
                onAcceptSuggestedRule: { accepted.append($0) },
                onDenialDraftChange: { drafts.append($0) }
            )
        )
        XCTAssertFalse(host.perform(commandReturn(in: host.window)))
        XCTAssertFalse(host.perform(shiftCommandReturn(in: host.window)))
        XCTAssertFalse(host.perform(commandD(in: host.window)))
        XCTAssertFalse(host.perform(commandR(in: host.window)))
        // Option-Command-D turns Dock hiding on and off system-wide.
        XCTAssertFalse(host.perform(optionCommandD(in: host.window)))
        host.settle()
        XCTAssertTrue(drafts.isEmpty)
        XCTAssertTrue(accepted.isEmpty)
        XCTAssertTrue(decisions.isEmpty)
    }

    func testOpeningTheReasonEditorLeavesPlainRejectAndApproveOnThePlanCard() throws {
        // A second chord on the same letter once swallowed the reject key here.
        var decisions: [AgentActionDecision] = []
        let request = try planReviewRequest()
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                initialPlanDocument: .render(try XCTUnwrap(request.planReview).markdown),
                onDecision: { decisions.append($0) }
            )
        )
        XCTAssertTrue(host.perform(controlN(in: host.window)))
        XCTAssertEqual(decisions, [.deny])
    }

    func testARestoredReasonNeverAllowsOrDeniesByShortcut() {
        var decisions: [AgentActionDecision] = []
        var reasons: [AgentDenialReason] = []
        let request = permissionRequest(session: "restored-reason")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                initialDenialDraft: "Run it against staging first.",
                onDecision: { decisions.append($0) },
                onDenyWithReason: { reasons.append($0) }
            )
        )

        XCTAssertFalse(host.perform(controlY(in: host.window)))
        XCTAssertFalse(host.perform(controlN(in: host.window)))
        XCTAssertFalse(host.perform(controlR(in: host.window)))
        XCTAssertFalse(host.perform(controlA(in: host.window)))
        _ = host.perform(commandReturn(in: host.window))
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertTrue(reasons.isEmpty, "only the focused editor or the send button sends")
    }

    func testSecondaryAndUnrenderedRequestsDoNotOpenTheReasonEditor() throws {
        var drafts: [String?] = []
        let secondary = permissionRequest(session: "secondary-reason")
        let secondaryHost = host(
            ActionRequestSurface(
                request: secondary,
                now: secondary.createdAt,
                isKeyboardPrimary: false,
                onDecision: { _ in },
                onDenialDraftChange: { drafts.append($0) }
            )
        )
        XCTAssertFalse(secondaryHost.perform(controlR(in: secondaryHost.window)))

        let plan = try planReviewRequest()
        let planHost = host(
            ActionRequestSurface(
                request: plan,
                now: plan.createdAt,
                isKeyboardPrimary: true,
                onDecision: { _ in },
                onDenialDraftChange: { drafts.append($0) }
            )
        )
        XCTAssertFalse(planHost.perform(controlR(in: planHost.window)),
                       "a plan cannot be rejected before it can be read")
        planHost.settle()
        XCTAssertTrue(drafts.isEmpty)
    }

    func testARenderedPlanOpensTheReasonEditor() throws {
        var drafts: [String?] = []
        var decisions: [AgentActionDecision] = []
        let request = try planReviewRequest()
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                initialPlanDocument: .render(try XCTUnwrap(request.planReview).markdown),
                onDecision: { decisions.append($0) },
                onDenialDraftChange: { drafts.append($0) }
            )
        )
        XCTAssertTrue(host.perform(controlR(in: host.window)))
        host.settle()
        XCTAssertEqual(drafts.last, .some(""))
        XCTAssertFalse(host.perform(controlY(in: host.window)))
        _ = host.perform(commandReturn(in: host.window))
        XCTAssertTrue(decisions.isEmpty, "Approve plan is not reachable while writing feedback")
    }

    func testCommandReturnInAnotherCardsAnswerEditorNeverDecidesTheOldestRequest() throws {
        // SwiftUI resolves a bound shortcut before the focused editor is
        // asked, so the panel must leave the oldest card unbound while an
        // answer is being written on another one.
        var decisions: [AgentActionDecision] = []
        var answers: [[AgentQuestionAnswer]] = []
        let oldest = permissionRequest(session: "oldest")
        let asking = questionRequest()
        let question = try XCTUnwrap(asking.questions.first)
        var draft = QuestionAnswerDraft(questions: asking.questions)
        draft.useFreeText(in: question)
        draft.setText("Run both, unit tests first.", in: question)
        var cache = QuestionAnswerDraftCache()
        cache.reconcile([oldest, asking])
        cache.save(draft, for: asking.id)
        // The gate NotchPanelView applies to the oldest request's card.
        let oldestOwnsShortcuts = !cache.hasFreeTextOpen(otherThan: oldest.id)
        XCTAssertFalse(oldestOwnsShortcuts)

        let host = host(
            VStack(spacing: 2) {
                ActionRequestSurface(
                    request: oldest,
                    now: oldest.createdAt,
                    isKeyboardPrimary: oldestOwnsShortcuts,
                    onDecision: { decisions.append($0) }
                )
                ActionRequestSurface(
                    request: asking,
                    now: asking.createdAt,
                    isKeyboardPrimary: false,
                    initialQuestionDraft: draft,
                    onDecision: { _ in XCTFail("A question never emits a permission decision") },
                    onAnswer: { answers.append($0) }
                )
            },
            size: NSSize(width: 420, height: 720)
        )
        host.settle()
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(host.hostingView).compactMap { $0 as? NativeQuestionNSTextView }.first)
        XCTAssertTrue(host.window.makeFirstResponder(editor))

        XCTAssertFalse(host.perform(controlY(in: host.window)))
        XCTAssertFalse(host.perform(controlN(in: host.window)))
        _ = host.perform(commandReturn(in: host.window))
        XCTAssertTrue(decisions.isEmpty, "the oldest request was not what the user was answering")
        XCTAssertEqual(answers.count, 1, "the focused editor sends for its own card")
        XCTAssertEqual(answers.first?.first?.freeText, "Run both, unit tests first.")
    }

    // MARK: - The system-wide keys go with the decision buttons

    override func setUp() async throws {
        await MainActor.run { DecisionKeyClaims.shared.releaseAll() }
    }

    override func tearDown() async throws {
        await MainActor.run { DecisionKeyClaims.shared.releaseAll() }
    }

    func testThePrimaryCardHoldsTheKeysOnlyWhileItsTwoButtonsAreShowing() {
        let request = permissionRequest(session: "claim")
        let host = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { _ in }
            )
            .environment(\.islandDecisionKeysLive, true)
        )
        host.settle()
        XCTAssertEqual(DecisionKeyClaims.shared.owner, .action(request.id))

        // A reason is being written: the decision row has left, and in the
        // editor Control-Y and Control-N are editing keys.
        XCTAssertTrue(host.perform(controlR(in: host.window)))
        host.settle()
        XCTAssertNil(DecisionKeyClaims.shared.owner)
    }

    func testACardThatDoesNotOwnThePanelsKeysNeverClaimsThem() {
        let request = permissionRequest(session: "no-claim")
        let secondary = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: false,
                onDecision: { _ in }
            )
            .environment(\.islandDecisionKeysLive, true)
        )
        secondary.settle()
        XCTAssertNil(DecisionKeyClaims.shared.owner)

        // Outside the real panel (a preview, a snapshot, the Welcome tour)
        // nothing takes the keys from other apps.
        let preview = host(
            ActionRequestSurface(
                request: request,
                now: request.createdAt,
                isKeyboardPrimary: true,
                onDecision: { _ in }
            )
        )
        preview.settle()
        XCTAssertNil(DecisionKeyClaims.shared.owner)
    }

    func testAPlanOrAQuestionNeverClaimsTheSystemWideKeys() throws {
        let plan = try planReviewRequest()
        let planHost = host(
            ActionRequestSurface(
                request: plan,
                now: plan.createdAt,
                isKeyboardPrimary: true,
                initialPlanDocument: .render(try XCTUnwrap(plan.planReview).markdown),
                onDecision: { _ in }
            )
            .environment(\.islandDecisionKeysLive, true)
        )
        planHost.settle()
        XCTAssertNil(DecisionKeyClaims.shared.owner, "a plan is approved in the panel, with the panel's keyboard")

        let question = questionRequest()
        let questionHost = host(
            ActionRequestSurface(
                request: question,
                now: question.createdAt,
                isKeyboardPrimary: true,
                onDecision: { _ in }
            )
            .environment(\.islandDecisionKeysLive, true)
        )
        questionHost.settle()
        XCTAssertNil(DecisionKeyClaims.shared.owner)
    }

    func testACodexApprovalAnswersTheKeysThroughItsOwnButtons() {
        var decisions: [CodexNativeApprovalDecision] = []
        let entry = codexApproval()
        let host = host(
            CodexNativeApprovalRow(
                entry: entry,
                sessionTitle: "Release",
                isKeyboardPrimary: true,
                canRespond: true,
                onDecision: { decisions.append($0) },
                onOpen: {}
            )
            .environment(\.islandDecisionKeysLive, true)
        )
        host.settle()
        XCTAssertEqual(DecisionKeyClaims.shared.owner, .codexApproval(entry.id))

        // What the hot-key service sends when Control-Y arrives from any app.
        DecisionKeyClaims.shared.presses.send(.init(owner: .codexApproval(entry.id), shortcut: .allow))
        DecisionKeyClaims.shared.presses.send(.init(owner: .codexApproval("another"), shortcut: .deny))
        XCTAssertEqual(decisions, [.allowOnce], "a press for another card is not this card's")

        // With the panel's keyboard the same keys work without the service.
        XCTAssertTrue(host.perform(controlN(in: host.window)))
        XCTAssertEqual(decisions, [.allowOnce, .deny])
    }

    func testACodexApprovalThatCannotBeAnsweredHereHoldsNoKeys() {
        var decisions: [CodexNativeApprovalDecision] = []
        let entry = codexApproval()
        for (primary, canRespond) in [(true, false), (false, true)] {
            let host = host(
                CodexNativeApprovalRow(
                    entry: entry,
                    sessionTitle: "Release",
                    isKeyboardPrimary: primary,
                    canRespond: canRespond,
                    onDecision: { decisions.append($0) },
                    onOpen: {}
                )
                .environment(\.islandDecisionKeysLive, true)
            )
            host.settle()
            XCTAssertNil(DecisionKeyClaims.shared.owner)
            XCTAssertFalse(host.perform(controlY(in: host.window)))
            XCTAssertFalse(host.perform(controlN(in: host.window)))
        }
        XCTAssertTrue(decisions.isEmpty)

        let stale = CodexNativeApproval(
            id: "stale", requestFingerprint: "f", conversationID: "thread", kind: .command,
            binding: .init(epoch: UUID(), ownerClientID: "owner"), isCurrent: false,
            details: .command(command: "swift test", cwd: "/tmp/project", reason: nil)
        )
        XCTAssertFalse(CodexNativeApprovalRow.decisionKeysAreBound(isKeyboardPrimary: true, canRespond: true, entry: stale))
        let unprojected = CodexNativeApproval(
            id: "bare", requestFingerprint: "f", conversationID: "thread", kind: .permissions,
            binding: .init(epoch: UUID(), ownerClientID: "owner"), isCurrent: true
        )
        XCTAssertFalse(CodexNativeApprovalRow.decisionKeysAreBound(isKeyboardPrimary: true, canRespond: true, entry: unprojected),
                       "a request with nothing to read is answered in Codex")
    }

    private func codexApproval() -> CodexNativeApproval {
        CodexNativeApproval(
            id: "approval", requestFingerprint: "f", conversationID: "thread", kind: .command,
            binding: .init(epoch: UUID(), ownerClientID: "owner"), isCurrent: true,
            details: .command(command: "swift test", cwd: "/tmp/project", reason: nil)
        )
    }

    private func permissionRequest(session: String, suggestedRule: Bool = false) -> AgentActionRequest {
        AgentActionRequest(
            source: suggestedRule ? "claude-code" : "codex",
            sessionId: session,
            kind: .permission,
            title: "Allow shell command?",
            message: "Codex wants to verify the app bundle.",
            detail: "codesign --verify --deep --strict 'Dev Island.app'",
            suggestedAllowRule: suggestedRule ? Self.suggestedRule : nil,
            createdAt: fixedNow,
            timeout: 90
        )
    }

    private func planReviewRequest() throws -> AgentActionRequest {
        let review = try XCTUnwrap(AgentPlanReview(
            markdown: "# Release plan\n\n1. Test\n2. Build",
            originalInputJSON: Data(#"{"plan":"Release plan"}"#.utf8)
        ))
        return AgentActionRequest(
            source: "claude-code",
            sessionId: "plan-review",
            kind: .planReview,
            title: "Review Claude Code plan",
            message: "Claude Code is ready to begin implementation.",
            planReview: review,
            createdAt: fixedNow,
            timeout: 90
        )
    }

    private func questionRequest() -> AgentActionRequest {
        AgentActionRequest(
            source: "claude-code",
            sessionId: "question",
            kind: .question,
            title: "Claude Code needs input",
            message: "Choose one option to continue.",
            questions: [
                AgentQuestion(
                    question: "Which verification should run?",
                    header: "Checks",
                    options: [
                        AgentQuestionOption(label: "Unit tests"),
                        AgentQuestionOption(label: "Visual review"),
                    ]
                ),
            ],
            createdAt: fixedNow,
            timeout: 90
        )
    }

    /// A rule as Claude Code suggests one, decoded the way the Hook does.
    private static var suggestedRule: AgentPermissionRule? {
        let json = #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"codesign:*"}],"behavior":"allow","destination":"localSettings"}"#
        guard let value = try? JSONDecoder().decode(HookJSONValue.self, from: Data(json.utf8)) else { return nil }
        return AgentPermissionRule(suggestion: value)
    }

    private var fixedNow: Date {
        Date(timeIntervalSince1970: 1_787_700_000)
    }

    @MainActor
    private final class HostedSurface<Content: View> {
        let window: NSWindow
        let hostingView: NSHostingView<Content>

        init(content: Content, size: NSSize) {
            _ = NSApplication.shared
            hostingView = NSHostingView(rootView: content)
            hostingView.frame = NSRect(origin: .zero, size: size)

            window = NSWindow(
                contentRect: NSRect(
                    x: -10_000,
                    y: -10_000,
                    width: size.width,
                    height: size.height
                ),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeFirstResponder(hostingView)
            hostingView.layoutSubtreeIfNeeded()
        }

        func perform(_ event: NSEvent) -> Bool {
            window.performKeyEquivalent(with: event)
        }

        /// Let SwiftUI apply a state change before the next key arrives.
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    private func host<Content: View>(
        _ content: Content,
        size: NSSize = NSSize(width: 420, height: 360)
    ) -> HostedSurface<Content> {
        HostedSurface(content: content, size: size)
    }

    private func commandReturn(in window: NSWindow) -> NSEvent {
        keyEvent(
            characters: "\r",
            modifiers: [.command],
            keyCode: 36,
            window: window
        )
    }

    private func shiftCommandReturn(in window: NSWindow) -> NSEvent {
        keyEvent(
            characters: "\r",
            modifiers: [.command, .shift],
            keyCode: 36,
            window: window
        )
    }

    private func controlReturn(in window: NSWindow) -> NSEvent {
        keyEvent(
            characters: "\r",
            modifiers: [.control],
            keyCode: 36,
            window: window
        )
    }

    /// A Control chord as the system delivers it: the typed character is
    /// the control code, the unmodified one the letter.
    private func control(_ letter: Character, keyCode: UInt16, in window: NSWindow) -> NSEvent {
        let code = UnicodeScalar(letter.asciiValue! - 96)
        return NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.control],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: String(Character(code)),
            charactersIgnoringModifiers: String(letter),
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    private func controlY(in window: NSWindow) -> NSEvent { control("y", keyCode: 16, in: window) }
    private func controlN(in window: NSWindow) -> NSEvent { control("n", keyCode: 45, in: window) }
    private func controlT(in window: NSWindow) -> NSEvent { control("t", keyCode: 17, in: window) }
    private func controlR(in window: NSWindow) -> NSEvent { control("r", keyCode: 15, in: window) }
    private func controlA(in window: NSWindow) -> NSEvent { control("a", keyCode: 0, in: window) }

    private func commandD(in window: NSWindow) -> NSEvent {
        keyEvent(
            characters: "d",
            modifiers: [.command],
            keyCode: 2,
            window: window
        )
    }

    private func commandR(in window: NSWindow) -> NSEvent {
        keyEvent(
            characters: "r",
            modifiers: [.command],
            keyCode: 15,
            window: window
        )
    }

    private func optionCommandD(in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .option],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "∂",
            charactersIgnoringModifiers: "d",
            isARepeat: false,
            keyCode: 2
        )!
    }

    private func escape(in window: NSWindow) -> NSEvent {
        keyEvent(
            characters: "\u{1B}",
            modifiers: [],
            keyCode: 53,
            window: window
        )
    }

    private func keyEvent(
        characters: String,
        modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16,
        window: NSWindow
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }
}
