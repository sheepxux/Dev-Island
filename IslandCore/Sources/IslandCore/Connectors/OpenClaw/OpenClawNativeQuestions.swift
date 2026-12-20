import CoreFoundation
import CryptoKit
import Foundation

/// Transient ordinary questions from OpenClaw's reviewed question.* RPCs.
/// Secret-store and external-page forms remain owned by OpenClaw.
public struct OpenClawNativeQuestionRequest: Equatable, Sendable, Identifiable {
    public let id: String
    public let sessionKey: String?
    public let runID: String?
    public let questions: [CodexNativeQuestion]
    public let createdAt: Date
    public let expiresAt: Date
    public let revision: String
    public let unsupportedReason: String?

    public var taskIdentity: TaskIdentity? {
        sessionKey.map { TaskIdentity(source: "openclaw", id: $0) }
    }

    public var group: CodexNativeQuestionGroup {
        .init(id: "openclaw:\(id)", hostID: "openclaw-local",
              conversationID: sessionKey ?? id, turnID: runID ?? id,
              sourceItemID: id, kind: .blocking, questions: questions,
              requestID: .string(id), unsupportedReason: unsupportedReason, requestFingerprint: revision)
    }
}

public enum OpenClawQuestionFailure: Error, Equatable, Sendable {
    case installationUnavailable, executableUnavailable, unsupportedVersion
    case authenticationUnavailable, unavailable, unsupportedPayload
    case notFound, alreadyTerminal, invalidAnswer
}

enum OpenClawQuestionProtocol {
    static let version = "2026.9.8"
    static let maximumBytes = 256 * 1_024
    static let maximumRequests = 64

    static func object(_ data: Data) throws -> [String: Any] {
        guard data.count <= maximumBytes,
              let object = try HookPackConfigEditor.strictJSONObject(data) as? [String: Any] else {
            throw OpenClawQuestionFailure.unsupportedPayload
        }
        return object
    }

    static func list(_ data: Data, now: Date) throws -> [OpenClawNativeQuestionRequest] {
        let root = try object(data)
        guard Set(root.keys) == ["questions"], let records = root["questions"] as? [[String: Any]],
              records.count <= maximumRequests else { throw OpenClawQuestionFailure.unsupportedPayload }
        let requests = try records.map { try request($0, now: now) }
        guard Set(requests.map(\.id)).count == requests.count else {
            throw OpenClawQuestionFailure.unsupportedPayload
        }
        return requests
    }

    static func get(_ data: Data, now: Date) throws -> OpenClawNativeQuestionRequest {
        let root = try object(data)
        guard Set(root.keys) == ["question"], let record = root["question"] as? [String: Any] else {
            throw OpenClawQuestionFailure.unsupportedPayload
        }
        return try request(record, now: now)
    }

    private static func request(_ record: [String: Any], now: Date) throws -> OpenClawNativeQuestionRequest {
        let allowed: Set<String> = ["id", "questions", "agentId", "sessionKey", "runId",
                                    "createdAtMs", "expiresAtMs", "status", "answers", "resolvedBy"]
        guard let id = text(record["id"], maximum: 256, identifier: true),
              let status = record["status"] as? String else { throw OpenClawQuestionFailure.unsupportedPayload }
        guard status == "pending" else {
            if ["answered", "cancelled", "expired"].contains(status) { throw OpenClawQuestionFailure.alreadyTerminal }
            throw OpenClawQuestionFailure.unsupportedPayload
        }
        guard record["answers"] == nil, record["resolvedBy"] == nil,
              let created = milliseconds(record["createdAtMs"]),
              let expires = milliseconds(record["expiresAtMs"]), expires > created,
              let rawQuestions = record["questions"] as? [[String: Any]],
              (1...3).contains(rawQuestions.count) else { throw OpenClawQuestionFailure.unsupportedPayload }
        let session = try optionalID(record, key: "sessionKey")
        if let session, LocalAgentEvent.validSessionId(session) == nil {
            throw OpenClawQuestionFailure.unsupportedPayload
        }
        let run = try optionalID(record, key: "runId")
        _ = try optionalID(record, key: "agentId")
        var questions: [CodexNativeQuestion] = []
        var unsupportedReason: String?
        do {
            guard Set(record.keys).isSubset(of: allowed) else { throw OpenClawQuestionFailure.unsupportedPayload }
            questions = try rawQuestions.map(question)
            guard Set(questions.map(\.id)).count == questions.count else { throw OpenClawQuestionFailure.unsupportedPayload }
        } catch {
            questions = []
            unsupportedReason = "native-only-question"
        }
        guard expires > now.timeIntervalSince1970 * 1_000 else { throw OpenClawQuestionFailure.alreadyTerminal }
        let canonical = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        guard canonical.count <= maximumBytes else { throw OpenClawQuestionFailure.unsupportedPayload }
        return .init(id: id, sessionKey: session, runID: run, questions: questions,
                     createdAt: Date(timeIntervalSince1970: created / 1_000),
                     expiresAt: Date(timeIntervalSince1970: expires / 1_000),
                     revision: SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined(),
                     unsupportedReason: unsupportedReason)
    }

    private static func question(_ raw: [String: Any]) throws -> CodexNativeQuestion {
        let allowed: Set<String> = ["questionId", "header", "question", "options", "multiSelect", "isOther", "isSecret"]
        guard Set(raw.keys).isSubset(of: allowed),
              let id = text(raw["questionId"], maximum: 256, identifier: true),
              id.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression) != nil,
              let header = text(raw["header"], maximum: 48, empty: true), header.utf16.count <= 12,
              let prompt = text(raw["question"], maximum: 16_384),
              let options = raw["options"] as? [[String: Any]], options.count <= 4,
              let other = optionalBoolean(raw, key: "isOther"),
              let multiple = optionalBoolean(raw, key: "multiSelect"),
              optionalBoolean(raw, key: "isSecret") == false else {
            throw OpenClawQuestionFailure.unsupportedPayload
        }
        let projected = try options.enumerated().map { index, option -> CodexNativeQuestionOption in
            guard Set(option.keys).isSubset(of: ["label", "description"]),
                  let label = text(option["label"], maximum: 4_096),
                  option["description"] == nil || text(option["description"], maximum: 16_384, empty: true) != nil else {
                throw OpenClawQuestionFailure.unsupportedPayload
            }
            return .init(id: "option-\(index)", value: label, label: label,
                         detail: option["description"] as? String)
        }
        guard Set(projected.map(\.value)).count == projected.count,
              !(multiple && projected.isEmpty) else { throw OpenClawQuestionFailure.unsupportedPayload }
        return .init(id: id, header: header, prompt: prompt, options: projected,
                     allowsFreeText: other || projected.isEmpty, allowsMultipleSelection: multiple)
    }

    static func answers(_ answers: [String: [String]], for request: OpenClawNativeQuestionRequest) throws -> [String: [String]] {
        guard request.unsupportedReason == nil, !request.questions.isEmpty,
              Set(answers.keys) == Set(request.questions.map(\.id)) else { throw OpenClawQuestionFailure.invalidAnswer }
        var canonical: [String: [String]] = [:]
        for question in request.questions {
            guard let values = answers[question.id], !values.isEmpty,
                  values.count <= (question.allowsMultipleSelection ? 4 : 1),
                  values.allSatisfy({ text($0, maximum: 16_384) != nil }) else {
                throw OpenClawQuestionFailure.invalidAnswer
            }
            let normalized = values.map { value in
                question.options.first { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) == value.trimmingCharacters(in: .whitespacesAndNewlines) }?.value
                    ?? value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard Set(normalized).count == normalized.count,
                  question.allowsFreeText || normalized.allSatisfy({ value in question.options.contains { $0.value == value } }) else {
                throw OpenClawQuestionFailure.invalidAnswer
            }
            canonical[question.id] = normalized
        }
        return canonical
    }

    static func confirms(_ data: Data, resolutionID: UUID, answers: [String: [String]]) -> Bool {
        guard let root = try? object(data), root["status"] as? String == "answered",
              root["resolutionId"] as? String == resolutionID.uuidString,
              Set(root.keys) == ["status", "answers", "resolutionId"],
              let payload = root["answers"] as? [String: Any], Set(payload.keys) == ["answers"],
              let received = payload["answers"] as? [String: [String]] else { return false }
        return received == answers
    }

    private static func optionalID(_ record: [String: Any], key: String) throws -> String? {
        guard let value = record[key] else { return nil }
        guard let value = text(value, maximum: 256, identifier: true) else { throw OpenClawQuestionFailure.unsupportedPayload }
        return value
    }

    private static func text(_ value: Any?, maximum: Int, empty: Bool = false, identifier: Bool = false) -> String? {
        guard let value = value as? String, value.utf8.count <= maximum, !value.utf8.contains(0),
              empty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if identifier && (value != value.trimmingCharacters(in: .whitespacesAndNewlines)
            || value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })) { return nil }
        return value
    }

    private static func optionalBoolean(_ record: [String: Any], key: String) -> Bool? {
        guard let value = record[key] else { return false }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func milliseconds(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue.rounded(.down) == number.doubleValue,
              (0..<9_007_199_254_740_991).contains(number.doubleValue) else { return nil }
        return number.doubleValue
    }
}
