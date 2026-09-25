import Foundation

/// Reduces Hermes' history-bearing stdin to the lifecycle fields consumed by
/// Dev Island. This target deliberately has no app, persistence or network code.
enum HermesHookPayload {
    static let maximumInputBytes = 32 * 1_024 * 1_024
    static let maximumOutputBytes = 16 * 1_024
    static let maximumSessionIDBytes = 256
    static let maximumCWDBytes = 4_096

    enum Event: String, Codable, CaseIterable {
        case sessionStart = "on_session_start"
        case turnStart = "pre_llm_call"
        case approvalRequest = "pre_approval_request"
        case approvalResponse = "post_approval_response"
        case turnEnd = "on_session_end"
        case sessionFinalize = "on_session_finalize"
    }

    private struct Envelope: Codable {
        var hookEventName: Event
        var sessionId: String
        var cwd: String?
        var extra: Outcome?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case sessionId = "session_id"
            case cwd, extra
        }
    }

    private struct Outcome: Codable {
        var completed: Bool?
        var failed: Bool?
        var interrupted: Bool?
        var surface: String?

        var isEmpty: Bool {
            completed == nil && failed == nil && interrupted == nil && surface == nil
        }
    }

    /// All output is encoded from this typed allowlist. Unknown keys are never
    /// copied, even when they are adjacent to an allowed field inside `extra`.
    static func filter(_ input: Data, event: String) -> Data? {
        guard !input.isEmpty, input.count <= maximumInputBytes,
              let expectedEvent = Event(rawValue: event),
              var envelope = try? JSONDecoder().decode(Envelope.self, from: input),
              envelope.hookEventName == expectedEvent,
              let session = boundedText(envelope.sessionId, maximumBytes: maximumSessionIDBytes)
        else { return nil }

        envelope.sessionId = session
        if let directory = envelope.cwd.flatMap({ boundedText($0, maximumBytes: maximumCWDBytes) }),
           directory.hasPrefix("/") {
            envelope.cwd = directory
        } else {
            envelope.cwd = nil
        }

        // Only smart approvals have distinct receiver semantics. Other
        // surfaces, including future vendor strings, need not cross loopback.
        if var extra = envelope.extra {
            extra.surface = extra.surface == "smart" ? "smart" : nil
            envelope.extra = extra.isEmpty ? nil : extra
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let output = try? encoder.encode(envelope), output.count <= maximumOutputBytes else {
            return nil
        }
        return output
    }

    private static func boundedText(_ value: String, maximumBytes: Int) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maximumBytes,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return trimmed
    }
}
