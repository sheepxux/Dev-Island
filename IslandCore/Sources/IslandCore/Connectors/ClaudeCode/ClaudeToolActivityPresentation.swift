import Foundation

/// The few `tool_input` fields worth a glance on the island. Decoding is
/// lenient on purpose: a tool whose input is not an object, or whose fields
/// have unexpected types, yields an empty summary instead of dropping the
/// whole lifecycle event.
public struct ClaudeToolInputSummary: Decodable, Hashable, Sendable {
    public var filePath: String?
    public var notebookPath: String?
    public var command: String?
    public var description: String?
    public var pattern: String?
    public var url: String?
    public var query: String?
    public var skill: String?
    public var subagentType: String?
    /// Only its line count is kept; the text itself is never retained.
    public var contentLineCount: Int?

    private enum CodingKeys: String, CodingKey {
        case filePath, notebookPath, command, description, pattern, url, query, skill, subagentType
        case content
    }

    public init(
        filePath: String? = nil, notebookPath: String? = nil, command: String? = nil,
        description: String? = nil, pattern: String? = nil, url: String? = nil,
        query: String? = nil, skill: String? = nil, subagentType: String? = nil,
        contentLineCount: Int? = nil
    ) {
        self.filePath = filePath
        self.notebookPath = notebookPath
        self.command = command
        self.description = description
        self.pattern = pattern
        self.url = url
        self.query = query
        self.skill = skill
        self.subagentType = subagentType
        self.contentLineCount = contentLineCount
    }

    public init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        filePath = container.leniently(.filePath)
        notebookPath = container.leniently(.notebookPath)
        command = container.leniently(.command)
        description = container.leniently(.description)
        pattern = container.leniently(.pattern)
        url = container.leniently(.url)
        query = container.leniently(.query)
        skill = container.leniently(.skill)
        subagentType = container.leniently(.subagentType)
        contentLineCount = container.leniently(.content).map(ClaudeToolActivityPresentation.lineCount)
    }
}

/// Result metadata from `tool_response`. Claude Code reports some results as
/// an object, others as plain text or content arrays; anything but an object
/// decodes to an empty summary.
public struct ClaudeToolResponseSummary: Decodable, Hashable, Sendable {
    /// Lines returned by `Read` (`file.numLines`), falling back to the file's
    /// total when the per-call count is absent.
    public var lineCount: Int?
    public var fileCount: Int?
    public var matchCount: Int?
    public var addedLineCount: Int?
    public var removedLineCount: Int?
    public var wasInterrupted: Bool?

    private enum CodingKeys: String, CodingKey {
        case file, numFiles, numLines, mode, structuredPatch, interrupted
    }

    private struct ReadFile: Decodable {
        var numLines: Int?
        var totalLines: Int?

        private enum CodingKeys: String, CodingKey { case numLines, totalLines }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            numLines = container.leniently(.numLines)
            totalLines = container.leniently(.totalLines)
        }
    }

    private struct PatchHunk: Decodable {
        var lines: [String]?

        private enum CodingKeys: String, CodingKey { case lines }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            lines = container.leniently(.lines)
        }
    }

    public init(
        lineCount: Int? = nil, fileCount: Int? = nil, matchCount: Int? = nil,
        addedLineCount: Int? = nil, removedLineCount: Int? = nil, wasInterrupted: Bool? = nil
    ) {
        self.lineCount = lineCount
        self.fileCount = fileCount
        self.matchCount = matchCount
        self.addedLineCount = addedLineCount
        self.removedLineCount = removedLineCount
        self.wasInterrupted = wasInterrupted
    }

    public init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        let file: ReadFile? = container.leniently(.file)
        lineCount = file?.numLines ?? file?.totalLines
        fileCount = container.leniently(.numFiles)
        let mode: String? = container.leniently(.mode)
        // Grep reports matching lines in content mode; its other modes and
        // Glob only count files.
        if mode == "content" {
            matchCount = container.leniently(.numLines)
        }
        if let hunks: [PatchHunk] = container.leniently(.structuredPatch) {
            var added = 0
            var removed = 0
            for line in hunks.flatMap({ $0.lines ?? [] }) {
                if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
            }
            addedLineCount = added
            removedLineCount = removed
        }
        wasInterrupted = container.leniently(.interrupted)
    }
}

private extension KeyedDecodingContainer {
    /// A missing key, a `null`, or a value of another type all read as `nil`.
    func leniently<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

/// Presentation only: turns one tool call into the short "what is Claude
/// doing" line the island shows. Raw tool identity and payloads stay intact
/// upstream; nothing here feeds a decision or persistent history.
enum ClaudeToolActivityPresentation {

    /// Tools whose `PreToolUse` the island answers synchronously. Their
    /// passive copy is lifecycle-only and never becomes an activity line.
    static let islandAnsweredTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    static func activity(
        toolName: String,
        input: ClaudeToolInputSummary?,
        response: ClaudeToolResponseSummary?,
        stage: AgentToolActivity.Stage
    ) -> AgentToolActivity? {
        let tool = ClaudeToolNamePresentation.displayName(toolName)
        let input = input ?? ClaudeToolInputSummary()
        let subject: String?
        var detail: String?

        switch toolName {
        case "Read", "Edit", "MultiEdit", "Write":
            subject = input.filePath.flatMap(fileName)
        case "NotebookEdit":
            subject = input.notebookPath.flatMap(fileName)
        case "Bash":
            // Claude's own one-line description is preferred over echoing a
            // command line that may embed arguments the user never typed; a
            // command shown instead has its obvious secrets masked.
            subject = input.description ?? input.command.flatMap(firstLine).map(CommandTextRedaction.redacted)
        case "Grep", "Glob":
            subject = input.pattern
        case "WebFetch":
            subject = input.url.flatMap { URL(string: $0)?.host ?? $0 }
        case "WebSearch":
            subject = input.query
        case "Task", "Agent":
            subject = input.description ?? input.subagentType
        case "Skill":
            subject = input.skill
        default:
            subject = input.filePath.flatMap(fileName) ?? input.description
                ?? input.pattern ?? input.query
        }

        switch toolName {
        case "Read":
            if stage == .finished { detail = response?.lineCount.map(lines) }
        case "Write":
            detail = input.contentLineCount.map(lines)
        case "Edit", "MultiEdit":
            if stage == .finished, let added = response?.addedLineCount,
               let removed = response?.removedLineCount, added + removed > 0 {
                detail = "+\(added) −\(removed)"
            }
        case "Grep":
            if stage == .finished {
                detail = response?.matchCount.map { count($0, "match", "matches") }
                    ?? response?.fileCount.map { count($0, "file", "files") }
            }
        case "Glob":
            if stage == .finished { detail = response?.fileCount.map { count($0, "file", "files") } }
        case "Bash":
            if stage == .finished, response?.wasInterrupted == true { detail = "interrupted" }
        default:
            break
        }

        return AgentToolActivity(tool: tool, subject: subject, detail: detail, stage: stage)
    }

    static func lineCount(_ content: String) -> Int {
        guard !content.isEmpty else { return 0 }
        var count = 1
        for byte in content.utf8 where byte == UInt8(ascii: "\n") { count += 1 }
        if content.utf8.last == UInt8(ascii: "\n") { count -= 1 }
        return count
    }

    private static func lines(_ value: Int) -> String { count(value, "line", "lines") }

    private static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        "\(value) \(value == 1 ? singular : plural)"
    }

    /// Only the last path component is ever shown; directories stay private
    /// to the terminal that owns the session.
    private static func fileName(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = (trimmed as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }

    private static func firstLine(_ command: String) -> String? {
        command.split(whereSeparator: \.isNewline).first.map(String.init)
    }
}
