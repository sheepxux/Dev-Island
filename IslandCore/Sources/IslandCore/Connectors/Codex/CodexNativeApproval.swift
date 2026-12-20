import CryptoKit
import Foundation

/// Each native category has its own response contract. Only fully projected
/// command and file requests support an explicit, one-time island decision.
public enum CodexNativeApprovalKind: String, Sendable, Equatable, CaseIterable {
    case command = "item/commandExecution/requestApproval"
    case fileChange = "item/fileChange/requestApproval"
    case permissions = "item/permissions/requestApproval"
    case connector = "mcpServer/elicitation/request"
}

public struct CodexNativeApproval: Sendable, Equatable, Identifiable {
    public let id: String
    /// Content-free continuity key for once-only reminders across reconnects.
    /// Never used as authority for a native decision or response.
    public let requestFingerprint: String
    public let conversationID: String
    public let kind: CodexNativeApprovalKind
    public let binding: CodexQuestionBinding
    public internal(set) var isCurrent: Bool
    public let requestID: CodexIPCValue?
    public let details: CodexNativeApprovalDetails?
    public internal(set) var decisionState: CodexNativeApprovalDecisionState

    public init(id: String, requestFingerprint: String, conversationID: String,
                kind: CodexNativeApprovalKind, binding: CodexQuestionBinding, isCurrent: Bool,
                requestID: CodexIPCValue? = nil, details: CodexNativeApprovalDetails? = nil,
                decisionState: CodexNativeApprovalDecisionState = .ready) {
        self.id = id; self.requestFingerprint = requestFingerprint; self.conversationID = conversationID
        self.kind = kind; self.binding = binding; self.isCurrent = isCurrent
        self.requestID = requestID; self.details = details; self.decisionState = decisionState
    }

    public var taskIdentity: TaskIdentity { .init(source: "codex", id: conversationID) }
}

public enum CodexNativeApprovalDecision: Sendable, Equatable { case allowOnce, deny }
public enum CodexNativeApprovalDecisionState: Sendable, Equatable { case ready, submitting, outcomeUnknown }

public struct CodexNativeFileChange: Sendable, Equatable {
    public let path: String
    public let kind: String
    public let diff: String
    public let movePath: String?
}

public enum CodexNativeApprovalDetails: Sendable, Equatable {
    case command(command: String, cwd: String, reason: String?)
    case fileChange(cwd: String, reason: String?, grantRoot: String?, changes: [CodexNativeFileChange])
}

public struct CodexNativeApprovalProjection: Sendable, Equatable {
    public let entries: [CodexNativeApproval]
    public let authoritative: Bool
}

/// Projects only the requests in an already-followed local root conversation.
/// Unsupported forms retain only their content-free identity and native handoff.
enum CodexNativeApprovalParser {
    static let maximumRequests = 128
    static let maximumRequestBytes = 65_536

    static func parse(_ state: CodexIPCValue, hostID: String, conversationID: String,
                      binding: CodexQuestionBinding, turns: [CodexIPCValue] = []) -> CodexNativeApprovalProjection {
        let invalid = CodexNativeApprovalProjection(entries: [], authoritative: false)
        guard hostID == "local", state["hostId"]?.stringValue == hostID,
              state["id"]?.stringValue == conversationID, UUID(uuidString: conversationID) != nil,
              validID(binding.ownerClientID), let requests = state["requests"]?.arrayValue,
              requests.count <= maximumRequests else { return invalid }
        var entries: [CodexNativeApproval] = []
        var seen: Set<String> = []
        for request in requests {
            // IDs are unique across methods in the native request map. Reject
            // duplicate typed IDs, including a collision with a question.
            guard let requestID = request["id"], let token = requestToken(requestID),
                  seen.insert(token).inserted,
                  let method = request["method"]?.stringValue else { return invalid }
            guard let kind = CodexNativeApprovalKind(rawValue: method) else { continue }
            guard let params = request["params"], params.objectValue != nil else { return invalid }
            if kind == .connector {
                // MCP variants can omit turn/item. The authoritative local
                // conversation envelope still owns the request; any supplied
                // identity must agree. Modality-specific content stays native.
                if let thread = params["threadId"], thread != .string(conversationID) { return invalid }
                for key in ["turnId", "itemId"] {
                    if let value = params[key], value != .null,
                       value.stringValue.map(validID) != true { return invalid }
                }
            } else {
                guard params["threadId"] == .string(conversationID),
                      params["turnId"]?.stringValue.map(validID) == true,
                      params["itemId"]?.stringValue.map(validID) == true else { return invalid }
            }
            var budget = maximumRequestBytes
            var nodes = 512
            // A request too large to review here (a command with a long script
            // in it) is still waiting, and so are the others beside it. It
            // keeps its place by its identity alone and is answered in Codex.
            let fits = bounded(request, budget: &budget, nodes: &nodes, depth: 0)
            let projection = fits ? details(params, kind: kind, state: state, turns: turns) : nil
            let request: CodexIPCValue = fits ? request : .array([requestID, .string(method)])
            let identity = CodexIPCValue.array([
                .string(hostID), .string(conversationID), .string(binding.epoch.uuidString),
                .string(binding.ownerClientID), request, projection?.context ?? .null
            ])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(identity),
                  let requestData = try? encoder.encode(CodexIPCValue.array([
                    .string(hostID), .string(conversationID), request, projection?.context ?? .null
                  ])) else { return invalid }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let fingerprint = SHA256.hash(data: requestData).map { String(format: "%02x", $0) }.joined()
            entries.append(.init(id: digest, requestFingerprint: fingerprint, conversationID: conversationID, kind: kind,
                                 binding: binding, isCurrent: true,
                                 requestID: projection == nil ? nil : requestID, details: projection?.details))
        }
        return .init(entries: entries, authoritative: true)
    }

    private static func details(_ params: CodexIPCValue, kind: CodexNativeApprovalKind,
                                state: CodexIPCValue, turns: [CodexIPCValue])
        -> (details: CodexNativeApprovalDetails, context: CodexIPCValue)? {
        guard let object = params.objectValue, optionalText(params["reason"]),
              let cwd = (params["cwd"] == nil || params["cwd"] == .null
                ? state["params"]?["cwd"] : params["cwd"])?.stringValue,
              validPath(cwd) else { return nil }
        let reason = params["reason"]?.stringValue
        switch kind {
        case .command:
            let keys: Set<String> = ["threadId", "turnId", "itemId", "command", "cwd", "reason", "commandActions",
                "proposedExecpolicyAmendment", "networkApprovalContext", "proposedNetworkPolicyAmendments"]
            guard Set(object.keys).isSubset(of: keys),
                  let command = params["command"]?.stringValue, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  params["networkApprovalContext"] == nil || params["networkApprovalContext"] == .null,
                  params["proposedNetworkPolicyAmendments"] == nil || params["proposedNetworkPolicyAmendments"] == .null
                    || params["proposedNetworkPolicyAmendments"] == .array([]) else { return nil }
            // No amendment is sent. The command's exact text and working directory
            // are sufficient for the two supported decisions: once or decline.
            return (.command(command: command, cwd: cwd, reason: reason), .string(cwd))
        case .fileChange:
            let keys: Set<String> = ["threadId", "turnId", "itemId", "reason", "grantRoot", "cwd"]
            guard Set(object.keys).isSubset(of: keys), optionalText(params["grantRoot"]),
                  params["grantRoot"]?.stringValue.map(validPath) != false else { return nil }
            let matchingTurns = turns.filter { $0["turnId"] == params["turnId"] }
            guard matchingTurns.count == 1,
                  let items = matchingTurns[0]["items"]?.arrayValue else { return nil }
            let matches = items.filter { $0["id"] == params["itemId"] }
            guard matches.count == 1, let item = matches.first,
                  item["type"] == .string("fileChange"), item["status"] == .string("inProgress"),
                  let changes = item["changes"]?.arrayValue, !changes.isEmpty, changes.count <= 32 else { return nil }
            var budget = maximumRequestBytes
            var nodes = 512
            guard bounded(item, budget: &budget, nodes: &nodes, depth: 0) else { return nil }
            var paths: Set<String> = []
            var files: [CodexNativeFileChange] = []
            for change in changes {
                guard let body = change.objectValue, Set(body.keys).isSubset(of: ["path", "kind", "diff"]),
                      let path = change["path"]?.stringValue, validID(path), paths.insert(path).inserted,
                      let kindObject = change["kind"]?.objectValue,
                      Set(kindObject.keys).isSubset(of: ["type", "move_path"]),
                      let operation = change["kind"]?["type"]?.stringValue,
                      ["add", "delete", "update"].contains(operation),
                      let diff = change["diff"]?.stringValue,
                      optionalText(change["kind"]?["move_path"]),
                      operation == "update" || change["kind"]?["move_path"] == nil
                        || change["kind"]?["move_path"] == .null else { return nil }
                files.append(.init(path: path, kind: operation, diff: diff,
                                   movePath: change["kind"]?["move_path"]?.stringValue))
            }
            return (.fileChange(cwd: cwd, reason: reason, grantRoot: params["grantRoot"]?.stringValue, changes: files),
                    .array([.string(cwd), item]))
        case .permissions, .connector: return nil
        }
    }

    private static func optionalText(_ value: CodexIPCValue?) -> Bool {
        value == nil || value == .null || value?.stringValue.map { !$0.isEmpty } == true
    }

    private static func validPath(_ value: String) -> Bool { value.hasPrefix("/") && validID(value) }

    private static func validID(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 2_048
            && !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    private static func requestToken(_ value: CodexIPCValue) -> String? {
        switch value {
        case .string(let text): return validID(text) ? "s:" + text : nil
        case .integer(let number): return "i:" + String(number)
        default: return nil
        }
    }

    /// Conservative encoded-size upper bound, also bounded by nodes and depth.
    private static func bounded(_ value: CodexIPCValue, budget: inout Int,
                                nodes: inout Int, depth: Int) -> Bool {
        guard depth <= 12, nodes > 0, budget > 0 else { return false }
        nodes -= 1
        budget -= 8
        switch value {
        case .string(let text):
            guard text.utf8.count <= maximumRequestBytes / 6 else { return false }
            budget -= text.utf8.count * 6
        case .integer, .number: budget -= 32
        case .array(let values):
            guard values.count <= nodes else { return false }
            for item in values where !bounded(item, budget: &budget, nodes: &nodes, depth: depth + 1) {
                return false
            }
        case .object(let values):
            guard values.count <= nodes else { return false }
            for (key, item) in values {
                guard bounded(.string(key), budget: &budget, nodes: &nodes, depth: depth + 1),
                      bounded(item, budget: &budget, nodes: &nodes, depth: depth + 1) else { return false }
            }
        case .null, .bool: break
        }
        return budget >= 0
    }
}
