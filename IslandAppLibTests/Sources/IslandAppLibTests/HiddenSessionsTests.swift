import IslandCore
import XCTest
@testable import IslandAppLib

/// A session can be put away from the island from under the pointer, as
/// Vibe Island's cards can. It comes back when it works again or needs the
/// user, and nothing that waits on the user can be put away.
@MainActor
final class HiddenSessionsTests: XCTestCase {
    private func task(_ id: String, _ status: TaskStatus, parent: TaskIdentity? = nil) -> AgentTask {
        var task = AgentTask(id: id, source: "codex", title: id, status: status,
                             createdAt: .now, updatedAt: .now, taskURL: "file:///tmp/\(id)")
        task.parentIdentity = parent
        return task
    }

    func testAFinishedSessionStaysAwayUntilItWorksAgain() {
        let hidden = HiddenSessions()
        hidden.hide(task("a", .completed))
        XCTAssertTrue(hidden.isHidden(task("a", .completed)))
        XCTAssertTrue(hidden.isHidden(task("a", .failed)), "how it rests does not bring it back")
        XCTAssertFalse(hidden.isHidden(task("a", .running)), "a new turn does")
        XCTAssertFalse(hidden.isHidden(task("b", .completed)), "only the session that was hidden")
    }

    func testASessionHiddenWhileItWorksStaysAwayThroughTheEndOfThatTurn() {
        let hidden = HiddenSessions()
        hidden.hide(task("a", .running))
        XCTAssertTrue(hidden.isHidden(task("a", .running)))
        hidden.reconcile([task("a", .completed)])
        XCTAssertTrue(hidden.isHidden(task("a", .completed)))
        XCTAssertFalse(hidden.isHidden(task("a", .running)), "the next turn brings it back")
        hidden.reconcile([task("a", .running)])
        XCTAssertTrue(hidden.hiddenAt.isEmpty, "and it is forgotten, so the turn after is not hidden again")
        XCTAssertFalse(hidden.isHidden(task("a", .completed)))
    }

    func testNothingThatWaitsOnTheUserIsHidden() {
        let hidden = HiddenSessions()
        hidden.hide(task("a", .waiting))
        XCTAssertTrue(hidden.hiddenAt.isEmpty, "a waiting session cannot be put away")
        XCTAssertFalse(HiddenSessionPolicy.canHide(.waiting))
        for status in [TaskStatus.running, .completed, .failed] { XCTAssertTrue(HiddenSessionPolicy.canHide(status)) }
        hidden.hide(task("a", .running))
        XCTAssertFalse(hidden.isHidden(task("a", .waiting)), "a request brings it back at once")
        hidden.reconcile([task("a", .waiting)])
        XCTAssertTrue(hidden.hiddenAt.isEmpty)
    }

    func testTheIslandShowsEverythingElseAndCountsWhatIsAway() {
        let hidden = HiddenSessions()
        let parent = task("a", .completed)
        let tasks = [parent, task("a-child", .completed, parent: parent.identity), task("b", .running), task("c", .completed)]
        XCTAssertEqual(hidden.visible(tasks).map(\.id), ["a", "a-child", "b", "c"])
        XCTAssertEqual(hidden.hiddenCount(in: tasks), 0)
        XCTAssertEqual(hidden.signature(tasks), [], "nothing hidden costs nothing")
        hidden.hide(parent)
        XCTAssertEqual(hidden.visible(tasks).map(\.id), ["b", "c"], "its subagents go with it")
        XCTAssertEqual(hidden.hiddenCount(in: tasks), 1)
        hidden.hide(tasks[3])
        XCTAssertEqual(hidden.visible(tasks).map(\.id), ["b"])
        XCTAssertEqual(hidden.hiddenCount(in: tasks), 2)
        hidden.showAll()
        XCTAssertEqual(hidden.visible(tasks).count, 4)
        XCTAssertEqual(hidden.hiddenCount(in: tasks), 0)
    }

    func testASessionThatIsGoneIsForgotten() {
        let hidden = HiddenSessions()
        hidden.hide(task("a", .completed))
        hidden.hide(task("b", .completed))
        hidden.reconcile([task("b", .completed)])
        XCTAssertEqual(Array(hidden.hiddenAt.keys), [TaskIdentity(source: "codex", id: "b")])
    }

    func testTheSwitcherGoesThroughTheSessionsTheIslandShows() {
        // One list for the compact island, the panel and the switcher: the
        // switcher's highlight must land on a row the panel has.
        let now = Date()
        func session(_ id: String, _ status: TaskStatus, silentFor seconds: TimeInterval = 10) -> AgentTask {
            AgentTask(id: id, source: "codex", title: id, status: status, createdAt: now.addingTimeInterval(-90_000),
                      updatedAt: now.addingTimeInterval(-seconds), taskURL: "file:///tmp/\(id)")
        }
        let hidden = HiddenSessions()
        let tasks = [session("working", .running), session("put-away", .completed),
                     session("silent", .running, silentFor: 9_000), session("asks", .waiting, silentFor: 9_000)]
        hidden.hide(tasks[1])
        let shown = IslandSessionList.shown(tasks, now: now, idleLimit: 7_200, hidden: hidden)
        XCTAssertEqual(Set(shown.map(\.id)), ["working", "asks"])
        let round = SessionSwitcherCandidates.identities(tasks: shown, requests: [], now: now).map(\.id)
        XCTAssertEqual(Set(round), ["working", "asks"])
        XCTAssertFalse(round.contains("put-away"), "it is brought back from the list's last row, not by the switcher")
        XCTAssertFalse(round.contains("silent"))
    }

    func testTheRowThatBringsThemBackSaysHowMany() {
        XCTAssertEqual(HiddenSessionsPresentation.showTitle(count: 1, language: .english), "Show 1 hidden session")
        XCTAssertEqual(HiddenSessionsPresentation.showTitle(count: 3, language: .english), "Show 3 hidden sessions")
        XCTAssertEqual(HiddenSessionsPresentation.showTitle(count: 3, language: .simplifiedChinese), "显示 3 个已隐藏的会话")
    }
}
