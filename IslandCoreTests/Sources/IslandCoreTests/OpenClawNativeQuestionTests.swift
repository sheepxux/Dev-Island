import Foundation
import XCTest
@testable import IslandCore

final class OpenClawNativeQuestionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record() -> [String: Any] {
        ["id": "ask_0123456789abcdef0123456789abcdef", "sessionKey": "agent:main:fixture",
         "runId": "run-fixture", "agentId": "main", "createdAtMs": 1_799_999_999_000,
         "expiresAtMs": 1_800_000_030_000, "status": "pending", "questions": [
            ["questionId": "theme", "header": "Theme", "question": "Choose a theme",
             "options": [["label": "Light", "description": "Bright"], ["label": "Dark"]],
             "isOther": true, "multiSelect": false, "isSecret": false],
         ]]
    }

    private func data(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
    private func request(_ value: [String: Any]? = nil) throws -> OpenClawNativeQuestionRequest {
        try OpenClawQuestionProtocol.get(data(["question": value ?? record()]), now: now)
    }

    func testOrdinaryQuestionKeepsNativeIdentityOptionsAndRevision() throws {
        let request = try request()
        XCTAssertEqual(request.id, "ask_0123456789abcdef0123456789abcdef")
        XCTAssertEqual(request.taskIdentity, TaskIdentity(source: "openclaw", id: "agent:main:fixture"))
        XCTAssertEqual(request.group.sourceItemID, request.id)
        XCTAssertEqual(request.group.requestID, .string(request.id))
        XCTAssertEqual(request.questions[0].options.map(\.value), ["Light", "Dark"])
        XCTAssertTrue(request.questions[0].allowsFreeText)
        XCTAssertEqual(request.revision.count, 64)
        var changed = record()
        changed["runId"] = "different-run"
        XCTAssertNotEqual(try self.request(changed).revision, request.revision)
    }

    func testListIsCompleteBoundedAndRejectsDuplicateNativeIDs() throws {
        XCTAssertEqual(try OpenClawQuestionProtocol.list(data(["questions": [record()]]), now: now).count, 1)
        XCTAssertEqual(try OpenClawQuestionProtocol.list(data(["questions": []]), now: now), [])
        XCTAssertThrowsError(try OpenClawQuestionProtocol.list(data(["questions": [record(), record()]]), now: now))
        XCTAssertThrowsError(try OpenClawQuestionProtocol.list(data(["questions": [], "partial": true]), now: now))
        XCTAssertThrowsError(try OpenClawQuestionProtocol.list(data(["questions": Array(repeating: record(), count: 65)]), now: now))
    }

    func testNeverSilentlyReducesSecretURLOrUnsupportedQuestions() throws {
        let changes: [(String, Any)] = [
            ("isSecret", true), ("secretStore", ["name": "TOKEN", "kind": "secret"]),
            ("url", "https://example.com"), ("unknownField", true), ("multiSelect", 1),
            ("options", [["label": "Same"], ["label": "Same"]]),
            ("questionId", "not-valid"), ("header", "More than twelve"),
        ]
        for (key, value) in changes {
            var record = record(), questions = record["questions"] as! [[String: Any]]
            questions[0][key] = value
            record["questions"] = questions
            let unsupported = try request(record)
            XCTAssertEqual(unsupported.unsupportedReason, "native-only-question", key)
            XCTAssertTrue(unsupported.questions.isEmpty, key)
            XCTAssertNotNil(unsupported.group.unsupportedReason, key)
        }
    }

    func testNativeOnlyQuestionDoesNotHideOrdinaryQuestions() throws {
        var nativeOnly = record(), questions = nativeOnly["questions"] as! [[String: Any]]
        nativeOnly["id"] = "ask_native_only"
        questions[0]["isSecret"] = true
        nativeOnly["questions"] = questions
        let entries = try OpenClawQuestionProtocol.list(data(["questions": [nativeOnly, record()]]), now: now)
        XCTAssertEqual(entries.count, 2)
        XCTAssertNotNil(entries[0].unsupportedReason)
        XCTAssertNil(entries[1].unsupportedReason)
        XCTAssertEqual(entries[1].questions.count, 1)
        XCTAssertThrowsError(try OpenClawQuestionProtocol.answers([:], for: entries[0]))
    }

    func testMalformedAndTerminalRecordsCannotBeSubmitted() throws {
        let changes: [(String, Any)] = [
            ("status", "answered"), ("status", "unknown"), ("id", " short "),
            ("createdAtMs", true), ("expiresAtMs", 1_800_000_000_000),
            ("expiresAtMs", 1_800_000_030_000.5), ("sessionKey", NSNull()),
            ("questions", []), ("answers", ["answers": ["theme": ["Light"]]]),
        ]
        for (key, value) in changes {
            var record = record(); record[key] = value
            XCTAssertThrowsError(try request(record), key)
        }
        XCTAssertThrowsError(try OpenClawQuestionProtocol.object(Data(#"{"questions":[],"questions":[]}"#.utf8)))
    }

    func testAnswersMatchQuestionIDsAndNativeOptionLabels() throws {
        let request = try request()
        XCTAssertEqual(try OpenClawQuestionProtocol.answers(["theme": [" Light "]], for: request), ["theme": ["Light"]])
        XCTAssertEqual(try OpenClawQuestionProtocol.answers(["theme": [" custom "]], for: request), ["theme": ["custom"]])
        for answers in [[String: [String]](), ["other": ["Light"]], ["theme": []], ["theme": [" "]], ["theme": ["Light", "Dark"]]] {
            XCTAssertThrowsError(try OpenClawQuestionProtocol.answers(answers, for: request))
        }
        var record = record(), questions = record["questions"] as! [[String: Any]]
        questions[0]["isOther"] = false; questions[0]["multiSelect"] = true; record["questions"] = questions
        let multi = try self.request(record)
        XCTAssertEqual(try OpenClawQuestionProtocol.answers(["theme": ["Light", "Dark"]], for: multi), ["theme": ["Light", "Dark"]])
        XCTAssertThrowsError(try OpenClawQuestionProtocol.answers(["theme": ["custom"]], for: multi))
        XCTAssertThrowsError(try OpenClawQuestionProtocol.answers(["theme": ["Light", " Light "]], for: multi))
    }

    func testConfirmationRequiresOwnResolutionIDAndCompleteCanonicalAnswers() throws {
        let id = UUID(), answers = ["theme": ["Light"]]
        let good: [String: Any] = ["status": "answered", "resolutionId": id.uuidString, "answers": ["answers": answers]]
        XCTAssertTrue(OpenClawQuestionProtocol.confirms(try data(good), resolutionID: id, answers: answers))
        for (key, value) in [("status", "pending" as Any), ("resolutionId", UUID().uuidString), ("answers", ["answers": ["theme": ["Dark"]]])] {
            var changed = good; changed[key] = value
            XCTAssertFalse(OpenClawQuestionProtocol.confirms(try data(changed), resolutionID: id, answers: answers))
        }
        var missing = good; missing.removeValue(forKey: "resolutionId")
        XCTAssertFalse(OpenClawQuestionProtocol.confirms(try data(missing), resolutionID: id, answers: answers))
    }
}
