import Foundation

/// Separate encoders preserve each native question transport's semantics.
/// This value never performs I/O; the coordinator owns the explicit gesture.
struct CodexQuestionWireRequest {
    let method: String
    let params: CodexIPCValue

    static func make(_ submission: CodexQuestionSubmission, cwd: String?,
                     now: Date = .now) -> CodexQuestionWireRequest? {
        let group = submission.group
        guard group.hostID == "local", UUID(uuidString: group.conversationID) != nil,
              group.unsupportedReason == nil, !submission.answers.isEmpty,
              Set(submission.answers.map(\.questionID)).count == submission.answers.count,
              submission.answers.allSatisfy({ answer in
                  group.questions.contains { $0.id == answer.questionID && $0.prompt == answer.question }
                    && !answer.values.isEmpty && answer.values.allSatisfy {
                        !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && $0.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes
                    }
              }) else { return nil }
        switch group.kind {
        case .blocking:
            guard let requestID = group.requestID,
                  submission.answers.count == group.questions.count else { return nil }
            switch requestID {
            case .integer, .string: break
            default: return nil
            }
            let answers = Dictionary(uniqueKeysWithValues: submission.answers.map { answer in
                (answer.questionID, CodexIPCValue.object(["answers": .array(answer.values.map(CodexIPCValue.string))]))
            })
            return .init(method: "thread-follower-submit-user-input", params: .object([
                "conversationId": .string(group.conversationID), "requestId": requestID,
                "response": .object(["answers": .object(answers)])
            ]))
        case .asynchronous:
            guard let cwd, cwd.hasPrefix("/"), cwd.utf8.count <= 4096,
                  submission.answers.count == 1, let answer = submission.answers.first,
                  answer.values.count == 1 else { return nil }
            let payload: CodexIPCValue = .array([.object([
                "questionItemId": .string(answer.questionID),
                "question": .string(answer.question), "answer": .string(answer.values[0])
            ])])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(payload), let json = String(data: data, encoding: .utf8) else { return nil }
            let envelope = "<send_user_message_question_reply>\n\(json)\n</send_user_message_question_reply>"
            let messageID = submission.id.uuidString.lowercased()
            let text = answer.values[0]
            // This is restoration metadata for the user's explicit answer,
            // not a model turn, permission override, or fabricated tool output.
            let restore: CodexIPCValue = .object([
                "id": .string(messageID), "text": .string(text), "cwd": .string(cwd),
                "createdAt": .integer(Int64(now.timeIntervalSince1970 * 1000)),
                "context": .object([
                    "prompt": .string(text), "turnTrigger": .string("send_user_message_async_question"),
                    "addedFiles": .array([]), "fileAttachments": .array([]),
                    "imageAttachments": .array([]), "commentAttachments": .array([]), "ideContext": .null
                ])
            ])
            return .init(method: "thread-follower-steer-turn", params: .object([
                "conversationId": .string(group.conversationID),
                "input": .array([.object(["type": .string("text"), "text": .string(envelope), "text_elements": .array([])])]),
                "restoreMessage": restore, "clientUserMessageId": .string(messageID), "attachments": .array([])
            ]))
        }
    }
}
