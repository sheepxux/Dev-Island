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
        XCTAssertFalse(marks.isUnread(failed), "the dot is for finished work only")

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
}
