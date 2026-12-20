import XCTest
@testable import IslandAppLib
import IslandCore

final class PanelClockPresentationTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_700_000_000)

    func testTheTimeCapsuleUsesTheFewestCharacters() {
        let running = makeTask(status: .running, updatedOffset: 10)
        func capsule(_ task: AgentTask, after seconds: TimeInterval) -> String {
            PanelClockPresentation.compactElapsed(for: task, at: origin.addingTimeInterval(seconds))
        }
        XCTAssertEqual(capsule(running, after: 0), "<1m")
        XCTAssertEqual(capsule(running, after: 59), "<1m")
        XCTAssertEqual(capsule(running, after: 60), "1m")
        XCTAssertEqual(capsule(running, after: 59 * 60 + 59), "59m")
        XCTAssertEqual(capsule(running, after: 3_600), "1h")
        XCTAssertEqual(capsule(running, after: 23 * 3_600 + 59), "23h")
        XCTAssertEqual(capsule(running, after: 3 * 86_400 + 5), "3d")
        XCTAssertEqual(capsule(running, after: -30), "<1m", "clock skew never shows a negative span")

        // A finished Claude Code turn keeps its length; a Codex session
        // keeps ageing, as its long label does.
        let finished = AgentTask(id: "c", source: "claude-code", title: "t", status: .completed,
                                 createdAt: origin, updatedAt: origin.addingTimeInterval(300), taskURL: "")
        XCTAssertEqual(capsule(finished, after: 7_200), "5m")
        XCTAssertEqual(capsule(makeTask(status: .completed, updatedOffset: 300), after: 7_200), "2h")
    }

    func testRunningAndWaitingTasksNeedTicksWhileTerminalRowsStayStatic() {
        XCTAssertTrue(PanelClockPresentation.taskNeedsLiveTick(.running))
        XCTAssertTrue(PanelClockPresentation.taskNeedsLiveTick(.waiting))
        XCTAssertFalse(PanelClockPresentation.taskNeedsLiveTick(.completed))
        XCTAssertFalse(PanelClockPresentation.taskNeedsLiveTick(.failed))
    }

    func testLiveDurationUsesNowAndFormatsHourBoundary() {
        let task = makeTask(status: .running, updatedOffset: 10)

        XCTAssertEqual(
            PanelClockPresentation.taskDuration(
                for: task,
                at: origin.addingTimeInterval(3_661)
            ),
            "1:01:01"
        )
    }

    func testTerminalDurationFreezesAtTaskUpdateTime() {
        let task = makeTask(status: .completed, updatedOffset: 125)

        XCTAssertEqual(
            PanelClockPresentation.taskDuration(
                for: task,
                at: origin.addingTimeInterval(9_999)
            ),
            "2:05"
        )
    }

    func testDurationNeverBecomesNegativeForClockSkew() {
        let task = makeTask(status: .waiting, updatedOffset: 0)

        XCTAssertEqual(
            PanelClockPresentation.taskDuration(
                for: task,
                at: origin.addingTimeInterval(-20)
            ),
            "0:00"
        )
    }

    func testCountdownRoundsUpAndClampsAtZero() {
        let expiry = origin.addingTimeInterval(90)

        XCTAssertEqual(
            PanelClockPresentation.requestCountdown(
                expiresAt: expiry,
                at: origin.addingTimeInterval(0.1)
            ),
            "1:30"
        )
        XCTAssertEqual(
            PanelClockPresentation.requestCountdown(
                expiresAt: expiry,
                at: origin.addingTimeInterval(90.1)
            ),
            "0:00"
        )
    }

    func testLongRunningCodexConversationShowsSessionAgeInsteadOfExecutionStopwatch() {
        let task = makeTask(status: .running, updatedOffset: 9 * 86_400)
        let now = origin.addingTimeInterval(9 * 86_400 + 30)
        XCTAssertEqual(PanelClockPresentation.taskTimingLabel(for: task, at: now, language: .english), "Session · 9d")
        XCTAssertEqual(PanelClockPresentation.taskTimingLabel(for: task, at: now, language: .simplifiedChinese), "会话 · 9 天")
        XCTAssertEqual(PanelClockPresentation.taskTimingLabel(for: task, at: origin.addingTimeInterval(-1), language: .english), "Session · 0m")
    }

    private func makeTask(
        status: TaskStatus,
        updatedOffset: TimeInterval
    ) -> AgentTask {
        AgentTask(
            id: UUID().uuidString,
            source: "codex",
            title: "Clock contract",
            status: status,
            createdAt: origin,
            updatedAt: origin.addingTimeInterval(updatedOffset),
            taskURL: "file:///tmp/clock-contract"
        )
    }
}
