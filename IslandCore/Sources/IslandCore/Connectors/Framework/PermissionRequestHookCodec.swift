import Foundation

/// Shared wire codec for vendors that document the same synchronous
/// `PermissionRequest` contract. A connector opts in only after its own
/// official documentation has been verified; sharing the parser does not
/// imply support for any unverified agent.
struct PermissionRequestHookCodec: Sendable {
    let source: String
    let displayName: String
    private let toolNamePresentation: @Sendable (String) -> String
    /// Tools this vendor asks about through another hook of its own. A
    /// request for one is left to the Agent's own prompt.
    private let excludedTools: Set<String>
    /// Whether this vendor's documented contract lets a hook accept one of
    /// its own `permission_suggestions` as `updatedPermissions`. Off unless
    /// the vendor's documentation has been verified for it.
    private let offersSuggestedAllowRule: Bool

    init(
        source: String,
        displayName: String,
        offersSuggestedAllowRule: Bool = false,
        excludedTools: Set<String> = [],
        toolNamePresentation: @escaping @Sendable (String) -> String = { $0 }
    ) {
        self.source = source
        self.displayName = displayName
        self.offersSuggestedAllowRule = offersSuggestedAllowRule
        self.excludedTools = excludedTools
        self.toolNamePresentation = toolNamePresentation
    }

    private struct Payload: Decodable {
        let hookEventName: String
        let sessionId: String
        let toolName: String
        let toolInput: HookJSONValue
        let cwd: String?
        let permissionSuggestions: HookJSONValue?
    }

    func decodeRequest(_ data: Data) -> AgentActionRequest? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let payload = try? decoder.decode(Payload.self, from: data),
              payload.hookEventName == "PermissionRequest",
              !excludedTools.contains(payload.toolName),
              let sessionId = LocalAgentEvent.validSessionId(payload.sessionId),
              let object = payload.toolInput.objectValue else {
            return nil
        }

        let reason = object["description"]?.stringValue
        let command = object["command"]?.stringValue
        let fallbackDetail = payload.toolInput.rendered
        let detail = command.map { Self.detail(command: $0, input: object) }
            ?? (fallbackDetail == "{}" ? nil : fallbackDetail)
        let fileChange = AgentFileChange(toolInput: object, workingDirectory: payload.cwd)
        // A file preview says how much it leaves out. Plain text has no such
        // line, so text that does not fit is not offered here: no answer
        // sends the request to the Agent's own prompt, which shows it all.
        if fileChange == nil, let detail, !AgentActionRequest.showsInFull(detail) {
            return nil
        }
        let toolDisplayName = toolNamePresentation(payload.toolName)

        return AgentActionRequest(
            source: source,
            sessionId: sessionId,
            kind: .permission,
            title: "Approve \(toolDisplayName)",
            message: reason ?? "\(displayName) wants to use \(toolDisplayName).",
            detail: detail,
            fileChange: fileChange,
            suggestedAllowRule: offersSuggestedAllowRule
                ? AgentPermissionRule.firstAllowRule(in: payload.permissionSuggestions)
                : nil
        )
    }

    /// The command, and below it whatever else the call carries that could
    /// change what allowing it means (a sandbox switched off, an MCP tool's
    /// other arguments). `description` is the card's message; a timeout and
    /// running in the background do not change what runs.
    private static func detail(command: String, input: [String: HookJSONValue]) -> String {
        let rest = input.filter { !["command", "description", "timeout", "run_in_background"].contains($0.key) }
        guard !rest.isEmpty else { return command }
        return command + "\n\n" + HookJSONValue.object(rest).rendered
    }

    /// Both verified vendors use the same documented output object. `nil`
    /// deliberately declines to decide so the vendor keeps its own prompt.
    static func response(for decision: AgentActionDecision?) -> String {
        response(forActionResponse: decision.map(AgentActionResponse.permission))
    }

    /// `acceptsPermissionUpdates` is true only for a vendor whose contract
    /// documents `updatedPermissions`; anywhere else an accepted rule is
    /// reduced to allowing this one request, never widened.
    static func response(forActionResponse response: AgentActionResponse?,
                         acceptsPermissionUpdates: Bool = false) -> String {
        let decision: AgentActionDecision
        var permissionUpdate: Any?
        var reason: AgentDenialReason?
        switch response {
        case .permission(let value)?:
            decision = value
        case .permissionAllowingRule(let rule)?:
            decision = .allow
            permissionUpdate = acceptsPermissionUpdates ? rule.entryObject : nil
        case .permissionDeniedWithReason(let value)?:
            decision = .deny
            reason = value
        default:
            return "{}"
        }
        let behavior: [String: Any]
        switch decision {
        case .allow:
            if let permissionUpdate {
                behavior = ["behavior": "allow", "updatedPermissions": [permissionUpdate]]
            } else {
                behavior = ["behavior": "allow"]
            }
        case .deny:
            // Every verified vendor documents `message` on a deny; Claude
            // Code reads it as the reason the call was refused.
            behavior = [
                "behavior": "deny",
                "message": denialMessage(reason),
            ]
        }
        let body: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": behavior,
            ],
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: body,
            options: [.sortedKeys, .withoutEscapingSlashes]
        ) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension PermissionRequestHookCodec {
    /// The deny message, with the user's own words when they gave any.
    static func denialMessage(_ reason: AgentDenialReason?) -> String {
        guard let reason else { return "Denied in Dev Island." }
        return "Denied in Dev Island. The user said: \(reason.text)"
    }
}

enum HookJSONValue: Decodable, Sendable {
    case object([String: HookJSONValue])
    case array([HookJSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: HookJSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([HookJSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    var objectValue: [String: HookJSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }

    var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    var rendered: String {
        guard JSONSerialization.isValidJSONObject(foundationValue),
              let data = try? JSONSerialization.data(
                withJSONObject: foundationValue,
                options: [.sortedKeys, .withoutEscapingSlashes]
              ) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The value as Foundation objects, for re-encoding a vendor entry.
    var jsonObject: Any { foundationValue }

    private var foundationValue: Any {
        switch self {
        case .object(let value): return value.mapValues(\.foundationValue)
        case .array(let value): return value.map(\.foundationValue)
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .null: return NSNull()
        }
    }
}
