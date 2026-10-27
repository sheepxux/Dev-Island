import Foundation

struct CodexNativeApprovalWireRequest {
    let method: String
    let params: CodexIPCValue

    static func make(_ entry: CodexNativeApproval, decision: CodexNativeApprovalDecision) -> Self? {
        guard entry.isCurrent, UUID(uuidString: entry.conversationID) != nil,
              let id = entry.requestID, let details = entry.details else { return nil }
        switch id {
        case .integer: break
        case .string(let value):
            guard !value.isEmpty, value.utf8.count <= 2_048,
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        default: return nil
        }
        let method: String
        switch (entry.kind, details) {
        case (.command, .command): method = "thread-follower-command-approval-decision"
        case (.fileChange, .fileChange): method = "thread-follower-file-approval-decision"
        default: return nil
        }
        return .init(method: method, params: .object([
            "conversationId": .string(entry.conversationID), "requestId": id,
            "decision": .string(decision == .allowOnce ? "accept" : "decline")
        ]))
    }
}
