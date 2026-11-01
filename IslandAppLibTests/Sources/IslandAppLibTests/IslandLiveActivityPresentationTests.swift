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
        XCTAssertEqual(live?.status, "Working")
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

    func testBlankTitleDropsOutOfTheContextLine() {
        XCTAssertEqual(
            IslandLiveActivityPresentation.context(
                for: task("a", source: "manus", title: "  ", status: .running), branch: "main"),
            "Manus · main"
        )
    }

    func testAccessibilityLabelJoinsBothLines() {
        let live = IslandLiveActivityPresentation.make(
            task: task("a", source: "claude-code", title: "app", status: .running),
            state: .running, needsYou: false, branch: nil, language: .english
        )
        XCTAssertEqual(live?.accessibilityLabel(language: .english), "Claude Code · app, Working")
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
