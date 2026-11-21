import XCTest
import IslandCore
@testable import IslandAppLib

/// A finished turn is news until the user looks; a turn the user stopped
/// is not news and not a failure. Both as Vibe Island shows them.
@MainActor
final class TaskRestPresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func task(_ id: String = "s1", source: String = "codex", status: TaskStatus,
                      phase: String? = nil, updated: TimeInterval = 100) -> AgentTask {
        AgentTask(id: id, source: source, title: "Project", status: status, currentPhase: phase,
                  createdAt: start, updatedAt: start.addingTimeInterval(updated), taskURL: "")
    }

    // MARK: - Interruptions rest

    func testAUserInterruptionIsNotAFailure() {
        let stopped = task(status: .failed, phase: CodexSessionPhase.interrupted)
        XCTAssertTrue(stopped.isUserInterruption)
        XCTAssertEqual(stopped.presentedStatus, .completed)

        let broken = task(status: .failed, phase: CodexSessionPhase.responseFailed)
        XCTAssertFalse(broken.isUserInterruption, "a real failure stays one")
        XCTAssertEqual(broken.presentedStatus, .failed)

        let kimi = task(source: "kimi-code", status: .completed, phase: TaskRestPresentation.interruptedPhase)
        XCTAssertTrue(kimi.isUserInterruption)
        XCTAssertEqual(kimi.presentedStatus, .completed)

        XCTAssertFalse(task(status: .running, phase: CodexSessionPhase.interrupted).isUserInterruption,
                       "a new turn is not the old interruption")
        XCTAssertFalse(task(status: .completed).isUserInterruption)
    }

    func testTheIslandShowsAnInterruptionAtRest() {
        let stopped = task(status: .failed, phase: CodexSessionPhase.interrupted)
        let summary = TaskStatusSummary(tasks: [stopped])
        XCTAssertEqual(summary.failed, 0, "no red count")
        XCTAssertEqual(summary.completed, 1)
        XCTAssertNotEqual(IslandEdgeGlow.flashColor(from: .init(running: 1), to: summary), Palette.stateFailed,
                          "no red flash")

        let snapshot = IslandPresentationSnapshot(tasks: [stopped], pendingActionRequests: [], now: start)
        XCTAssertEqual(snapshot.state, .completed, "green light and cursor, not a red !")
        XCTAssertEqual(BarState.derive(from: [stopped], now: start), .completed)

        // A real failure beside it still leads.
        let broken = task("s2", status: .failed, phase: CodexSessionPhase.responseFailed)
        XCTAssertEqual(IslandPresentationSnapshot(tasks: [stopped, broken], pendingActionRequests: [], now: start).state,
                       .failed)
    }

    func testAnInterruptionSinksBelowLiveWorkAtOnce() {
        let now = start.addingTimeInterval(101)
        let stopped = task("stopped", status: .failed, phase: CodexSessionPhase.interrupted, updated: 100)
        let finished = task("finished", status: .completed, updated: 100)
        let working = task("working", status: .running, updated: 50)
        let ordered = TaskPresentationPolicy.ordered([stopped, working, finished], now: now).map(\.id)
        XCTAssertEqual(ordered, ["finished", "working", "stopped"],
                       "a fresh result leads for a moment; the user's own stop is not news")
    }

    func testTheMenuBarHeadlineReadsAnInterruptionAsFinished() {
        let stopped = task(status: .failed, phase: CodexSessionPhase.interrupted)
        XCTAssertEqual(StatusMenuPresentation.headline(tasks: [stopped], now: start, language: .english),
                       "1 session completed", "not \"needs review\"")
        let broken = task("s2", status: .failed, phase: CodexSessionPhase.responseFailed)
        XCTAssertEqual(StatusMenuPresentation.headline(tasks: [stopped, broken], now: start, language: .english),
                       "1 session needs review", "a real failure still leads, counted alone")
    }

    // MARK: - Unread completions

    func testAFinishedTurnIsUnreadUntilOpened() {
        let marks = CompletionReadMarks()
        let done = task(status: .completed)
        marks.note(TaskTransition(task: done, oldStatus: .running))
        XCTAssertTrue(marks.isUnread(done))
        marks.markRead(done.identity)
        XCTAssertFalse(marks.isUnread(done))
    }

    func testTheNextTurnClearsTheMark() {
        let marks = CompletionReadMarks()
        marks.note(TaskTransition(task: task(status: .completed), oldStatus: .running))
        let next = task(status: .running)
        marks.note(TaskTransition(task: next, oldStatus: .completed))
        XCTAssertFalse(marks.isUnread(next))
        let doneAgain = task(status: .completed, updated: 200)
        XCTAssertFalse(marks.isUnread(doneAgain), "cleared, not waiting to resurface")
        marks.note(TaskTransition(task: doneAgain, oldStatus: .running))
        XCTAssertTrue(marks.isUnread(doneAgain), "its next completion is news again")
    }

    func testOldNewsAndInterruptionsAreNotUnread() {
        let marks = CompletionReadMarks()
        let alreadyDone = task(status: .completed)
        marks.note(TaskTransition(task: alreadyDone, oldStatus: nil))
        XCTAssertFalse(marks.isUnread(alreadyDone), "finished before Dev Island saw it")

        let stopped = task("kimi", source: "kimi-code", status: .completed,
                           phase: TaskRestPresentation.interruptedPhase)
        marks.note(TaskTransition(task: stopped, oldStatus: .running))
        XCTAssertFalse(marks.isUnread(stopped), "the user stopped it themselves")

        let failed = task("broken", status: .failed, phase: CodexSessionPhase.responseFailed)
        marks.note(TaskTransition(task: failed, oldStatus: .running))
        XCTAssertFalse(marks.isUnread(failed), "a failure is not an unread finish; it has its own mark")

        let waiting = task("asks", status: .waiting)
        marks.note(TaskTransition(task: waiting, oldStatus: .running))
        XCTAssertFalse(marks.isUnread(waiting))
    }

    func testASessionSeenAfreshLosesAStaleMark() {
        let marks = CompletionReadMarks()
        let done = task(status: .completed)
        marks.note(TaskTransition(task: done, oldStatus: .running))
        XCTAssertTrue(marks.isUnread(done))
        // The store dropped the session and later saw it again, finished.
        marks.note(TaskTransition(task: task(status: .completed, updated: 300), oldStatus: nil))
        XCTAssertFalse(marks.isUnread(done))
    }

    // MARK: - A failure leads, then yields

    /// A failed row stays for up to two hours. It leads the island for a
    /// minute; after that live work leads again, and with no live work the
    /// newest result still rests on the island.
    func testAFailureLeadsForAMinuteThenMakesWayForLiveWork() {
        let failed = task("broken", status: .failed, phase: CodexSessionPhase.responseFailed, updated: 100)
        let working = task("busy", status: .running, updated: 90)
        func primary(_ tasks: [AgentTask], after seconds: TimeInterval) -> String? {
            TaskPresentationPolicy.primaryTask(in: tasks, now: start.addingTimeInterval(100 + seconds))?.id
        }
        XCTAssertEqual(primary([working, failed], after: 5), "broken", "a fresh failure leads")
        XCTAssertEqual(primary([working, failed], after: TaskPresentationPolicy.recentFailureDuration), "broken")
        XCTAssertEqual(primary([working, failed], after: TaskPresentationPolicy.recentFailureDuration + 1), "busy",
                       "then running work is no longer hidden behind it")
        XCTAssertEqual(primary([working, failed], after: 2 * 3_600 - 1), "busy", "for as long as the row stays")
        XCTAssertEqual(primary([failed], after: 3_600), "broken", "with nothing live the failure still rests there")

        let state = BarState.derive(from: [working, failed], now: start.addingTimeInterval(100 + 61))
        XCTAssertEqual(state, .running)
        XCTAssertGreaterThan(TaskPresentationPolicy.recentFailureDuration, TaskPresentationPolicy.recentResultDuration,
                             "a failure leads longer than a finish")
    }

    func testAFailureStillOutranksAFinishWhileBothAreFresh() {
        let failed = task("broken", status: .failed, phase: CodexSessionPhase.responseFailed, updated: 100)
        let done = task("done", status: .completed, updated: 105)
        let waiting = task("asks", status: .waiting, updated: 50)
        let now = start.addingTimeInterval(110)
        XCTAssertEqual(TaskPresentationPolicy.ordered([done, failed], now: now).map(\.id), ["broken", "done"])
        XCTAssertEqual(TaskPresentationPolicy.primaryTask(in: [done, failed, waiting], now: now)?.id, "asks",
                       "what waits on the user still leads everything")
        // Both stale: the newer result rests first.
        let later = start.addingTimeInterval(1_000)
        XCTAssertEqual(TaskPresentationPolicy.ordered([failed, done], now: later).map(\.id), ["done", "broken"])
    }

    func testViewsRefreshWhenAResultStopsLeading() {
        let failed = task("broken", status: .failed, phase: CodexSessionPhase.responseFailed, updated: 100)
        let done = task("done", status: .completed, updated: 120)
        let stopped = task("stopped", status: .failed, phase: CodexSessionPhase.interrupted, updated: 130)
        let now = start.addingTimeInterval(125)
        XCTAssertEqual(TaskPresentationPolicy.nextLeadExpiry(in: [failed, done, stopped], now: now),
                       start.addingTimeInterval(120 + TaskPresentationPolicy.recentResultDuration))
        XCTAssertEqual(TaskPresentationPolicy.nextLeadExpiry(in: [failed, stopped], now: now),
                       start.addingTimeInterval(100 + TaskPresentationPolicy.recentFailureDuration),
                       "the failure's own minute; the user's stop leads nothing")
        XCTAssertNil(TaskPresentationPolicy.nextLeadExpiry(in: [failed, done], now: start.addingTimeInterval(500)))
        XCTAssertEqual(StatusMenuPresentation.nextRefreshDate(tasks: [failed], now: now),
                       start.addingTimeInterval(100 + TaskPresentationPolicy.recentFailureDuration),
                       "the menu bar title follows the same moment")
    }

    // MARK: - The dot a result leaves on the island

    func testALiveFailureIsUnseenUntilItsSessionIsOpenedOrMovesOn() {
        let marks = CompletionReadMarks()
        let failed = task("broken", status: .failed, phase: CodexSessionPhase.responseFailed)
        marks.note(TaskTransition(task: failed, oldStatus: .running))
        XCTAssertTrue(marks.isUnseenFailure(failed))
        XCTAssertEqual(marks.resultMark(in: [failed]), .failed)
        marks.markRead(failed.identity)
        XCTAssertFalse(marks.isUnseenFailure(failed), "opening the session clears it")
        XCTAssertNil(marks.resultMark(in: [failed]))

        marks.note(TaskTransition(task: failed, oldStatus: .running))
        marks.note(TaskTransition(task: task("broken", status: .running), oldStatus: .failed))
        XCTAssertFalse(marks.isUnseenFailure(failed), "its next turn clears it")

        let old = task("old", status: .failed, phase: CodexSessionPhase.responseFailed)
        marks.note(TaskTransition(task: old, oldStatus: nil))
        XCTAssertFalse(marks.isUnseenFailure(old), "failed before Dev Island saw it: not news")

        let stopped = task("stopped", status: .failed, phase: CodexSessionPhase.interrupted)
        marks.note(TaskTransition(task: stopped, oldStatus: .running))
        XCTAssertFalse(marks.isUnseenFailure(stopped), "the user's own stop is not a failure")
    }

    func testARedDotOutranksAGreenOneAndAFinishReplacesAFailure() {
        let marks = CompletionReadMarks()
        let failed = task("broken", status: .failed, phase: CodexSessionPhase.responseFailed)
        let done = task("done", status: .completed)
        marks.note(TaskTransition(task: failed, oldStatus: .running))
        marks.note(TaskTransition(task: done, oldStatus: .running))
        XCTAssertEqual(marks.resultMark(in: [done, failed]), .failed)
        XCTAssertEqual(marks.resultMark(in: [done]), .completed)
        XCTAssertNil(marks.resultMark(in: [task("other", status: .running)]))

        // The failed session ran again and finished: one green mark, no red.
        let recovered = task("broken", status: .completed, updated: 300)
        marks.note(TaskTransition(task: task("broken", status: .running), oldStatus: .failed))
        marks.note(TaskTransition(task: recovered, oldStatus: .running))
        XCTAssertFalse(marks.isUnseenFailure(recovered))
        XCTAssertTrue(marks.isUnread(recovered))
    }

    func testTheDotShowsOnlyForAResultThatNoLongerLeads() {
        XCTAssertEqual(NotchBarView.shownResultMark(.failed, state: .running), .failed)
        XCTAssertEqual(NotchBarView.shownResultMark(.completed, state: .running), .completed)
        XCTAssertEqual(NotchBarView.shownResultMark(.failed, state: .completed), .failed,
                       "a newer finish leads; the failure keeps its dot")
        XCTAssertNil(NotchBarView.shownResultMark(.failed, state: .failed), "the island itself is red")
        XCTAssertNil(NotchBarView.shownResultMark(.completed, state: .completed))
        XCTAssertNil(NotchBarView.shownResultMark(.failed, state: .waiting), "the bell has the place")
        XCTAssertNil(NotchBarView.shownResultMark(nil, state: .running))

        let plain = IslandBarMetrics.trailingWidth(total: 5)
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 5, showsResultDot: true),
                       plain + BarResultDot.diameter + BarAttentionBell.spacing)
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 5, showsBell: true, showsResultDot: true),
                       IslandBarMetrics.trailingWidth(total: 5, showsBell: true), "never both")
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 0, showsResultDot: true), 0)
        XCTAssertEqual(ResultMark.failed.state, .failed)
        XCTAssertEqual(ResultMark.completed.state, .completed)
    }
}
