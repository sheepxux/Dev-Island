import Foundation

/// Decodes categorical lifecycle fields only. Hermes' original stdin can
/// contain prompts, conversation history, tool input and approval commands;
/// none of that content enters the normalized event or task persistence.
public struct HermesEvent: Decodable, Sendable {
    public enum Kind: String, Decodable, Sendable {
        case sessionStart = "on_session_start"
        case turnStart = "pre_llm_call"
        case approvalRequest = "pre_approval_request"
        case approvalResponse = "post_approval_response"
        case turnEnd = "on_session_end"
        case sessionFinalize = "on_session_finalize"
    }

    public struct Outcome: Decodable, Sendable {
        public let completed: Bool?
        public let failed: Bool?
        public let interrupted: Bool?
        public let surface: String?
    }

    public let hookEventName: Kind
    public let sessionId: String
    public let turnId: String?
    public let cwd: String?
    public let extra: Outcome?
    public let origin: LocalAgentRuntimeOrigin?

    public var normalized: LocalAgentEvent? {
        // Some legacy approval paths have only a session_key. It is not the
        // lifecycle session_id: never invent a session or attach by cwd.
        guard let id = LocalAgentEvent.validSessionId(sessionId) else { return nil }
        // An absent ID keeps legacy observers usable. A supplied invalid ID
        // must not silently downgrade a correlated event to unguarded state.
        let turn: String?
        // Hermes' legacy approval context uses an empty string for no turn.
        if let turnId, !turnId.isEmpty {
            guard turnId.utf8.count <= LocalAgentEvent.maximumGenerationIDBytes,
                  let valid = LocalAgentEvent.validSessionId(turnId),
                  !valid.unicodeScalars.contains(where: {
                      CharacterSet.illegalCharacters.contains($0)
                          || $0.properties.generalCategory == .format
                  }) else { return nil }
            turn = valid
        } else {
            turn = nil
        }
        return LocalAgentEvent(sessionId: id, cwd: cwd, generationId: turn,
            rejectsSupersededGenerationRestart: turn != nil, runtimeOrigin: origin, action: action)
    }

    private var action: LocalAgentEvent.Action {
        switch hookEventName {
        case .sessionStart, .turnStart:
            return .running
        case .approvalRequest:
            // Smart approval is an automatic model decision, not user input.
            guard extra?.surface != "smart" else { return .ignored }
            return .waiting(phase: "Needs approval", message: "Approval needed in Hermes Agent")
        case .approvalResponse:
            guard extra?.surface != "smart" else { return .ignored }
            return .running
        case .turnEnd:
            if extra?.interrupted == true { return .completed(phase: "Interrupted") }
            if extra?.failed == true { return .failed(phase: "Turn failed") }
            if extra?.completed == true { return .completed(phase: nil) }
            // Reduced legacy exit shapes do not prove success or failure.
            return .ignored
        case .sessionFinalize:
            return .sessionEnd
        }
    }
}
