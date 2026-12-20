import XCTest
import IslandCore
@testable import IslandAppLib

/// The island opens by itself for a finished or failed task, stays for its
/// dwell and folds again, as Vibe Island's does. A request that waits on
/// the user never goes by itself.
@MainActor
final class IslandBriefRevealTests: XCTestCase {
    private let finished = TaskIdentity(source: "codex", id: "finished")
    private let other = TaskIdentity(source: "claude-code", id: "other")

    private func coordinator(pointerOnIsland: Bool = false) -> IslandCoordinator {
        let coordinator = IslandCoordinator()
        coordinator.pointerIsOnIsland = { pointerOnIsland }
        coordinator.outsideClickEndsBriefReveal = { false }
        coordinator.collapsesOnLeave = { true }
        coordinator.attentionOpenDelay = 0
        coordinator.briefFocusLinger = 0
        return coordinator
    }

    private func wait(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testItOpensOnTheSessionAndFoldsWhenItsTimeIsUp() async throws {
        let coordinator = coordinator()
        XCTAssertTrue(coordinator.expandBriefly(highlighting: finished, dwell: 0.1))
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(coordinator.highlightedTask, finished)
        XCTAssertTrue(coordinator.isBriefReveal)
        XCTAssertFalse(coordinator.automaticCollapseArmed, "a hover-out that was never a visit cannot fold it early")
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertFalse(coordinator.isBriefReveal)
    }

    func testAPointerRestingOnItWhenTheTimeIsUpKeepsItUntilItLeaves() async throws {
        let coordinator = coordinator(pointerOnIsland: true)
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertFalse(coordinator.isBriefReveal)
        XCTAssertTrue(coordinator.automaticCollapseArmed)
        coordinator.scheduleCollapse()
        try await wait(IslandCoordinator.collapseDelay + 0.15)
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testPointingAtItDuringItsDwellTakesItOver() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        coordinator.armAutomaticCollapse()
        XCTAssertFalse(coordinator.isBriefReveal)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded, "it no longer goes by itself")
    }

    func testEscEndsItEarly() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.2)
        coordinator.collapse()
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertFalse(coordinator.isBriefReveal)
        // The old dwell does not close a panel opened since.
        coordinator.expandFromPointer()
        try await wait(0.4)
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testAClickElsewhereLeavesItUnlessTheOwnerChoseOtherwise() {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.collapseForOutsideClick()
        XCTAssertEqual(coordinator.mode, .expanded)
        coordinator.outsideClickEndsBriefReveal = { true }
        coordinator.collapseForOutsideClick()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testAClickElsewhereStillClosesEveryOtherPanel() {
        let coordinator = coordinator()
        coordinator.expandFromPointer()
        coordinator.collapseForOutsideClick()
        XCTAssertEqual(coordinator.mode, .collapsed)
        coordinator.expandForAttention(highlighting: other)
        XCTAssertEqual(coordinator.mode, .expanded)
        coordinator.collapseForOutsideClick()
        XCTAssertEqual(coordinator.mode, .collapsed, "a request's panel closes on a click outside, as before")
        // One the user took over is theirs: a click outside closes it.
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.armAutomaticCollapse()
        coordinator.collapseForOutsideClick()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testAResultLeavesAPanelTheUserOpenedAlone() async throws {
        let coordinator = coordinator()
        coordinator.expandFromPointer()
        XCTAssertFalse(coordinator.expandBriefly(highlighting: finished, dwell: 0.1))
        XCTAssertNil(coordinator.highlightedTask)
        XCTAssertTrue(coordinator.automaticCollapseArmed)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testAResultMayOpenTheIslandOnlyWhileNothingWaits() {
        func task(_ id: String, _ status: TaskStatus) -> AgentTask {
            AgentTask(id: id, source: "codex", title: id, status: status, createdAt: .now, updatedAt: .now,
                      taskURL: "file:///tmp/\(id)")
        }
        typealias Policy = IslandAutomaticExpansionPolicy
        XCTAssertTrue(Policy.resultMayOpen(tasks: [task("a", .completed), task("b", .running)], pendingRequests: 0))
        XCTAssertFalse(Policy.resultMayOpen(tasks: [task("a", .completed), task("b", .waiting)], pendingRequests: 0),
                       "a session waits: the shut island is not opened for a result (the panel's holds only exist while it is open)")
        XCTAssertFalse(Policy.resultMayOpen(tasks: [task("a", .completed)], pendingRequests: 1))
        XCTAssertTrue(Policy.resultMayOpen(tasks: [], pendingRequests: 0))
        // A session resting at its prompt reads as waiting too (Claude Code
        // says so a minute after every turn). It must not keep every other
        // result from opening the island.
        var resting = task("b", .waiting)
        resting.currentPhase = Policy.inputPhase
        XCTAssertTrue(Policy.resultMayOpen(tasks: [task("a", .completed), resting], pendingRequests: 0))
        var asking = task("c", .waiting)
        asking.currentPhase = "Needs approval"
        XCTAssertFalse(Policy.resultMayOpen(tasks: [resting, asking], pendingRequests: 0))
    }

    func testAPanelThatOpenedAsABriefRevealIsOneUntilItIsOpenedSomeOtherWay() async throws {
        // The window keeps a reveal out of a full-screen app by this flag.
        // `isBriefReveal` drops before the fold begins, so the island would
        // show for the length of its own closing.
        let coordinator = coordinator()
        XCTAssertFalse(coordinator.openedAsBriefReveal)
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        XCTAssertTrue(coordinator.openedAsBriefReveal)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertFalse(coordinator.isBriefReveal)
        XCTAssertTrue(coordinator.openedAsBriefReveal, "still true while it folds")
        coordinator.expandFromPointer()
        XCTAssertFalse(coordinator.openedAsBriefReveal)
        coordinator.collapse()
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.expandForAttention(highlighting: other)
        XCTAssertFalse(coordinator.openedAsBriefReveal, "a request's panel shows over a full-screen app")
    }

    func testAnOwedFoldDoesNotDependOnThePointerLeaveSwitch() async throws {
        let coordinator = coordinator()
        coordinator.collapsesOnLeave = { false }
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        let request = UUID()
        coordinator.setAutomaticCollapseSuppressed(true, owner: request)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded)
        coordinator.setAutomaticCollapseSuppressed(false, owner: request)
        XCTAssertEqual(coordinator.mode, .collapsed, "the reveal was never the pointer's to close")
    }

    func testAnOwedFoldWaitsWhileThePointerIsOnThePanelAndIsForgottenOnceTheUserTakesOver() async throws {
        let coordinator = coordinator(pointerOnIsland: true)
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        let request = UUID()
        coordinator.setAutomaticCollapseSuppressed(true, owner: request)
        try await wait(0.3)
        coordinator.setAutomaticCollapseSuppressed(false, owner: request)
        XCTAssertEqual(coordinator.mode, .expanded, "the user is pointing at it")
        // They take it over; a later hold coming and going does not fold it.
        coordinator.armAutomaticCollapse()
        coordinator.pointerIsOnIsland = { false }
        coordinator.setAutomaticCollapseSuppressed(true, owner: request)
        coordinator.setAutomaticCollapseSuppressed(false, owner: request)
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testARevealThatARequestTookOverFoldsOnceTheRequestIsAnswered() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        // A request arrives without opening the island itself; the open
        // panel shows it and holds.
        let request = UUID()
        coordinator.setAutomaticCollapseSuppressed(true, owner: request)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded, "it stays while the request waits")
        XCTAssertTrue(coordinator.automaticCollapseArmed, "the fold is owed")
        // Answered elsewhere, pointer away: the panel reports the hold gone and asks for the fold.
        coordinator.setAutomaticCollapseSuppressed(false, owner: request)
        coordinator.scheduleCollapse()
        try await wait(IslandCoordinator.collapseDelay + 0.15)
        XCTAssertEqual(coordinator.mode, .collapsed, "it used to stay open until Esc")
    }

    func testAFailureDoesNotTakeARequestsOpenThatIsOnItsWay() async throws {
        let coordinator = coordinator()
        coordinator.attentionOpenDelay = 0.05
        coordinator.attentionCardWait = 0
        coordinator.expandForAttention(highlighting: other)
        XCTAssertTrue(coordinator.expandBriefly(highlighting: finished, dwell: 0.1, yields: false))
        XCTAssertEqual(coordinator.mode, .expanded, "the failure opens the full list, as it always did")
        XCTAssertFalse(coordinator.isBriefReveal)
        XCTAssertNil(coordinator.briefRevealFocus)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded, "and the panel stays: a request waits")
    }

    func testAResultDoesNotOpenTheIslandWhileARequestWaits() {
        let coordinator = coordinator()
        let request = UUID()
        coordinator.setAutomaticCollapseSuppressed(true, owner: request)
        XCTAssertFalse(coordinator.expandBriefly(highlighting: finished, dwell: 0.1))
        XCTAssertEqual(coordinator.mode, .collapsed)
        coordinator.setAutomaticCollapseSuppressed(false, owner: request)
        XCTAssertTrue(coordinator.expandBriefly(highlighting: finished, dwell: 0.1))
    }

    func testAResultDoesNotTakeAFocusedOpenThatIsOnItsWay() async throws {
        let coordinator = coordinator()
        coordinator.attentionOpenDelay = 0.05
        coordinator.attentionCardWait = 0
        coordinator.expandForAttention(highlighting: other)
        XCTAssertEqual(coordinator.mode, .collapsed, "the focused open is a frame away")
        XCTAssertFalse(coordinator.expandBriefly(highlighting: finished, dwell: 0.1))
        try await wait(0.4)
        XCTAssertEqual(coordinator.mode, .expanded, "the request opened the island, and it stays")
        XCTAssertEqual(coordinator.highlightedTask, other)
    }

    func testARequestArrivingDuringTheDwellKeepsThePanel() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        coordinator.expandForAttention(highlighting: other)
        XCTAssertFalse(coordinator.isBriefReveal)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(coordinator.highlightedTask, other)
    }

    func testARequestShowingWhenTheTimeIsUpKeepsThePanel() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        coordinator.setAutomaticCollapseSuppressed(true, owner: UUID())
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertFalse(coordinator.isBriefReveal)
    }

    func testASecondResultMovesTheRevealAndStartsItsTimeAgain() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.3)
        try await wait(0.2)
        XCTAssertTrue(coordinator.expandBriefly(highlighting: other, dwell: 0.3))
        XCTAssertEqual(coordinator.highlightedTask, other)
        try await wait(0.2)
        XCTAssertEqual(coordinator.mode, .expanded, "the first reveal's time no longer counts")
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testAFailureOpensOverAnOpenPanelAsBeforeAndThatPanelStays() async throws {
        let coordinator = coordinator()
        coordinator.expandFromPointer()
        XCTAssertTrue(coordinator.expandBriefly(highlighting: finished, dwell: 0.1, yields: false))
        XCTAssertEqual(coordinator.highlightedTask, finished)
        XCTAssertFalse(coordinator.isBriefReveal, "the panel was already open: it does not start going by itself")
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testAFailureOnAShutIslandIsABriefReveal() async throws {
        let coordinator = coordinator()
        XCTAssertTrue(coordinator.expandBriefly(highlighting: finished, dwell: 0.1, yields: false))
        XCTAssertTrue(coordinator.isBriefReveal)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    // MARK: - The one session it shows

    func testItShowsOnlyTheSessionItOpenedFor() async throws {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        XCTAssertEqual(coordinator.briefRevealFocus, finished)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertNil(coordinator.briefRevealFocus, "the next open starts from the full list")
    }

    func testTheIslandOpensOnceTheHiddenPanelShowsTheOneSession() async throws {
        let coordinator = coordinator()
        coordinator.attentionOpenDelay = 0.03
        coordinator.attentionCardWait = 5
        XCTAssertTrue(coordinator.expandBriefly(highlighting: finished, dwell: 0.2))
        XCTAssertEqual(coordinator.mode, .collapsed, "the panel is laid out first")
        XCTAssertEqual(coordinator.briefRevealFocus, finished)
        XCTAssertEqual(coordinator.highlightedTask, finished)
        try await wait(0.15)
        XCTAssertEqual(coordinator.mode, .collapsed, "it waits for the panel, not for a fixed time")
        // Another session's layout is not this one's.
        coordinator.noteBriefFocus(shown: other)
        try await wait(0.1)
        XCTAssertEqual(coordinator.mode, .collapsed)
        coordinator.noteBriefFocus(shown: finished)
        try await wait(0.12)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertTrue(coordinator.isBriefReveal)
        XCTAssertEqual(coordinator.briefRevealFocus, finished)
        try await wait(0.35)
        XCTAssertEqual(coordinator.mode, .collapsed, "the dwell starts when the island opens")
    }

    func testAPanelThatIsLateDoesNotHoldTheIslandBack() async throws {
        let coordinator = coordinator()
        coordinator.attentionOpenDelay = 0.03
        coordinator.attentionCardWait = 0.1
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        try await wait(0.3)
        XCTAssertEqual(coordinator.mode, .expanded, "it opens anyway, and the panel settles after")
        XCTAssertEqual(coordinator.briefRevealFocus, finished)
    }

    func testARequestTakesAnOpenThatIsAFrameAway() async throws {
        let coordinator = coordinator()
        coordinator.attentionOpenDelay = 0.05
        coordinator.attentionCardWait = 0
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        coordinator.expandForAttention(highlighting: other)
        XCTAssertNil(coordinator.briefRevealFocus)
        try await wait(0.5)
        XCTAssertEqual(coordinator.mode, .expanded, "the request's panel stays")
        XCTAssertEqual(coordinator.highlightedTask, other)
        XCTAssertFalse(coordinator.isBriefReveal)
    }

    func testClosingBeforeTheOpenThatIsAFrameAwayCancelsIt() async throws {
        let coordinator = coordinator()
        coordinator.attentionOpenDelay = 0.05
        coordinator.expandBriefly(highlighting: finished, dwell: 0.1)
        coordinator.collapse()
        XCTAssertNil(coordinator.briefRevealFocus)
        try await wait(0.2)
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testAPanelTheUserTookOverKeepsItsLayout() {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.armAutomaticCollapse()
        XCTAssertEqual(coordinator.briefRevealFocus, finished, "pointing at it does not reflow the panel")
        // Any other open shows everything again.
        coordinator.collapse()
        coordinator.expandFromPointer()
        XCTAssertNil(coordinator.briefRevealFocus)
    }

    func testItFoldsWithItsOneRowAndTheFullListReturnsOutOfSight() async throws {
        let coordinator = coordinator()
        coordinator.briefFocusLinger = 0.15
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.collapse()
        XCTAssertEqual(coordinator.briefRevealFocus, finished, "the full list does not flash back while it folds")
        try await wait(0.3)
        XCTAssertNil(coordinator.briefRevealFocus, "the hidden panel is ready for the next open")
    }

    func testAnOpenWhileItFoldsShowsTheFullListAtOnce() async throws {
        let coordinator = coordinator()
        coordinator.briefFocusLinger = 0.15
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.collapse()
        coordinator.expandFromPointer()
        XCTAssertNil(coordinator.briefRevealFocus)
        coordinator.collapse()
        // A new reveal for the same session during the old one's fold keeps its focus.
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.collapse()
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        try await wait(0.3)
        XCTAssertEqual(coordinator.briefRevealFocus, finished)
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testASecondResultMovesTheFocus() {
        let coordinator = coordinator()
        coordinator.expandBriefly(highlighting: finished, dwell: 5)
        coordinator.expandBriefly(highlighting: other, dwell: 5)
        XCTAssertEqual(coordinator.briefRevealFocus, other)
    }

    func testAFailureOverAnOpenPanelShowsTheFullListAsBefore() {
        let coordinator = coordinator()
        coordinator.expandFromPointer()
        coordinator.expandBriefly(highlighting: finished, dwell: 5, yields: false)
        XCTAssertNil(coordinator.briefRevealFocus)
    }

    func testThePanelShowsTheOneSessionOnlyWhileNothingElseClaimsIt() {
        let rows = [other, finished]
        func shown(_ focus: TaskIdentity?, attention: Bool = false, showsAll: Bool = false,
                   pending: Int = 0) -> TaskIdentity? {
            AttentionFocusPolicy.resultFocus(focus, rows: rows, identity: { $0 },
                                             focusesAttention: attention, showsAll: showsAll, pendingCount: pending)
        }
        XCTAssertEqual(shown(finished), finished)
        XCTAssertNil(shown(nil), "any other open shows the full list")
        XCTAssertNil(shown(finished, showsAll: true), "the user asked for every session")
        XCTAssertNil(shown(finished, pending: 1), "a request is never hidden behind a result")
        XCTAssertNil(shown(finished, attention: true))
        XCTAssertNil(shown(TaskIdentity(source: "codex", id: "gone")), "its row left the list")
    }

    // MARK: - Preferences

    func testTheDefaultsAreVibeIslands() throws {
        let suite = "IslandBriefRevealTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(IslandBriefReveal.opensOnCompletion(in: defaults), "a finished task opens the island")
        XCTAssertEqual(IslandBriefReveal.dwell(in: defaults), 5)
        XCTAssertFalse(IslandBriefReveal.closesOnOutsideClick(in: defaults))
    }

    func testTheDwellIsOneOfItsChoices() throws {
        let suite = "IslandBriefRevealTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(IslandBriefReveal.dwellChoices, [3, 5, 10, 15, 30])
        XCTAssertTrue(IslandBriefReveal.dwellChoices.contains(IslandBriefReveal.dwellDefault))
        for seconds in IslandBriefReveal.dwellChoices {
            defaults.set(seconds, forKey: IslandBriefReveal.dwellKey)
            XCTAssertEqual(IslandBriefReveal.dwell(in: defaults), TimeInterval(seconds))
        }
        for stored in [0, -4, 7, 600] {
            defaults.set(stored, forKey: IslandBriefReveal.dwellKey)
            XCTAssertEqual(IslandBriefReveal.dwell(in: defaults), 5, "\(stored) is not a choice")
        }
        defaults.set("soon", forKey: IslandBriefReveal.dwellKey)
        XCTAssertEqual(IslandBriefReveal.dwell(in: defaults), 5)
    }

    // MARK: - What opens the island

    func testAFinishedTaskOpensTheIslandUnderItsOwnSwitch() {
        let done = TaskTransition(task: task(.completed), oldStatus: .running)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: done, attention: true, completion: true), .result)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: done, attention: false, completion: true), .result)
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(for: done, attention: true, completion: false))
        // The list loading is not a task finishing, and neither is a task
        // that was already finished.
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(
            for: TaskTransition(task: task(.completed), oldStatus: nil), attention: true, completion: true))
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(
            for: TaskTransition(task: task(.completed), oldStatus: .completed), attention: true, completion: true))
    }

    func testRequestsAndFailuresKeepTheirOwnSwitch() {
        let waiting = TaskTransition(task: task(.waiting), oldStatus: .running)
        let failed = TaskTransition(task: task(.failed), oldStatus: .running)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: waiting, attention: true, completion: false),
                       .attention)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: failed, attention: true, completion: false),
                       .failure)
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(for: waiting, attention: false, completion: true))
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(for: failed, attention: false, completion: true))
    }

    private func task(_ status: TaskStatus) -> AgentTask {
        AgentTask(id: "session-1", source: "codex", title: "DevLand", status: status,
                  createdAt: .now, updatedAt: .now, taskURL: "file:///tmp/DevLand")
    }
}
