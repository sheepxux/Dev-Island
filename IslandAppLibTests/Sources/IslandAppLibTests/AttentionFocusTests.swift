import XCTest
import IslandCore
@testable import IslandAppLib

/// The panel that opens by itself for a request shows that request alone,
/// as Vibe Island's approval focus does.
@MainActor
final class AttentionFocusTests: XCTestCase {
    private let request = TaskIdentity(source: "codex", id: "asks")

    private func coordinator(delay: TimeInterval = 0, grace: TimeInterval = 0.05) -> IslandCoordinator {
        let coordinator = IslandCoordinator()
        coordinator.attentionOpenDelay = delay
        coordinator.attentionFocusGrace = grace
        return coordinator
    }

    private func settle(_ seconds: TimeInterval = 0.2) {
        let settled = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { settled.fulfill() }
        wait(for: [settled], timeout: seconds + 2)
    }

    // MARK: - When the panel focuses

    func testAnAutomaticOpenFromTheCompactIslandFocuses() {
        let coordinator = coordinator()
        coordinator.expandForAttention(highlighting: request)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(coordinator.highlightedTask, request)
        XCTAssertTrue(coordinator.focusesAttention)
        XCTAssertFalse(coordinator.automaticCollapseArmed, "a programmatic open stays put, as before")
        XCTAssertNil(coordinator.explicitRevealIntent, "not a navigation the user asked for")
    }

    func testTheHiddenPanelIsLaidOutFocusedAFrameBeforeItOpens() {
        let coordinator = coordinator(delay: 0.03)
        coordinator.expandForAttention(highlighting: request)
        XCTAssertEqual(coordinator.mode, .collapsed, "the panel measures its focused height first")
        XCTAssertTrue(coordinator.focusesAttention)
        XCTAssertEqual(coordinator.highlightedTask, request)
        coordinator.noteAttentionFocus(shown: true)   // the hidden panel shows the card
        settle()
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertTrue(coordinator.focusesAttention)
    }

    func testACollapseDuringThatFrameCancelsTheOpen() {
        let coordinator = coordinator(delay: 0.03)
        coordinator.expandForAttention(highlighting: request)
        coordinator.collapse()
        let settled = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settled.fulfill() }
        wait(for: [settled], timeout: 2)
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertFalse(coordinator.focusesAttention)
    }

    func testAPanelTheUserOpenedStaysAsTheyLeftIt() {
        let coordinator = coordinator()
        coordinator.expandFromPointer()
        coordinator.expandForAttention(highlighting: request)
        XCTAssertFalse(coordinator.focusesAttention, "a new request does not hide the list they are reading")
        XCTAssertEqual(coordinator.highlightedTask, request)
    }

    func testAShownFocusStaysFocusedForTheNextRequest() {
        let coordinator = coordinator()
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: true)
        coordinator.expandForAttention(highlighting: TaskIdentity(source: "claude-code", id: "next"))
        XCTAssertTrue(coordinator.focusesAttention)
    }

    func testAFocusThatStopsShowingEndsAtOnce() {
        // Its requests were answered, or the user chose Show all.
        let coordinator = coordinator()
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: true)
        coordinator.noteAttentionFocus(shown: false)
        XCTAssertFalse(coordinator.focusesAttention)
        coordinator.expandForAttention(highlighting: TaskIdentity(source: "claude-code", id: "later"))
        XCTAssertFalse(coordinator.focusesAttention, "a later request leaves the full list alone")
    }

    func testAFocusWaitsAMomentForARequestThatLandsAfterTheOpen() {
        // A hook's waiting signal arrives before its request is stored.
        let coordinator = coordinator(grace: 0.5)
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: false)
        XCTAssertTrue(coordinator.focusesAttention, "still waiting for the card")
        coordinator.expandForAttention(highlighting: request)   // the request itself lands
        XCTAssertTrue(coordinator.focusesAttention)
        coordinator.noteAttentionFocus(shown: true)
        settle(0.7)
        XCTAssertTrue(coordinator.focusesAttention, "shown in time: the grace no longer applies")
    }

    func testAFocusThatNeverShowsEndsAfterItsGrace() {
        let coordinator = coordinator(grace: 0.05)
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: false)
        settle()
        XCTAssertFalse(coordinator.focusesAttention, "the session had no request to show")
        coordinator.expandForAttention(highlighting: TaskIdentity(source: "claude-code", id: "later"))
        XCTAssertFalse(coordinator.focusesAttention, "a later request leaves the list the user reads alone")
    }

    func testAnotherSessionsWaitingSignalDoesNotEndAShownFocus() {
        // Session Y turns waiting before its request is stored; the focus on
        // X's request is still showing, so it stays, and Y's card joins it.
        let coordinator = coordinator()
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: true)
        coordinator.expandForAttention(highlighting: TaskIdentity(source: "claude-code", id: "y"))
        XCTAssertTrue(coordinator.focusesAttention)
        coordinator.expandForAttention(highlighting: TaskIdentity(source: "claude-code", id: "y"))
        XCTAssertTrue(coordinator.focusesAttention)
    }

    func testWhileCollapsedTheReportOnlyRecords() {
        let coordinator = coordinator(delay: 0.03)
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: false)
        XCTAssertTrue(coordinator.focusesAttention, "the request may still be on its way")
        coordinator.collapse()
    }

    func testEveryOtherOpenAndEveryCollapseEndsTheFocus() {
        let opens: [(String, (IslandCoordinator) -> Void)] = [
            ("expand", { $0.expand() }),
            ("pointer", { $0.expandFromPointer() }),
            ("highlight", { $0.expand(highlighting: TaskIdentity(source: "codex", id: "other")) }),
            ("explicit reveal", { $0.revealExplicitly(TaskIdentity(source: "codex", id: "other")) }),
            ("untargeted reveal", { $0.revealExplicitly() }),
            ("collapse", { $0.collapse() }),
        ]
        for (name, open) in opens {
            let coordinator = coordinator()
            coordinator.expandForAttention(highlighting: request)
            open(coordinator)
            XCTAssertFalse(coordinator.focusesAttention, name)
        }
    }

    func testAnOpenWithoutAKnownSessionStillFocuses() {
        let coordinator = coordinator()
        coordinator.expandForAttention()
        XCTAssertTrue(coordinator.focusesAttention)
        XCTAssertNil(coordinator.highlightedTask)
    }

    func testOnlyAWaitingTransitionFocusesAFailureOpensTheList() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func transition(to status: TaskStatus) -> TaskTransition {
            TaskTransition(task: AgentTask(id: "s", source: "codex", title: "P", status: status,
                                           createdAt: start, updatedAt: start, taskURL: ""),
                           oldStatus: .running)
        }
        XCTAssertTrue(IslandAutomaticExpansionPolicy.focusesAttention(for: transition(to: .waiting)))
        XCTAssertFalse(IslandAutomaticExpansionPolicy.focusesAttention(for: transition(to: .failed)))
    }

    // MARK: - What the focus shows

    func testTheFocusHoldsWhileARequestWaitsAndUntilShowAll() {
        XCTAssertTrue(AttentionFocusPolicy.isFocusing(opensForAttention: true, showsAll: false, attentionCount: 1))
        XCTAssertTrue(AttentionFocusPolicy.isFocusing(opensForAttention: true, showsAll: false, attentionCount: 2),
                      "the next queued request takes over when one is answered")
        XCTAssertFalse(AttentionFocusPolicy.isFocusing(opensForAttention: true, showsAll: true, attentionCount: 1),
                       "Show all")
        XCTAssertFalse(AttentionFocusPolicy.isFocusing(opensForAttention: true, showsAll: false, attentionCount: 0),
                       "answered: the list returns")
        XCTAssertFalse(AttentionFocusPolicy.isFocusing(opensForAttention: false, showsAll: false, attentionCount: 1),
                       "opened by the user")
    }

    func testTheFocusKeepsTheChordsRequestInSight() {
        let items = ["native", "hook-1", "hook-2"]
        XCTAssertEqual(AttentionFocusPolicy.shownItems(items, id: { $0 }, chordTarget: "hook-1"),
                       ["native", "hook-1"], "the chord never decides a request the user cannot see")
        XCTAssertEqual(AttentionFocusPolicy.shownItems(items, id: { $0 }, chordTarget: "native"), ["native"])
        XCTAssertEqual(AttentionFocusPolicy.shownItems(items, id: { $0 }, chordTarget: nil), ["native"])
        XCTAssertEqual(AttentionFocusPolicy.shownItems([String](), id: { $0 }, chordTarget: "hook-1"), [])
    }

    func testTheFocusNeverHidesADraft() {
        // A reason being written pauses the shortcuts of the card on show;
        // its own card stays beside it, in queue order.
        let items = ["oldest", "middle", "drafted"]
        XCTAssertEqual(AttentionFocusPolicy.shownItems(items, id: { $0 }, chordTarget: "oldest", drafted: ["drafted"]),
                       ["oldest", "drafted"])
        XCTAssertEqual(AttentionFocusPolicy.shownItems(items, id: { $0 }, chordTarget: "middle", drafted: ["drafted"]),
                       ["oldest", "middle", "drafted"])
    }

    func testEverySessionTheFocusOpenedForKeepsItsRow() {
        let coordinator = coordinator()
        let other = TaskIdentity(source: "claude-code", id: "later")
        coordinator.expandForAttention(highlighting: request)
        coordinator.noteAttentionFocus(shown: true)
        coordinator.expandForAttention(highlighting: other)
        XCTAssertEqual(coordinator.attentionFocusSessions, [request, other],
                       "the highlight moves; the session the focus opened for does not drop out")
        coordinator.collapse()
        XCTAssertTrue(coordinator.attentionFocusSessions.isEmpty)
    }

    func testTriggersBeforeTheOpenJoinTheSameFocus() {
        let coordinator = coordinator(delay: 0.03)
        let other = TaskIdentity(source: "claude-code", id: "later")
        coordinator.expandForAttention(highlighting: request)
        coordinator.expandForAttention(highlighting: other)
        XCTAssertEqual(coordinator.attentionFocusSessions, [request, other])
        coordinator.collapse()
    }

    func testTheHiddenPanelWaitsBrieflyForALateCard() {
        // The card lands within the wait: the island opens straight to it.
        let coordinator = coordinator(delay: 0.02)
        coordinator.attentionCardWait = 0.5
        coordinator.expandForAttention(highlighting: request)
        settle(0.1)
        XCTAssertEqual(coordinator.mode, .collapsed, "no card yet: still laying out")
        coordinator.noteAttentionFocus(shown: true)
        settle(0.15)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertTrue(coordinator.focusesAttention)
    }

    func testAJoiningTriggerDoesNotPostponeTheOpen() {
        let coordinator = coordinator(delay: 0.02)
        coordinator.attentionCardWait = 0.2
        coordinator.expandForAttention(highlighting: request)
        settle(0.15)
        coordinator.expandForAttention(highlighting: TaskIdentity(source: "claude-code", id: "later"))
        settle(0.15)
        XCTAssertEqual(coordinator.mode, .expanded, "the first trigger's deadline holds")
        XCTAssertEqual(coordinator.attentionFocusSessions.count, 2)
    }

    func testALateCardDoesNotHoldTheIslandForLong() {
        let coordinator = coordinator(delay: 0.02)
        coordinator.attentionCardWait = 0.1
        coordinator.expandForAttention(highlighting: request)
        settle(0.4)
        XCTAssertEqual(coordinator.mode, .expanded, "opens anyway; the grace covers the card after")
    }

    func testADecisionKeyRestsFaintAndComesUpUnderThePointer() {
        XCTAssertEqual(ActionDecisionLabel.shortcutOpacity(hovered: true), 1)
        let resting = ActionDecisionLabel.shortcutOpacity(hovered: false)
        XCTAssertGreaterThan(resting, 0.3, "still there to be found")
        XCTAssertLessThan(resting, 0.6, "quiet until the pointer comes")
    }

    func testTheShowAllRowCountsWhatTheFocusLeavesOut() {
        XCTAssertEqual(AttentionFocusPolicy.hiddenCount(attention: 1, shown: 1, waiting: 0, shownWaiting: 0,
                                                        fallbackQuestions: 0, grouped: 0), 0,
                       "the request is all there is: no row")
        XCTAssertEqual(AttentionFocusPolicy.hiddenCount(attention: 3, shown: 2, waiting: 2, shownWaiting: 1,
                                                        fallbackQuestions: 1, grouped: 3), 6,
                       "the session the open was for stays in sight beside the request")
        XCTAssertEqual(AttentionFocusPolicy.showAllTitle(sessionCount: 3, language: .english), "Show all 3 sessions")
        XCTAssertEqual(AttentionFocusPolicy.showAllTitle(sessionCount: 3, language: .simplifiedChinese), "显示全部 3 个会话")
        XCTAssertEqual(AttentionFocusPolicy.showAllTitle(sessionCount: 1, language: .english), "Show all sessions")
    }
}
