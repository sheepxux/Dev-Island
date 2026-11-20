import Foundation
import XCTest
@testable import IslandCore

final class CodexNativeQuestionTests: XCTestCase {
    func testBlockingFingerprintBindsFieldsOutsideDisplayedQuestionAndDuplicateIDsFailClosed() throws {
        let request = blockingRequest()
        var changed = try XCTUnwrap(request.objectValue)
        changed["_meta"] = .object(["revision": .integer(2)])
        let original = parse(state(requests: [request]))
        let updated = parse(state(requests: [.object(changed)]))
        XCTAssertNotNil(original.groups.first?.requestFingerprint)
        XCTAssertNotEqual(original.groups.first?.requestFingerprint, updated.groups.first?.requestFingerprint)
        XCTAssertEqual(original.groups.first?.questions, updated.groups.first?.questions)
        XCTAssertFalse(parse(state(requests: [request, request])).authoritative)
    }
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testJSONPreservesNumericAndStringRequestIDsAndBoolean() throws {
        let raw = Data(#"{"a":12,"b":"12","c":true,"d":null,"e":1.5}"#.utf8)
        let decoded = try JSONDecoder().decode(CodexIPCValue.self, from: raw)
        XCTAssertEqual(decoded["a"], .integer(12))
        XCTAssertEqual(decoded["b"], .string("12"))
        XCTAssertEqual(decoded["c"], .bool(true))
        XCTAssertEqual(decoded["d"], .null)
        XCTAssertEqual(decoded["e"], .number(1.5))
        XCTAssertEqual(try JSONDecoder().decode(CodexIPCValue.self, from: JSONEncoder().encode(decoded)), decoded)
        XCTAssertThrowsError(try JSONEncoder().encode(CodexIPCValue.number(.infinity)))
    }

    func testCanonicalHistoryUsesEntriesValueOrderAndIgnoresEmptyLegacyTurns() {
        let result = parse(canonical([
            ("z-first", turn(id: "old", status: "completed", items: [])),
            ("a-last", turn(id: "current", items: [asyncItem()]))
        ]))
        XCTAssertTrue(result.authoritative)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.currentTurnID, "current")
        XCTAssertTrue(result.currentTurnIsRunning)
        XCTAssertEqual(result.groups[0].questions[0].id, #"["request_user_input_async","item/原生",0]"#)
        XCTAssertEqual(result.groups[0].questions[0].options.map(\.value), ["选项, A", "B\n保留换行"])
    }

    func testDurableOrAeonThreadsShowAsyncQuestionsButAnswerOnlyInCodex() throws {
        let conversation = UUID().uuidString
        func request(_ raw: [String: CodexIPCValue]) -> (CodexNativeQuestionGroup, CodexQuestionWireRequest?) {
            let group = CodexNativeQuestionParser.parse(conversationState: .object(raw), hostID: "local",
                conversationID: conversation, revision: 4, binding: binding).groups[0]
            let submission = CodexQuestionSubmission(id: UUID(), group: group, binding: binding, revision: 4,
                answers: group.questions.map { CodexQuestionAnswer(questionID: $0.id, question: $0.prompt, values: ["选项, A"]) })
            return (group, CodexQuestionWireRequest.make(submission, cwd: "/project"))
        }
        // An ordinary local thread can be answered from the island.
        var ordinary = try XCTUnwrap(state(items: [asyncItem()]).objectValue)
        ordinary["mode"] = .string("default")
        ordinary["threadStartKind"] = .string("default")
        let (plain, plainRequest) = request(ordinary)
        XCTAssertNil(plain.unsupportedReason)
        XCTAssertNotNil(plainRequest)

        for (key, value) in [("mode", "durable"), ("threadStartKind", "aeon"), ("threadSource", "aeon")] {
            var raw = try XCTUnwrap(state(items: [asyncItem()]).objectValue)
            raw[key] = .string(value)
            let (group, wire) = request(raw)
            XCTAssertEqual(group.unsupportedReason, "native-only-thread", key)
            XCTAssertEqual(group.questions.map(\.prompt), ["Question"], "the question stays readable: \(key)")
            XCTAssertNil(wire, "nothing is sent: \(key)")
        }
    }

    func testAnAcknowledgedSteerAnswersAsNativeCountsIt() throws {
        let envelope = try replyText()
        var acknowledged = try XCTUnwrap(message(type: "steeringUserMessage", text: envelope, status: "pending").objectValue)
        acknowledged["steerAcknowledged"] = .bool(true)
        let answered = parse(state(items: [asyncItem(), .object(acknowledged)]))
        XCTAssertEqual(answered.answeredQuestionIDs.count, 1)
        // Neither accepted nor acknowledged: not an answer.
        acknowledged["steerAcknowledged"] = .bool(false)
        XCTAssertTrue(parse(state(items: [asyncItem(), .object(acknowledged)])).answeredQuestionIDs.isEmpty)
        acknowledged["steerAcknowledged"] = .string("true")
        XCTAssertTrue(parse(state(items: [asyncItem(), .object(acknowledged)])).answeredQuestionIDs.isEmpty)
    }

    func testMissingLatestBoundaryDoesNotClaimCurrentTurn() {
        let result = parse(canonical([("key", turn(items: [asyncItem()]))], exhausted: false))
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertNil(result.currentTurnID)
        XCTAssertFalse(result.currentTurnIsRunning)
    }

    func testUnknownHistoryCannotFallBackToStaleLegacyTurns() {
        let result = parse(.object([
            "turnHistory": .object(["kind": .string("future")]),
            "turns": .array([turn(items: [asyncItem()])]), "requests": .array([])
        ]))
        XCTAssertFalse(result.authoritative)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testSameQuestionTextGetsIndependentNativeIdentity() {
        let result = parse(canonical([("key", turn(items: [asyncItem(questions: [question(), question()])]))]))
        XCTAssertEqual(result.groups[0].questions.count, 2)
        XCTAssertNotEqual(result.groups[0].questions[0].id, result.groups[0].questions[1].id)
    }

    func testPlainTextQuestionsAcceptMissingOrNullOptionsAsNativeDoes() {
        for raw in [CodexIPCValue.object(["title": .string("Text only")]),
                    .object(["title": .string("Text only"), "options": .null])] {
            let result = parse(state(items: [asyncItem(questions: [raw])]))
            XCTAssertNil(result.groups[0].unsupportedReason)
            XCTAssertTrue(result.groups[0].questions[0].options.isEmpty)
            XCTAssertTrue(result.groups[0].questions[0].allowsFreeText)
        }
    }

    func testUnknownQuestionShapeRejectsWholeGroupWithoutTruncation() {
        let unknown: CodexIPCValue = .object(["title": .string("Question"), "options": .array([]), "multiSelect": .bool(true)])
        for questions in [[question(), unknown], Array(repeating: question(), count: 33)] {
            let result = parse(canonical([("key", turn(items: [asyncItem(questions: questions)]))]))
            XCTAssertEqual(result.groups.count, 1)
            XCTAssertNotNil(result.groups[0].unsupportedReason)
            XCTAssertTrue(result.groups[0].questions.isEmpty)
        }
        let tooManyOptions = question(options: Array(repeating: .string("option"), count: 33))
        let result = parse(canonical([("key", turn(items: [asyncItem(questions: [tooManyOptions])]))]))
        XCTAssertTrue(result.groups[0].questions.isEmpty)
        XCTAssertNotNil(result.groups[0].unsupportedReason)
    }

    func testOversizedUTF8AndDuplicateOptionsFallBackToNative() {
        for raw in [question(title: String(repeating: "界", count: 6_000)), question(options: [.string("A"), .string("A")])] {
            let result = parse(canonical([("key", turn(items: [asyncItem(questions: [raw])]))]))
            XCTAssertNotNil(result.groups[0].unsupportedReason)
        }
    }

    func testTypedBlockingRequestAndQuestionSchema() {
        let numeric = parse(state(requests: [blockingRequest(id: .integer(42))]))
        let text = parse(state(requests: [blockingRequest(id: .string("42"))]))
        XCTAssertEqual(numeric.groups[0].requestID, .integer(42))
        XCTAssertEqual(text.groups[0].requestID, .string("42"))
        XCTAssertNotEqual(numeric.groups[0].id, text.groups[0].id)
        XCTAssertEqual(numeric.groups[0].questions[0].id, "native-q")
        XCTAssertFalse(numeric.groups[0].questions[0].allowsMultipleSelection)
        XCTAssertTrue(numeric.groups[0].questions[0].allowsFreeText)
        XCTAssertNil(numeric.groups[0].unsupportedReason)
    }

    func testSecretAndUnknownMultiSelectBlockingQuestionsRemainNativeOnly() {
        for extra in [["isSecret": CodexIPCValue.bool(true)], ["multiSelect": CodexIPCValue.bool(true)]] {
            var raw = blockingQuestion().objectValue!
            raw.merge(extra, uniquingKeysWith: { _, new in new })
            let result = parse(state(requests: [blockingRequest(questions: [.object(raw)])]))
            XCTAssertNotNil(result.groups[0].unsupportedReason)
            XCTAssertTrue(result.groups[0].questions.isEmpty)
        }
    }

    func testOnlyNativeAcceptedEnvelopeInOriginalTurnResolvesQuestion() throws {
        let envelope = try replyText()
        for item in [
            message(type: "steeringUserMessage", text: envelope, status: "pending"),
            message(type: "steeringUserMessage", text: envelope, status: "accepted", targetTurnID: "other"),
            message(type: "userMessage", text: "选项, A"),
            message(type: "userMessage", text: envelope, extraContent: true)
        ] {
            XCTAssertTrue(parse(state(items: [asyncItem(), item])).answeredQuestionIDs.isEmpty)
        }
        let accepted = message(type: "steeringUserMessage", text: envelope, status: "accepted")
        let echo = message(type: "userMessage", text: envelope)
        let result = parse(state(items: [asyncItem(), accepted, echo]))
        XCTAssertEqual(result.answeredQuestionIDs, [CodexNativeQuestionParser.asynchronousQuestionID(sourceItemID: "item/原生", questionIndex: 0)])
    }

    func testWrongPromptAndMalformedEnvelopeDoNotResolveQuestion() throws {
        for text in [try replyText(prompt: "Different question"), "<send_user_message_question_reply>{}</send_user_message_question_reply>"] {
            let result = parse(state(items: [asyncItem(), message(type: "userMessage", text: text)]))
            XCTAssertTrue(result.answeredQuestionIDs.isEmpty)
        }
    }

    func testNativeComposerReplyAfterContextResolvesQuestion() throws {
        let envelope = try replyText()
        for type in ["userMessage", "steeringUserMessage"] {
            for parts in [["Editor context\n## My request:\n" + envelope],
                          ["Editor context\n## My request:", envelope]] {
                let result = parse(state(items: [asyncItem(), message(type: type, parts: parts)]))
                XCTAssertEqual(result.answeredQuestionIDs,
                    [CodexNativeQuestionParser.asynchronousQuestionID(sourceItemID: "item/原生", questionIndex: 0)])
            }
        }
    }

    func testNativeComposerUsesLastRequestBoundaryWithoutReadingQuotedReplies() throws {
        let envelope = try replyText()
        let earlier = "Quoted context\n## My request:\n" + envelope
        let answered = parse(state(items: [asyncItem(), message(type: "userMessage", parts: [
            earlier + "\n## My request:\n" + envelope
        ])]))
        XCTAssertEqual(answered.answeredQuestionIDs.count, 1)
        for text in [earlier + "\n## My request:\nContinue working",
                     "Editor context\n## My request: " + envelope,
                     "Editor context\n## My request:\n" + envelope + "\nMore text"] {
            XCTAssertTrue(parse(state(items: [asyncItem(), message(type: "userMessage", parts: [text])]))
                .answeredQuestionIDs.isEmpty)
        }
    }

    func testContextualReplyStillRequiresAcceptedStateOriginalTurnAndQuestion() throws {
        let prefix = "Editor context\n## My request:\n"
        for item in [
            message(type: "steeringUserMessage", parts: [prefix + (try replyText())], status: "pending"),
            message(type: "steeringUserMessage", parts: [prefix + (try replyText())], targetTurnID: "other"),
            message(type: "userMessage", parts: [prefix + (try replyText(prompt: "Different question"))])
        ] {
            XCTAssertTrue(parse(state(items: [asyncItem(), item])).answeredQuestionIDs.isEmpty)
        }
    }

    func testComposerReplyWithNonTextOrMalformedPartRemainsUnconfirmed() throws {
        let envelope = try replyText()
        for extra in [CodexIPCValue.object(["type": .string("image"), "url": .string("fixture")]),
                      .object(["type": .string("text"), "text": .null]),
                      .object(["type": .string("future"), "text": .string("context")])] {
            var item = try XCTUnwrap(message(type: "userMessage", parts: [envelope]).objectValue)
            item["content"] = .array([extra, .object(["type": .string("text"), "text": .string(envelope)])])
            XCTAssertTrue(parse(state(items: [asyncItem(), .object(item)])).answeredQuestionIDs.isEmpty)
        }
    }

    func testComposerReplyBoundsWholeInputBeforeDiscardingContext() throws {
        let envelope = try replyText()
        for parts in [[String(repeating: "界", count: 350_000) + "\n## My request:\n" + envelope],
                      Array(repeating: "", count: 128) + [envelope]] {
            XCTAssertTrue(parse(state(items: [asyncItem(), message(type: "userMessage", parts: parts)]))
                .answeredQuestionIDs.isEmpty)
        }
    }

    private func parse(_ value: CodexIPCValue) -> CodexQuestionSnapshot {
        CodexNativeQuestionParser.parse(conversationState: value, hostID: "local", conversationID: "thread", revision: 4, binding: binding)
    }

    private func canonical(_ turns: [(String, CodexIPCValue)], exhausted: Bool = true) -> CodexIPCValue {
        .object(["requests": .array([]), "turns": .array([]), "turnHistory": .object([
            "kind": .string("canonical"), "history": .object([
                "entitiesByKey": .object(Dictionary(uniqueKeysWithValues: turns)),
                "islands": .array([.object([
                    "entries": .array(turns.enumerated().map { .object(["key": .string(String($0.offset)), "value": .string($0.element.0)]) }),
                    "newerBoundary": .object(["status": .string(exhausted ? "exhausted" : "loading")])
                ])])
            ])
        ])])
    }

    private func state(items: [CodexIPCValue] = [], requests: [CodexIPCValue] = []) -> CodexIPCValue {
        .object(["requests": .array(requests), "turns": .array([turn(items: items)])])
    }
    private func turn(id: String = "turn", status: String = "inProgress", items: [CodexIPCValue]) -> CodexIPCValue {
        .object(["turnId": .string(id), "status": .string(status), "items": .array(items)])
    }
    private func question(title: String = "Question", options: [CodexIPCValue] = [.string("选项, A"), .string("B\n保留换行")]) -> CodexIPCValue {
        .object(["title": .string(title), "options": .array(options)])
    }
    private func asyncItem(questions: [CodexIPCValue]? = nil) -> CodexIPCValue {
        .object(["type": .string("agentMessage"), "id": .string("item/原生"), "delivery": .string("async"), "questions": .array(questions ?? [question()])])
    }
    private func blockingQuestion() -> CodexIPCValue {
        .object(["id": .string("native-q"), "header": .string("Header"), "question": .string("Question"),
                 "isOther": .bool(true), "isSecret": .bool(false),
                 "options": .array([.object(["label": .string("Yes"), "description": .string("Description")])])])
    }
    private func blockingRequest(id: CodexIPCValue = .integer(42), questions: [CodexIPCValue]? = nil) -> CodexIPCValue {
        .object(["id": id, "method": .string("item/tool/requestUserInput"), "params": .object([
            "threadId": .string("thread"), "turnId": .string("turn"), "itemId": .string("blocking-item"),
            "isBlocking": .bool(true), "questions": .array(questions ?? [blockingQuestion()])
        ])])
    }
    private func replyText(prompt: String = "Question") throws -> String {
        let raw: CodexIPCValue = .array([.object([
            "questionItemId": .string(CodexNativeQuestionParser.asynchronousQuestionID(sourceItemID: "item/原生", questionIndex: 0)),
            "question": .string(prompt), "answer": .string("选项, A")
        ])])
        return "<send_user_message_question_reply>\n" + String(data: try JSONEncoder().encode(raw), encoding: .utf8)! + "\n</send_user_message_question_reply>"
    }
    private func message(type: String, text: String, status: String = "accepted", targetTurnID: String = "turn", extraContent: Bool = false) -> CodexIPCValue {
        let textItem: CodexIPCValue = .object(["type": .string("text"), "text": .string(text), "text_elements": .array([])])
        return .object(["type": .string(type), "id": .string("echo"), "status": .string(status),
                        "targetTurnId": .string(targetTurnID), "serverUserMessageId": .string("echo"),
                        type == "userMessage" ? "content" : "input": .array(extraContent ? [textItem, textItem] : [textItem])])
    }

    private func message(type: String, parts: [String], status: String = "accepted",
                         targetTurnID: String = "turn") -> CodexIPCValue {
        .object(["type": .string(type), "id": .string("echo"), "status": .string(status),
                 "targetTurnId": .string(targetTurnID), "serverUserMessageId": .string("echo"),
                 type == "userMessage" ? "content" : "input": .array(parts.map {
                     .object(["type": .string("text"), "text": .string($0), "text_elements": .array([])])
                 })])
    }
}
