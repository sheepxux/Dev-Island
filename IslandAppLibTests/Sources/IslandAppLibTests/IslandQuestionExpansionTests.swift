import IslandCore
import XCTest
@testable import IslandAppLib

/// Vibe Island can keep the island shut for questions while approvals
/// still open it, and can turn click-to-jump off. So can Dev Island.
final class IslandQuestionExpansionTests: XCTestCase {
    private func waiting(phase: String?) -> TaskTransition {
        TaskTransition(task: AgentTask(id: "s", source: "claude-code", title: "t", status: .waiting,
                                       currentPhase: phase, createdAt: .now, updatedAt: .now,
                                       taskURL: "file:///tmp/p"), oldStatus: .running)
    }

    func testAQuestionOpensTheIslandUntilItsSwitchIsOff() {
        let question = waiting(phase: IslandAutomaticExpansionPolicy.inputPhase)
        let approval = waiting(phase: "Needs approval")
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: question, attention: true, completion: true), .attention)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: question, attention: true, completion: true,
                                                             questions: true), .attention)
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(for: question, attention: true, completion: true,
                                                           questions: false))
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: approval, attention: true, completion: true,
                                                             questions: false), .attention,
                       "an approval still opens it")
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: waiting(phase: "Review plan"), attention: true,
                                                             completion: true, questions: false), .attention)
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(for: approval, attention: false, completion: true,
                                                           questions: true), "the switch above it rules both")
    }

    func testACodexQuestionOpensTheIslandAndFollowsTheSwitchForQuestions() {
        // Contract v7.2.81: Codex Desktop's own questions, read from its log.
        let asked = TaskTransition(task: AgentTask(id: "s", source: "codex", title: "t", status: .waiting,
                                                   currentPhase: CodexSessionPhase.questionAsked, createdAt: .now,
                                                   updatedAt: .now, taskURL: "file:///tmp/p",
                                                   waitingMessage: "Which package manager?"),
                                   oldStatus: .running)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: asked, attention: true, completion: true), .attention)
        XCTAssertNil(IslandAutomaticExpansionPolicy.reveal(for: asked, attention: true, completion: true,
                                                           questions: false))
        XCTAssertEqual(CodexSessionMonitoringPresentation.displayPhase(for: asked.task, language: .english),
                       "Question: Which package manager?")
        var untitled = asked.task
        untitled.waitingMessage = nil
        XCTAssertEqual(CodexSessionMonitoringPresentation.displayPhase(for: untitled, language: .english), "Question")
        // It is something the user is asked, so a result does not open over it.
        XCTAssertFalse(IslandAutomaticExpansionPolicy.resultMayOpen(tasks: [asked.task], pendingRequests: 0))
    }

    func testTheSwitchForQuestionsLeavesFailuresAndResultsAlone() {
        func ended(_ status: TaskStatus) -> TaskTransition {
            TaskTransition(task: AgentTask(id: "s", source: "codex", title: "t", status: status,
                                           currentPhase: IslandAutomaticExpansionPolicy.inputPhase,
                                           createdAt: .now, updatedAt: .now, taskURL: "file:///tmp/p"),
                           oldStatus: .running)
        }
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: ended(.failed), attention: true, completion: true,
                                                             questions: false), .failure)
        XCTAssertEqual(IslandAutomaticExpansionPolicy.reveal(for: ended(.completed), attention: true,
                                                             completion: true, questions: false), .result)
    }

    func testARequestCardFollowsTheSameTwoSwitches() {
        typealias Policy = IslandAutomaticExpansionPolicy
        XCTAssertTrue(Policy.opensForRequest(isQuestion: false, attention: true, questions: false))
        XCTAssertTrue(Policy.opensForRequest(isQuestion: true, attention: true, questions: true))
        XCTAssertFalse(Policy.opensForRequest(isQuestion: true, attention: true, questions: false))
        XCTAssertFalse(Policy.opensForRequest(isQuestion: false, attention: false, questions: true))
        XCTAssertFalse(Policy.opensForRequest(isQuestion: true, attention: false, questions: true))
    }

    func testBothSwitchesAreOnUntilTurnedOff() throws {
        let suite = "IslandQuestionExpansionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        TaskNotificationPreferences.registerDefaults(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: TaskNotificationPreferences.autoExpandQuestionsKey))
        XCTAssertTrue(IslandClickJump.isOn(in: defaults))
        defaults.set(false, forKey: IslandClickJump.preferenceKey)
        XCTAssertFalse(IslandClickJump.isOn(in: defaults))
    }

    func testEveryConnectorsQuestionPhaseIsTheOneThePolicyKnows() {
        // The store gives a question request this phase (`markSessionWaiting`),
        // and the connectors' own waits for input use the same words.
        XCTAssertEqual(IslandAutomaticExpansionPolicy.inputPhase, "Needs input")
    }
}
