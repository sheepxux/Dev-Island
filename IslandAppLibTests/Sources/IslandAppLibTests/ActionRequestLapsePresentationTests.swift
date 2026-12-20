import Foundation
import XCTest
@testable import IslandAppLib
import IslandCore

/// What a request that left without an answer says (contract v7.2.86).
final class ActionRequestLapsePresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func lapse(_ reason: AgentActionRequestLapse.Reason, source: String = "claude-code",
                       session: String = "a", detail: String? = "npm test", after seconds: TimeInterval = 0)
        -> AgentActionRequestLapse {
        AgentActionRequestLapse(
            request: AgentActionRequest(source: source, sessionId: session, kind: .permission,
                                        title: "Approve Bash", message: "Run a command", detail: detail),
            reason: reason, endedAt: start.addingTimeInterval(seconds))
    }

    func testOneTimedOutRequestSaysWhereToAnswerAndNamesTheCommand() throws {
        let group = try XCTUnwrap(ActionRequestLapsePresentation.groups([lapse(.timedOut)]).first)
        XCTAssertEqual(ActionRequestLapsePresentation.title(group, language: .english), "Request timed out")
        XCTAssertEqual(ActionRequestLapsePresentation.detail(group, language: .english), "Answer it in Claude Code")
        XCTAssertEqual(ActionRequestLapsePresentation.requestLine(group), "Bash: npm test")
        XCTAssertEqual(ActionRequestLapsePresentation.title(group, language: .simplifiedChinese), "请求已超时")
        XCTAssertEqual(ActionRequestLapsePresentation.detail(group, language: .simplifiedChinese),
                       "请到 Claude Code 里回答")
    }

    func testEachEndingNamesItsReason() throws {
        func words(_ reason: AgentActionRequestLapse.Reason) throws -> (String, String) {
            let group = try XCTUnwrap(ActionRequestLapsePresentation.groups([lapse(reason, source: "codex")]).first)
            return (ActionRequestLapsePresentation.title(group, language: .english),
                    ActionRequestLapsePresentation.detail(group, language: .english))
        }
        XCTAssertEqual(try words(.turnStopped).1, "Codex stopped before you answered")
        XCTAssertEqual(try words(.turnFailed).1, "Codex hit an error before you answered")
        XCTAssertEqual(try words(.sessionEnded).1, "The session ended before you answered")
        for reason in [AgentActionRequestLapse.Reason.turnStopped, .turnFailed, .sessionEnded] {
            XCTAssertEqual(try words(reason).0, "Request closed")
        }
    }

    func testNothingSaysTheRequestWasAllowedOrDenied() throws {
        let reasons: [AgentActionRequestLapse.Reason] = [.timedOut, .turnStopped, .turnFailed, .sessionEnded]
        for reason in reasons {
            for count in [1, 3] {
                let lapses = (0..<count).map { lapse(reason, session: "s\($0)", after: Double($0) * 0.1) }
                let group = try XCTUnwrap(ActionRequestLapsePresentation.groups(lapses).first)
                for language in [DevIslandLanguage.english, .simplifiedChinese] {
                    let text = ActionRequestLapsePresentation.accessibilityLabel(group, language: language).lowercased()
                    for word in ["allow", "approved", "denied", "deny", "rejected", "允许", "批准", "拒绝"] {
                        XCTAssertFalse(text.contains(word), "\(reason) \(count) \(language): \(text)")
                    }
                }
            }
        }
    }

    func testRequestsCutOffTogetherShareOneReceipt() {
        let together = [lapse(.sessionEnded, session: "a"), lapse(.sessionEnded, session: "b", after: 1.5),
                        lapse(.sessionEnded, session: "c", after: 3)]
        let groups = ActionRequestLapsePresentation.groups(together)
        XCTAssertEqual(groups.map { $0.lapses.count }, [3], "each within two seconds of the one before")
        XCTAssertEqual(groups[0].taskIdentity.id, "c", "Go to session goes to the latest")
        XCTAssertEqual(ActionRequestLapsePresentation.title(groups[0], language: .english), "3 requests closed")
        XCTAssertEqual(ActionRequestLapsePresentation.detail(groups[0], language: .english),
                       "The sessions ended before you answered")
        XCTAssertNil(ActionRequestLapsePresentation.requestLine(groups[0]), "a merged receipt names no command")

        let apart = [lapse(.timedOut, session: "a"), lapse(.timedOut, session: "b", after: 10),
                     lapse(.sessionEnded, session: "c", after: 10.5)]
        XCTAssertEqual(ActionRequestLapsePresentation.groups(apart).map { $0.lapses.count }, [1, 1, 1],
                       "far apart, or for different reasons, they stay separate")
    }

    func testTimedOutRequestsFromTwoAgentsPointToTheirSessions() throws {
        let group = try XCTUnwrap(ActionRequestLapsePresentation.groups([
            lapse(.timedOut, source: "claude-code", session: "a"),
            lapse(.timedOut, source: "codex", session: "b", after: 0.5),
        ]).first)
        XCTAssertEqual(ActionRequestLapsePresentation.title(group, language: .english), "2 requests timed out")
        XCTAssertEqual(ActionRequestLapsePresentation.detail(group, language: .english),
                       "Answer them in their sessions")
    }

    func testASecretInTheCommandIsMasked() throws {
        let group = try XCTUnwrap(ActionRequestLapsePresentation.groups([
            lapse(.timedOut, detail: "curl -H 'Authorization: Bearer sk-ant-abcdefghijklmnopqrstuvwxyz0123456789'"),
        ]).first)
        let line = try XCTUnwrap(ActionRequestLapsePresentation.requestLine(group))
        XCTAssertFalse(line.contains("abcdefghijklmnopqrstuvwxyz0123456789"), line)
    }
}
