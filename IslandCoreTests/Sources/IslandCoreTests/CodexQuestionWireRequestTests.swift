import XCTest
@testable import IslandCore

final class CodexQuestionWireRequestTests: XCTestCase {
    private let thread = "11111111-2222-4333-8444-555555555555"

    func testAsyncUsesNativeQuestionIDAndPreservesMultilineAnswer() throws {
        let answer = "第一行\n第二行 <xml> \"quoted\" 😀"
        let submission = makeSubmission(kind: .asynchronous, answer: answer)
        let request = try XCTUnwrap(CodexQuestionWireRequest.make(submission, cwd: "/project"))
        XCTAssertEqual(request.method, "thread-follower-steer-turn")
        XCTAssertNil(request.params["toolOutput"])
        XCTAssertNil(request.params["additionalContext"])
        XCTAssertNil(request.params["hostId"])
        let inputs = try XCTUnwrap(request.params["input"]?.arrayValue)
        XCTAssertEqual(inputs.count, 1)
        let text = try XCTUnwrap(inputs.first?["text"]?.stringValue)
        let json = text.replacingOccurrences(of: "<send_user_message_question_reply>\n", with: "")
            .replacingOccurrences(of: "\n</send_user_message_question_reply>", with: "")
        let values = try JSONDecoder().decode(CodexIPCValue.self, from: Data(json.utf8))
        XCTAssertEqual(values.arrayValue?.first?["answer"]?.stringValue, answer)
        XCTAssertEqual(values.arrayValue?.first?["questionItemId"]?.stringValue,
                       submission.group.questions[0].id)
        XCTAssertEqual(request.params["restoreMessage"]?["text"]?.stringValue, answer)
        XCTAssertNil(request.params["restoreMessage"]?["responsesapiClientMetadata"])
        XCTAssertEqual(request.params["clientUserMessageId"], request.params["restoreMessage"]?["id"])
    }

    func testBlockingPreservesNumericRequestIDAndWholeAnswerMap() throws {
        let submission = makeSubmission(kind: .blocking, requestID: .integer(42))
        let request = try XCTUnwrap(CodexQuestionWireRequest.make(submission, cwd: nil))
        XCTAssertEqual(request.method, "thread-follower-submit-user-input")
        XCTAssertEqual(request.params["requestId"], .integer(42))
        XCTAssertEqual(request.params["response"]?["answers"]?["question-1"]?["answers"], .array([.string("Yes")]))
        XCTAssertNil(request.params["input"])
    }

    func testIncompleteBlockingGroupAndMissingAsyncContextDoNotEncode() {
        let submission = makeSubmission(kind: .blocking)
        let incomplete = CodexQuestionSubmission(id: submission.id, group: submission.group,
            binding: submission.binding, revision: 1, answers: [])
        XCTAssertNil(CodexQuestionWireRequest.make(incomplete, cwd: "/project"))
        XCTAssertNil(CodexQuestionWireRequest.make(makeSubmission(kind: .asynchronous), cwd: nil))
        XCTAssertNil(CodexQuestionWireRequest.make(makeSubmission(kind: .asynchronous), cwd: "relative"))
    }

    func testForeignQuestionCannotBeSubmittedUnderExistingGroup() {
        let submission = makeSubmission(kind: .asynchronous)
        let changed = CodexQuestionSubmission(id: submission.id, group: submission.group,
            binding: submission.binding, revision: 1,
            answers: [.init(questionID: "foreign", question: "Question", values: ["Yes"])])
        XCTAssertNil(CodexQuestionWireRequest.make(changed, cwd: "/project"))
    }

    func testStreamOnlyIgnoresNonStructuralTextUpdates() {
        let text: CodexIPCValue = .object(["patches": .array([
            .object(["path": .array([.string("turns"), .integer(0), .string("items"), .integer(0), .string("text")])])
        ])])
        XCTAssertFalse(CodexQuestionStreamPolicy.requiresSnapshot(text))
        let questions: CodexIPCValue = .object(["patches": .array([
            .object(["path": .array([.string("turns"), .integer(0), .string("items"), .integer(0), .string("questions")])])
        ])])
        XCTAssertTrue(CodexQuestionStreamPolicy.requiresSnapshot(questions))
        XCTAssertTrue(CodexQuestionStreamPolicy.requiresSnapshot(.object([:])))
    }

    private func makeSubmission(kind: CodexQuestionKind, answer: String = "Yes",
                                requestID: CodexIPCValue = .string("request-1")) -> CodexQuestionSubmission {
        let questionID = kind == .asynchronous
            ? CodexNativeQuestionParser.asynchronousQuestionID(sourceItemID: "item-1", questionIndex: 0)
            : "question-1"
        let question = CodexNativeQuestion(id: questionID, header: "", prompt: "Question", options: [], allowsFreeText: true)
        let group = CodexNativeQuestionGroup(id: "group-1", hostID: "local", conversationID: thread,
            turnID: "turn-1", sourceItemID: "item-1", kind: kind, questions: [question],
            requestID: kind == .blocking ? requestID : nil)
        return .init(id: UUID(), group: group, binding: .init(epoch: UUID(), ownerClientID: "owner"),
                     revision: 1, answers: [.init(questionID: questionID, question: "Question", values: [answer])])
    }
}
