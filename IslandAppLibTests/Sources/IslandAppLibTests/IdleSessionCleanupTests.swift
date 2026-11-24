import IslandCore
import XCTest
@testable import IslandAppLib

/// A session that still says it is working but has gone silent leaves the
/// island after two hours, as in Vibe Island. It is never a session that
/// waits on the user, and it is back when it reports again.
final class IdleSessionCleanupTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let twoHours: TimeInterval = 7_200

    private func task(_ id: String, _ status: TaskStatus, silentFor seconds: TimeInterval,
                      parent: String? = nil) -> AgentTask {
        var task = AgentTask(id: id, source: "codex", title: id, status: status,
                             createdAt: now.addingTimeInterval(-90_000), updatedAt: now.addingTimeInterval(-seconds),
                             taskURL: "file:///tmp/\(id)")
        task.parentIdentity = parent.map { TaskIdentity(source: "codex", id: $0) }
        return task
    }

    private func shown(_ tasks: [AgentTask]) -> [String] {
        IdleSessionCleanup.visible(tasks, now: now, limit: twoHours).map(\.id)
    }

    func testAWorkingSessionThatWentSilentLeavesTheIsland() {
        XCTAssertEqual(shown([task("fresh", .running, silentFor: 60), task("silent", .running, silentFor: 7_201)]),
                       ["fresh"])
        XCTAssertEqual(shown([task("edge", .running, silentFor: 7_200)]), ["edge"], "not before the time is up")
    }

    func testASessionThatWaitsOrHasEndedIsNeverDroppedForSilence() {
        let tasks = [task("asks", .waiting, silentFor: 80_000), task("done", .completed, silentFor: 7_000),
                     task("failed", .failed, silentFor: 7_000)]
        XCTAssertEqual(shown(tasks), ["asks", "done", "failed"])
    }

    func testAParentIsNotSilentWhileItsSubagentsStillReport() {
        let busy = [task("lead", .running, silentFor: 9_000), task("worker", .running, silentFor: 30, parent: "lead")]
        XCTAssertEqual(shown(busy), ["lead", "worker"])
        let dead = [task("lead", .running, silentFor: 9_000), task("worker", .running, silentFor: 8_000, parent: "lead"),
                    task("other", .running, silentFor: 5)]
        XCTAssertEqual(shown(dead), ["other"], "its subagents go with it")
    }

    func testItComesBackWhenItReportsAgain() {
        XCTAssertEqual(shown([task("a", .running, silentFor: 9_000)]), [])
        XCTAssertEqual(shown([task("a", .running, silentFor: 1)]), ["a"])
    }

    func testTheTimeIsOneOfItsChoicesAndTwoHoursUnlessChosen() throws {
        let suite = "IdleSessionCleanupTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(IdleSessionCleanup.limit(in: defaults), 7_200, "Vibe Island's default")
        XCTAssertEqual(IdleSessionCleanup.choices, [30, 60, 120, 360, 1_440])
        for minutes in IdleSessionCleanup.choices {
            defaults.set(minutes, forKey: IdleSessionCleanup.preferenceKey)
            XCTAssertEqual(IdleSessionCleanup.limit(in: defaults), TimeInterval(minutes * 60))
        }
        defaults.set(7, forKey: IdleSessionCleanup.preferenceKey)
        XCTAssertEqual(IdleSessionCleanup.limit(in: defaults), 7_200)
    }

    func testEveryChoiceHasAPlainName() {
        XCTAssertEqual(IdleSessionCleanup.choices.map { IdleSessionCleanup.label(minutes: $0, language: .english) },
                       ["30 minutes", "1 hour", "2 hours", "6 hours", "1 day"])
        XCTAssertEqual(IdleSessionCleanup.label(minutes: 120, language: .simplifiedChinese), "2 小时")
        XCTAssertEqual(IdleSessionCleanup.label(minutes: 30, language: .simplifiedChinese), "30 分钟")
    }
}
