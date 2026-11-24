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
