import Foundation

/// The most recent tool call a local agent reported for one live session,
/// reduced to three short display fragments ("Read", "sidebar.tsx",
/// "741 lines").
///
/// This is in-memory session state only. `AgentTask`'s Codable keys omit it
/// and the SQLite history never stores it, so a file name or command text
/// that was shown on the island disappears together with the live session
/// (the same lifetime as `SessionJumpContext`).
public struct AgentToolActivity: Hashable, Sendable {

    /// Whether the agent is still inside the call or has its result.
    public enum Stage: Hashable, Sendable {
        case started
        case finished
    }

    public static let maximumToolCharacters = 64
    public static let maximumToolBytes = 256
    public static let maximumSubjectCharacters = 96
    public static let maximumSubjectBytes = 384
    public static let maximumDetailCharacters = 48
    public static let maximumDetailBytes = 192

    /// Display name of the tool ("Read", "github: search").
    public let tool: String
    /// What the tool acted on: a file name, a command description, a query.
    public let subject: String?
    /// Result metadata available after the call ("741 lines", "+3 −1").
    public let detail: String?
    public let stage: Stage

    /// Bounded and whitespace-normalized; `nil` when the tool name is empty.
    public init?(tool: String, subject: String? = nil, detail: String? = nil, stage: Stage) {
        guard let tool = Self.fragment(
            tool,
            maximumCharacters: Self.maximumToolCharacters,
            maximumUTF8Bytes: Self.maximumToolBytes
        ) else { return nil }
        self.tool = tool
        self.subject = subject.flatMap {
            Self.fragment($0, maximumCharacters: Self.maximumSubjectCharacters,
                          maximumUTF8Bytes: Self.maximumSubjectBytes)
        }
        self.detail = detail.flatMap {
            Self.fragment($0, maximumCharacters: Self.maximumDetailCharacters,
                          maximumUTF8Bytes: Self.maximumDetailBytes)
        }
        self.stage = stage
    }

    /// "Read sidebar.tsx"
    public var headline: String {
        subject.map { "\(tool) \($0)" } ?? tool
    }

    /// "Read sidebar.tsx · 741 lines"
    public var summary: String {
        detail.map { "\(headline) · \($0)" } ?? headline
    }

    /// Collapse every run of whitespace and control characters to one space,
    /// trim, then cut at a grapheme boundary within both limits.
    static func fragment(
        _ raw: String,
        maximumCharacters: Int,
        maximumUTF8Bytes: Int
    ) -> String? {
        var collapsed = ""
        var pendingSpace = false
        for scalar in raw.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar) {
                pendingSpace = !collapsed.isEmpty
                continue
            }
            if pendingSpace {
                collapsed.append(" ")
                pendingSpace = false
            }
            collapsed.unicodeScalars.append(scalar)
            // A single fragment never needs more than the byte limit; stop
            // early so an oversized command string stays cheap to normalize.
            if collapsed.utf8.count > maximumUTF8Bytes { break }
        }
        return AgentActionTextPolicy.boundedNonempty(
            collapsed,
            maximumCharacters: maximumCharacters,
            maximumUTF8Bytes: maximumUTF8Bytes
        )
    }
}
