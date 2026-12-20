import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

final class IslandLiveActivityPresentationTests: XCTestCase {
    func testNothingLiveLeavesTheBarPlain() {
        XCTAssertNil(IslandLiveActivityPresentation.make(task: nil, state: .idle, needsYou: false, branch: nil))
    }

    func testRunningSessionReadsAgentProjectBranchAndWorking() {
        let live = IslandLiveActivityPresentation.make(
            task: task("a", source: "claude-code", title: "dev-island", status: .running),
            state: .running,
            needsYou: false,
            branch: "design/apple-native",
            language: .english
        )

        XCTAssertEqual(live?.context, "Claude Code · dev-island · design/apple-native")
        XCTAssertEqual(live?.status, "Thinking")
        XCTAssertEqual(live?.state, .running)
    }

    func testConnectorPhaseOutranksTheStateWord() {
        let live = IslandLiveActivityPresentation.make(
            task: task("a", source: "claude-code", title: "app", status: .waiting, phase: "Review plan"),
            state: .waiting,
            needsYou: false,
            branch: nil,
            language: .english
        )

        XCTAssertEqual(live?.context, "Claude Code · app")
        XCTAssertEqual(live?.status, "Review plan")
    }

    func testPendingRequestAsksInsteadOfReporting() {
        let live = IslandLiveActivityPresentation.make(
            task: task("a", source: "codex", title: "app", status: .running),
            state: .waiting,
            needsYou: true,
            branch: nil,
            language: .english
        )

        XCTAssertEqual(live?.status, "Needs you")
        XCTAssertEqual(live?.state, .waiting)
    }

    func testRequestWithoutASessionShowsTheStatusLineAlone() {
        let live = IslandLiveActivityPresentation.make(task: nil, state: .waiting, needsYou: true, branch: nil,
                                                       language: .english)

        XCTAssertNil(live?.context)
        XCTAssertEqual(live?.status, "Needs you")
        XCTAssertEqual(live?.accessibilityLabel(language: .english), "Needs you")
    }

    func testFinishedSessionsReadDoneOrFailedAndCodexKeepsItsResponseWording() {
        XCTAssertEqual(
            IslandLiveActivityPresentation.status(
                for: task("a", source: "cursor", title: "app", status: .completed), needsYou: false, language: .english),
            "Done"
        )
        XCTAssertEqual(
            IslandLiveActivityPresentation.status(
                for: task("a", source: "cursor", title: "app", status: .failed), needsYou: false, language: .english),
            "Failed"
        )
        XCTAssertEqual(
            IslandLiveActivityPresentation.status(
                for: task("a", source: "codex", title: "app", status: .completed), needsYou: false, language: .english),
            "Response finished"
        )
    }

    func testToolCallInFlightTakesTheContextLineWhileWorking() throws {
        var working = task("a", source: "claude-code", title: "dev-island", status: .running)
        working.currentActivity = try XCTUnwrap(
            AgentToolActivity(tool: "Read", subject: "sidebar.tsx", detail: "741 lines", stage: .finished)
        )

        let live = IslandLiveActivityPresentation.make(
            task: working, state: .running, needsYou: false, branch: "main", language: .english
        )
        XCTAssertEqual(live?.context, "Read sidebar.tsx · 741 lines")
        XCTAssertEqual(live?.status, "Thinking")
    }

    func testTheCentreShowsTheToolCallWhileTheSessionWorks() throws {
        var working = task("a", source: "claude-code", title: "dev-island", status: .running)
        working.currentActivity = try XCTUnwrap(
            AgentToolActivity(tool: "Bash", subject: "npm test", detail: "3 failed", stage: .finished)
        )
        let live = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: working, state: .running, needsYou: false, branch: nil, language: .english))
        XCTAssertEqual(live.centerLine, "Bash npm test", "the call itself, without its result, as Vibe Island shows it")
        XCTAssertTrue(live.centerIsToolCall)

        let thinking = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: task("b", source: "claude-code", title: "dev-island", status: .running),
            state: .running, needsYou: false, branch: nil, language: .english))
        XCTAssertEqual(thinking.centerLine, "Thinking", "no call in flight: the status")
        XCTAssertFalse(thinking.centerIsToolCall)

        let asking = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: working, state: .waiting, needsYou: true, branch: nil, language: .english))
        XCTAssertEqual(asking.centerLine, asking.status, "a pending request outranks the last call")
        XCTAssertFalse(asking.centerIsToolCall)

        var done = working
        done.status = .completed
        let finished = try XCTUnwrap(IslandLiveActivityPresentation.make(
            task: done, state: .completed, needsYou: false, branch: nil, language: .english))
        XCTAssertFalse(finished.centerIsToolCall, "a finished session's last call is history")
    }

    func testPendingRequestAndFinishedSessionsShowWhereNotTheLastTool() throws {
        let activity = try XCTUnwrap(AgentToolActivity(tool: "Bash", subject: "rm -rf build", stage: .started))

        var asking = task("a", source: "claude-code", title: "dev-island", status: .running)
        asking.currentActivity = activity
        XCTAssertEqual(
            IslandLiveActivityPresentation.context(for: asking, needsYou: true, branch: "main"),
            "Claude Code · dev-island · main"
        )

        var finished = task("b", source: "claude-code", title: "dev-island", status: .completed)
        finished.currentActivity = activity
        XCTAssertEqual(
            IslandLiveActivityPresentation.context(for: finished, branch: nil),
            "Claude Code · dev-island"
        )
    }

    func testBandLinePrefersTheToolCallThenThePhaseThenTheProject() throws {
        var working = task("a", source: "claude-code", title: "dev-island", status: .running)
        XCTAssertEqual(IslandLiveActivityPresentation.bandLine(for: working, needsYou: false, language: .english),
                       "dev-island")

        working.currentActivity = try XCTUnwrap(
            AgentToolActivity(tool: "Read", subject: "sidebar.tsx", detail: "741 lines", stage: .finished)
        )
        XCTAssertEqual(IslandLiveActivityPresentation.bandLine(for: working, needsYou: false, language: .english),
                       "Read sidebar.tsx · 741 lines")

        let reviewing = task("b", source: "claude-code", title: "dev-island", status: .waiting, phase: "Review plan")
        XCTAssertEqual(IslandLiveActivityPresentation.bandLine(for: reviewing, needsYou: false, language: .english),
                       "Review plan")
        XCTAssertEqual(IslandLiveActivityPresentation.bandLine(for: reviewing, needsYou: true, language: .english),
                       "Needs you")
        XCTAssertEqual(IslandLiveActivityPresentation.bandLine(for: nil, needsYou: true, language: .english),
                       "Needs you")
        XCTAssertEqual(
            IslandLiveActivityPresentation.bandLine(for: reviewing, needsYou: true, pendingCount: 3, language: .english),
            "3 pending items",
            "with no trailing capsule in the live band, the count rides in the line"
        )
    }

    func testTintFollowsTheKindOfWorkOnlyWhileWorking() throws {
        XCTAssertEqual(IslandLiveTint(toolName: "Read"), .reading)
        XCTAssertEqual(IslandLiveTint(toolName: "grep"), .reading)
        XCTAssertEqual(IslandLiveTint(toolName: "Edit"), .making)
        XCTAssertEqual(IslandLiveTint(toolName: "Bash"), .running)
        XCTAssertEqual(IslandLiveTint(toolName: "github: search"), .thinking)
        XCTAssertEqual(IslandLiveTint(toolName: "Search"), .reading, "Codex's own search step")
        XCTAssertEqual(IslandLiveTint(toolName: "List"), .reading, "Codex's own listing step")

        var working = task("a", source: "claude-code", title: "app", status: .running)
        XCTAssertEqual(IslandLiveActivityPresentation.tint(for: working, needsYou: false), .thinking)
        working.currentActivity = try XCTUnwrap(AgentToolActivity(tool: "Edit", subject: "a.swift", stage: .started))
        XCTAssertEqual(IslandLiveActivityPresentation.tint(for: working, needsYou: false), .making)
        XCTAssertEqual(IslandLiveActivityPresentation.tint(for: working, needsYou: true), .thinking,
                       "a pending request shows the waiting state's own wave, not the tool's")
        XCTAssertEqual(IslandLiveActivityPresentation.tint(for: nil, needsYou: false), .thinking)
    }

    func testBandLineFallsBackToTheStateWordForANamelessSession() {
        let nameless = task("a", source: "cursor", title: " ", status: .completed)
        XCTAssertEqual(IslandLiveActivityPresentation.bandLine(for: nameless, needsYou: false, language: .english),
                       "Done")
    }

    func testBlankTitleDropsOutOfTheContextLine() {
        XCTAssertEqual(
            IslandLiveActivityPresentation.context(
                for: task("a", source: "manus", title: "  ", status: .running), branch: "main"),
            "Manus · main"
        )
    }

    func testTheCentreUsesAShortWordForACodexTurnThatEnded() throws {
        // "Response finished" does not fit in the compact island's centre;
        // the card keeps the full words.
        func live(_ status: TaskStatus, phase: String? = nil, source: String = "codex") throws -> IslandLiveActivityPresentation {
            let task = AgentTask(id: "a", source: source, title: "app", status: status, currentPhase: phase,
                                 createdAt: .now, updatedAt: .now, taskURL: "file:///tmp/app")
            return try XCTUnwrap(IslandLiveActivityPresentation.make(
                task: task, state: BarState.derive(fromPrimaryStatus: status), needsYou: false, branch: nil,
                language: .english))
        }
        let done = try live(.completed)
        XCTAssertEqual(done.centerLine, "Done")
        XCTAssertEqual(done.status, "Response finished", "the full words stay on the status line")
        XCTAssertFalse(done.centerIsToolCall)
        XCTAssertEqual(try live(.failed, phase: CodexSessionPhase.responseFailed).centerLine, "Failed")
        XCTAssertEqual(try live(.failed, phase: CodexSessionPhase.interrupted).centerLine, "Stopped")
        XCTAssertEqual(try live(.running).centerLine, "Thinking")
        // Every word the centre can say by itself is short enough to fit.
        for word in ["Done", "Failed", "Stopped", "Thinking", "Compacting", "Needs you"] {
            XCTAssertLessThanOrEqual(word.count, 10, word)
        }
    }

    func testAccessibilityLabelJoinsBothLines() {
        let live = IslandLiveActivityPresentation.make(
            task: task("a", source: "claude-code", title: "app", status: .running),
            state: .running, needsYou: false, branch: nil, language: .english
        )
        XCTAssertEqual(live?.accessibilityLabel(language: .english), "Claude Code · app, Thinking")
    }

    private func task(_ id: String, source: String, title: String, status: TaskStatus,
                      phase: String? = nil) -> AgentTask {
        AgentTask(
            id: id,
            source: source,
            title: title,
            status: status,
            currentPhase: phase,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            taskURL: ""
        )
    }
}
