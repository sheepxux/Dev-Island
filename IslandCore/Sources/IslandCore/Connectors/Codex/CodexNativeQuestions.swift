import CryptoKit
import Foundation

public enum CodexQuestionKind: String, Sendable, Equatable { case blocking, asynchronous }

public struct CodexQuestionBinding: Sendable, Equatable {
    public let epoch: UUID
    public let ownerClientID: String
    public init(epoch: UUID, ownerClientID: String) {
        self.epoch = epoch; self.ownerClientID = ownerClientID
    }
}

public struct CodexNativeQuestionOption: Sendable, Equatable, Identifiable {
    public let id: String
    public let value: String
    public let label: String
    public let detail: String?
    public init(id: String, value: String, label: String, detail: String? = nil) {
        self.id = id; self.value = value; self.label = label; self.detail = detail
    }
}

public struct CodexNativeQuestion: Sendable, Equatable, Identifiable {
    public let id: String
    public let header: String
    public let prompt: String
    public let options: [CodexNativeQuestionOption]
    public let allowsFreeText: Bool
    public let allowsMultipleSelection: Bool
    public init(id: String, header: String, prompt: String,
                options: [CodexNativeQuestionOption], allowsFreeText: Bool = true,
                allowsMultipleSelection: Bool = false) {
        self.id = id; self.header = header; self.prompt = prompt; self.options = options
        self.allowsFreeText = allowsFreeText; self.allowsMultipleSelection = allowsMultipleSelection
    }
}

public struct CodexNativeQuestionGroup: Sendable, Equatable, Identifiable {
    public let id: String
    public let hostID: String
    public let conversationID: String
    public let turnID: String
    public let sourceItemID: String
    public let kind: CodexQuestionKind
    public let questions: [CodexNativeQuestion]
    public let requestID: CodexIPCValue?
    /// Binds blocking replies to every field of the original native request.
    public let requestFingerprint: String?
    /// Low-cardinality diagnostic, never a raw payload or displayed as native text.
    public let unsupportedReason: String?
    public init(id: String, hostID: String, conversationID: String, turnID: String,
                sourceItemID: String, kind: CodexQuestionKind,
                questions: [CodexNativeQuestion], requestID: CodexIPCValue? = nil,
                unsupportedReason: String? = nil, requestFingerprint: String? = nil) {
        self.id = id; self.hostID = hostID; self.conversationID = conversationID
        self.turnID = turnID; self.sourceItemID = sourceItemID; self.kind = kind
        self.questions = questions; self.requestID = requestID; self.unsupportedReason = unsupportedReason
        self.requestFingerprint = requestFingerprint
    }
}

public enum CodexQuestionAnswerMode: String, Sendable, Equatable { case selection, text }

/// Memory only. Both modes retain their draft, but only the active mode is submitted.
public struct CodexQuestionAnswerDraft: Sendable, Equatable {
    public var mode: CodexQuestionAnswerMode
    public var selectedOptionIDs: Set<String>
    public var text: String
    public init(mode: CodexQuestionAnswerMode = .selection,
                selectedOptionIDs: Set<String> = [], text: String = "") {
        self.mode = mode; self.selectedOptionIDs = selectedOptionIDs; self.text = text
    }
}

public enum CodexQuestionState: Sendable, Equatable {
    case editing, submitting, awaitingConfirmation, outcomeUnknown, answered, withdrawn
    public var isTerminal: Bool { self == .answered || self == .withdrawn }
}

public enum CodexQuestionAvailability: Sendable, Equatable {
    case ready, writeNotVerified, disconnected, waitingForSnapshot, turnEnded, unsupported
}

public struct CodexQuestionEntry: Sendable, Equatable, Identifiable {
    public var id: String { group.id }
    public internal(set) var group: CodexNativeQuestionGroup
    public internal(set) var drafts: [String: CodexQuestionAnswerDraft]
    public internal(set) var pageIndex: Int
    public internal(set) var states: [String: CodexQuestionState]
    public internal(set) var availability: CodexQuestionAvailability
    public internal(set) var binding: CodexQuestionBinding
    public internal(set) var revision: Int
    public var currentQuestion: CodexNativeQuestion? {
        group.questions.indices.contains(pageIndex) ? group.questions[pageIndex] : nil
    }
    public var currentDraft: CodexQuestionAnswerDraft? { currentQuestion.flatMap { drafts[$0.id] } }
    public var currentState: CodexQuestionState {
        currentQuestion.flatMap { states[$0.id] } ?? .withdrawn
    }
}

public struct CodexQuestionSnapshot: Sendable, Equatable {
    public let hostID: String
    public let conversationID: String
    public let revision: Int
    public let binding: CodexQuestionBinding
    public let groups: [CodexNativeQuestionGroup]
    public let answeredQuestionIDs: Set<String>
    public let resolvedGroupIDs: Set<String>
    public let currentTurnID: String?
    public let currentTurnIsRunning: Bool
    public let authoritative: Bool
    public let nativeApprovals: CodexNativeApprovalProjection?
    public let completionRead: CodexCompletionReadProjection?
    public init(hostID: String, conversationID: String, revision: Int,
                binding: CodexQuestionBinding, groups: [CodexNativeQuestionGroup],
                answeredQuestionIDs: Set<String> = [], resolvedGroupIDs: Set<String> = [],
                currentTurnID: String? = nil, currentTurnIsRunning: Bool = false,
                authoritative: Bool = true, nativeApprovals: CodexNativeApprovalProjection? = nil,
                completionRead: CodexCompletionReadProjection? = nil) {
        self.hostID = hostID; self.conversationID = conversationID; self.revision = revision
        self.binding = binding; self.groups = groups; self.answeredQuestionIDs = answeredQuestionIDs
        self.resolvedGroupIDs = resolvedGroupIDs; self.currentTurnID = currentTurnID
        self.currentTurnIsRunning = currentTurnIsRunning; self.authoritative = authoritative
        self.nativeApprovals = nativeApprovals
        self.completionRead = completionRead
    }
}

public struct CodexQuestionAnswer: Sendable, Equatable {
    public let questionID: String
    public let question: String
    public let values: [String]
    public init(questionID: String, question: String, values: [String]) {
        self.questionID = questionID; self.question = question; self.values = values
    }
}

public struct CodexQuestionSubmission: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let group: CodexNativeQuestionGroup
    public let binding: CodexQuestionBinding
    public let revision: Int
    public let answers: [CodexQuestionAnswer]
    public init(id: UUID, group: CodexNativeQuestionGroup, binding: CodexQuestionBinding,
                revision: Int, answers: [CodexQuestionAnswer]) {
        self.id = id; self.group = group; self.binding = binding
        self.revision = revision; self.answers = answers
    }
}

public enum CodexQuestionSendResult: Sendable, Equatable {
    /// A transport success is provisional until the native state resolves the question.
    case accepted
    /// The transport proves no answer was applied. A fresh snapshot is required to retry.
    case notApplied
    /// Includes disconnect/timeouts after a possible write. Never automatically resend.
    case outcomeUnknown
}

public enum CodexNativeQuestionLimits {
    public static let maximumQuestions = 32
    public static let maximumOptions = 32
    public static let maximumTextBytes = 16_384
    public static let maximumIdentityBytes = 2_048
    public static let maximumGroupBytes = 262_144
}

/// Projection of the installed Desktop's question schema. Unsupported shapes are never
/// coerced into a smaller question: they retain an identity with native-only availability.
public enum CodexNativeQuestionParser {
    public static func parse(conversationState: CodexIPCValue, hostID: String,
                             conversationID: String, revision: Int,
                             binding: CodexQuestionBinding) -> CodexQuestionSnapshot {
        var groups: [CodexNativeQuestionGroup] = []
        var authoritative = conversationState.objectValue != nil
        let history = orderedTurns(conversationState)
        authoritative = authoritative && history.valid

        if let requests = conversationState["requests"]?.arrayValue, requests.count <= 128 {
            let ids = requests.compactMap { request -> String? in
                guard let id = request["id"], validRequestID(id) else { return nil }
                return identity([id])
            }
            if ids.count != requests.count || Set(ids).count != ids.count { authoritative = false }
            for request in requests where request["method"]?.stringValue == "item/tool/requestUserInput" {
                guard let requestID = request["id"], validRequestID(requestID) else {
                    authoritative = false
                    continue
                }
                let params = request["params"]
                let groupID = identity([.string(hostID), .string(conversationID), .string("blocking"), requestID])
                let turnID = params?["turnId"]?.stringValue ?? ""
                let itemID = params?["itemId"]?.stringValue ?? ""
                var reason: String?
                var questions: [CodexNativeQuestion] = []
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                let raw = try? encoder.encode(request)
                let fingerprint = raw.flatMap { data -> String? in
                    guard data.count <= CodexNativeQuestionLimits.maximumGroupBytes else { return nil }
                    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }
                if params?["threadId"]?.stringValue != conversationID || !validID(turnID) || !validID(itemID)
                    || params?["isBlocking"]?.boolValue != true || fingerprint == nil {
                    reason = "unsupported-request"
                } else if let rawQuestions = params?["questions"]?.arrayValue,
                          !rawQuestions.isEmpty, rawQuestions.count <= CodexNativeQuestionLimits.maximumQuestions {
                    for raw in rawQuestions {
                        guard let question = blockingQuestion(raw) else { reason = "unsupported-question"; break }
                        questions.append(question)
                    }
                    if Set(questions.map(\.id)).count != questions.count { reason = "duplicate-question-id" }
                    if questionBytes(questions) > CodexNativeQuestionLimits.maximumGroupBytes { reason = "oversized-group" }
                } else { reason = "unsupported-question-count" }
                // Never offer a partial group for submission.
                if reason != nil { questions = [] }
                groups.append(CodexNativeQuestionGroup(id: groupID, hostID: hostID,
                    conversationID: conversationID, turnID: turnID, sourceItemID: itemID,
                    kind: .blocking, questions: questions, requestID: requestID, unsupportedReason: reason,
                    requestFingerprint: fingerprint))
            }
        } else { authoritative = false }

        // Codex 26.1111 offers no answer to an async question in a durable
        // aeon thread. Dev Island is stricter, never looser: either sign is
        // enough. The question is still shown, to be answered in Codex.
        let nativeOnlyThread = isNativeOnlyAnswerThread(conversationState)
        var replies: [ReplyRecord] = []
        for turn in history.turns {
            guard let turnID = turn["turnId"]?.stringValue, validID(turnID),
                  let items = turn["items"]?.arrayValue else { authoritative = false; continue }
            for item in items {
                let type = item["type"]?.stringValue
                if type == "agentMessage", let rawQuestions = item["questions"], rawQuestions != .null {
                    guard let itemID = item["id"]?.stringValue, validID(itemID) else {
                        authoritative = false; continue
                    }
                    let groupID = identity([.string(hostID), .string(conversationID), .string(turnID), .string(itemID), .string("async")])
                    var questions: [CodexNativeQuestion] = []
                    var reason: String?
                    if let array = rawQuestions.arrayValue, !array.isEmpty,
                            array.count <= CodexNativeQuestionLimits.maximumQuestions {
                        for (index, raw) in array.enumerated() {
                            guard let question = asyncQuestion(raw, itemID: itemID, index: index) else {
                                reason = "unsupported-question"; break
                            }
                            questions.append(question)
                        }
                    } else if rawQuestions.arrayValue?.isEmpty == true { continue }
                    else { reason = "unsupported-question-count" }
                    if questionBytes(questions) > CodexNativeQuestionLimits.maximumGroupBytes { reason = "oversized-group" }
                    if reason != nil { questions = [] }
                    // Complete questions stay readable; only sending is refused.
                    else if nativeOnlyThread { reason = "native-only-thread" }
                    groups.append(CodexNativeQuestionGroup(id: groupID, hostID: hostID,
                        conversationID: conversationID, turnID: turnID, sourceItemID: itemID,
                        kind: .asynchronous, questions: questions, unsupportedReason: reason))
                } else if type == "userMessage" || type == "steeringUserMessage" {
                    let steering = type == "steeringUserMessage"
                    // As native counts it: accepted, or acknowledged where a
                    // durable host or thread records that instead.
                    if steering && item["status"]?.stringValue != "accepted"
                        && item["steerAcknowledged"]?.boolValue != true { continue }
                    let targetTurn = steering ? item["targetTurnId"]?.stringValue : turnID
                    guard let targetTurn, let content = item[steering ? "input" : "content"]?.arrayValue,
                          let text = questionReplyText(content) else { continue }
                    for reply in questionReplies(text) {
                        replies.append(ReplyRecord(id: reply.id, question: reply.question,
                            turnID: targetTurn, messageID: item["id"]?.stringValue,
                            echoID: steering ? item["serverUserMessageId"]?.stringValue : nil))
                    }
                }
            }
        }
        var answered: Set<String> = []
        for group in groups where group.kind == .asynchronous {
            for question in group.questions {
                if replies.contains(where: { $0.id == question.id && $0.question == question.prompt && $0.turnID == group.turnID }) {
                    answered.insert(question.id)
                }
            }
        }
        let latest = history.latestTurn
        return CodexQuestionSnapshot(hostID: hostID, conversationID: conversationID, revision: revision,
            binding: binding, groups: groups, answeredQuestionIDs: answered,
            currentTurnID: latest?["turnId"]?.stringValue,
            currentTurnIsRunning: latest?["status"]?.stringValue == "inProgress",
            authoritative: authoritative,
            nativeApprovals: CodexNativeApprovalParser.parse(conversationState, hostID: hostID,
                conversationID: conversationID, binding: binding, turns: history.valid ? history.turns : []),
            completionRead: completionProjection(conversationState, history: history,
                hostID: hostID, conversationID: conversationID))
    }

    /// Durable mode, or a thread started as or sourced from "aeon".
    static func isNativeOnlyAnswerThread(_ state: CodexIPCValue) -> Bool {
        state["mode"]?.stringValue == "durable"
            || state["threadStartKind"]?.stringValue == "aeon"
            || state["threadSource"]?.stringValue == "aeon"
    }

    private static func completionProjection(_ state: CodexIPCValue, history: History,
                                             hostID: String, conversationID: String) -> CodexCompletionReadProjection {
        let turnID = history.latestTurn?["turnId"]?.stringValue
        let validTurn = turnID.map(validID) ?? false
        let valid = history.valid && validTurn && hostID == "local"
            && UUID(uuidString: conversationID) != nil
            && state["id"]?.stringValue == conversationID && state["hostId"]?.stringValue == hostID
        // This is positive evidence of a replacement submission, not a
        // contract that absence proves there is no queued future work.
        let pendingSubmission: Bool
        if let raw = state["unconfirmedTurnSubmissions"], raw != .null {
            pendingSubmission = raw.arrayValue?.contains { $0["terminal"]?.boolValue != true } ?? true
        } else { pendingSubmission = false }
        let pendingRequest = state["requests"]?.arrayValue?.isEmpty != true
        return .init(turnID: validTurn ? turnID : nil,
            phase: .init(rawValue: history.latestTurn?["status"]?.stringValue ?? "") ?? .unknown,
            hasUnreadTurn: state["hasUnreadTurn"]?.boolValue,
            hasPendingWork: pendingSubmission || pendingRequest, authoritative: valid)
    }

    public static func asynchronousQuestionID(sourceItemID: String, questionIndex: Int) -> String {
        identity([.string("request_user_input_async"), .string(sourceItemID), .integer(Int64(questionIndex))])
    }

    private struct History {
        var turns: [CodexIPCValue]
        var latestTurn: CodexIPCValue?
        var valid: Bool
    }

    private static func orderedTurns(_ state: CodexIPCValue) -> History {
        if let turnHistory = state["turnHistory"], turnHistory != .null {
            guard turnHistory["kind"]?.stringValue == "canonical",
                  let entities = turnHistory["history"]?["entitiesByKey"]?.objectValue,
                  let islands = turnHistory["history"]?["islands"]?.arrayValue else {
                return History(turns: [], valid: false)
            }
            var turns: [CodexIPCValue] = []
            var seen: Set<String> = []
            var latestIslandTurns: [CodexIPCValue] = []
            for island in islands {
                guard let entries = island["entries"]?.arrayValue else { return History(turns: [], valid: false) }
                latestIslandTurns = []
                for entry in entries {
                    guard let key = entry["value"]?.stringValue, let turn = entities[key], turn.objectValue != nil else {
                        return History(turns: [], valid: false)
                    }
                    if seen.insert(key).inserted { turns.append(turn) }
                    latestIslandTurns.append(turn)
                }
            }
            let latestKnown = islands.last?["newerBoundary"]?["status"]?.stringValue == "exhausted"
            let latest = latestKnown ? latestIslandTurns.last(where: {
                $0["turnId"]?.stringValue != nil || !["completed", "failed"].contains($0["status"]?.stringValue ?? "")
            }) : nil
            return History(turns: turns, latestTurn: latest, valid: true)
        }
        // Legacy snapshots use an ordered turns array. No canonical fallback to stale turns.
        guard let turns = state["turns"]?.arrayValue else { return History(turns: [], valid: false) }
        return History(turns: turns, latestTurn: turns.last, valid: true)
    }

    private static func blockingQuestion(_ raw: CodexIPCValue) -> CodexNativeQuestion? {
        guard let object = raw.objectValue,
              Set(object.keys).isSubset(of: ["id", "header", "question", "isOther", "isSecret", "options"]),
              let id = raw["id"]?.stringValue, validID(id),
              let header = raw["header"]?.stringValue, validText(header, allowEmpty: true),
              let prompt = raw["question"]?.stringValue, validText(prompt),
              raw["isSecret"] == nil || raw["isSecret"] == .bool(false),
              raw["isOther"] == nil || raw["isOther"]?.boolValue != nil else { return nil }
        var options: [CodexNativeQuestionOption] = []
        if let rawOptions = raw["options"], rawOptions != .null {
            guard let array = rawOptions.arrayValue, array.count <= CodexNativeQuestionLimits.maximumOptions else { return nil }
            for (index, option) in array.enumerated() {
                guard let object = option.objectValue,
                      Set(object.keys).isSubset(of: ["label", "description"]),
                      let label = option["label"]?.stringValue, validText(label),
                      let detail = option["description"]?.stringValue, validText(detail, allowEmpty: true) else { return nil }
                options.append(CodexNativeQuestionOption(id: String(index), value: label, label: label, detail: detail))
            }
            guard Set(options.map(\.value)).count == options.count else { return nil }
        }
        return CodexNativeQuestion(id: id, header: header, prompt: prompt, options: options,
                                   allowsFreeText: options.isEmpty || raw["isOther"] == .bool(true))
    }

    private static func asyncQuestion(_ raw: CodexIPCValue, itemID: String, index: Int) -> CodexNativeQuestion? {
        guard let object = raw.objectValue, Set(object.keys).isSubset(of: ["title", "options"]),
              let prompt = raw["title"]?.stringValue, validText(prompt) else { return nil }
        let array: [CodexIPCValue]
        if raw["options"] == nil || raw["options"] == .null { array = [] }
        else if let options = raw["options"]?.arrayValue { array = options }
        else { return nil }
        guard array.count <= CodexNativeQuestionLimits.maximumOptions else { return nil }
        var options: [CodexNativeQuestionOption] = []
        for (index, rawOption) in array.enumerated() {
            guard let option = rawOption.stringValue, validText(option) else { return nil }
            options.append(CodexNativeQuestionOption(id: String(index), value: option, label: option))
        }
        guard Set(options.map(\.value)).count == options.count else { return nil }
        return CodexNativeQuestion(id: asynchronousQuestionID(sourceItemID: itemID, questionIndex: index),
                                   header: "", prompt: prompt, options: options, allowsFreeText: true)
    }

    private struct ReplyRecord {
        let id: String
        let question: String
        let turnID: String
        let messageID: String?
        let echoID: String?
    }

    /// The reviewed Desktop composer joins plain text inputs with newlines.
    /// Bound the entire input before removing context, and leave attachments
    /// and unknown input kinds to the native client instead of ignoring them.
    private static func questionReplyText(_ content: [CodexIPCValue]) -> String? {
        guard !content.isEmpty, content.count <= 128 else { return nil }
        var bytes = content.count - 1
        var parts: [String] = []
        for part in content {
            guard part["type"]?.stringValue == "text", let text = part["text"]?.stringValue,
                  text.utf8.count <= 1_048_576 - bytes else { return nil }
            bytes += text.utf8.count
            parts.append(text)
        }
        return parts.joined(separator: "\n")
    }

    private static func questionReplies(_ text: String) -> [(id: String, question: String)] {
        let start = "<send_user_message_question_reply>"
        let end = "</send_user_message_question_reply>"
        guard text.utf8.count <= 1_048_576 else { return [] }
        // Match the reviewed native composer boundary exactly. A reply quoted
        // in earlier context cannot resolve the current request.
        let boundary = text.range(of: "\n## My request:\n", options: .backwards)
        let request = boundary.map { String(text[$0.upperBound...]) } ?? text
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(start), trimmed.hasSuffix(end) else { return [] }
        let body = String(trimmed.dropFirst(start.count).dropLast(end.count))
        guard let decoded = try? JSONDecoder().decode(CodexIPCValue.self, from: Data(body.utf8)) else { return [] }
        let values = decoded.arrayValue ?? [decoded]
        guard !values.isEmpty, values.count <= CodexNativeQuestionLimits.maximumQuestions else { return [] }
        var replies: [(id: String, question: String)] = []
        for value in values {
            guard let id = value["questionItemId"]?.stringValue,
                  let question = value["question"]?.stringValue,
                  value["answer"]?.stringValue != nil else { return [] }
            replies.append((id, question))
        }
        return replies
    }

    private static func validID(_ string: String) -> Bool {
        !string.isEmpty && string.utf8.count <= CodexNativeQuestionLimits.maximumIdentityBytes
    }

    private static func questionBytes(_ questions: [CodexNativeQuestion]) -> Int {
        questions.reduce(0) { total, question in
            total + question.id.utf8.count + question.header.utf8.count + question.prompt.utf8.count
                + question.options.reduce(0) { $0 + $1.id.utf8.count + $1.value.utf8.count + ($1.detail?.utf8.count ?? 0) }
        }
    }

    private static func validText(_ string: String, allowEmpty: Bool = false) -> Bool {
        (allowEmpty || !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && string.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes
    }

    private static func validRequestID(_ value: CodexIPCValue) -> Bool {
        switch value {
        case .string(let id): return validID(id)
        case .integer: return true
        default: return false
        }
    }

    private static func identity(_ parts: [CodexIPCValue]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return (try? encoder.encode(CodexIPCValue.array(parts))).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
