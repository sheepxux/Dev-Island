import Foundation

/// What a Codex session is doing, read from the records Codex itself writes
/// to its session log: the island's live line for Codex, which reports no
/// tool calls through Hooks. Presentation only, kept in memory while the
/// turn runs and never in history, notifications, logs or diagnostics.
///
/// Only a short label leaves a record: the kind of step Codex itself
/// classified (read, search, list), the first line of a command as written
/// (it can contain paths) with obvious secrets masked
/// (`CommandTextRedaction`), a file's or folder's last path component, an
/// MCP server and tool name, a search query (masked like a command), and
/// line or file counts. Command output, file contents, diffs, MCP arguments
/// and results, the session's working directory and the folders of files
/// read or edited are never kept.
enum CodexToolActivity {
    /// Bigger inputs are skipped rather than parsed.
    static let maximumArgumentBytes = 16 * 1_024
    static let maximumPatchBytes = 256 * 1_024
    static let maximumDiffBytes = 64 * 1_024
    static let maximumChanges = 64

    /// The CLI records a shell call when it is issued (`exec_command`).
    static func started(functionCall name: String?, namespace: Any?, arguments: Any?) -> AgentToolActivity? {
        guard name == "exec_command", isBuiltIn(namespace),
              let raw = arguments as? String, raw.utf8.count <= maximumArgumentBytes,
              let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let command = object["cmd"] as? String
        else { return nil }
        return AgentToolActivity(tool: "Bash", subject: commandLine(command), stage: .started)
    }

    /// The CLI's file edits (`apply_patch`): the first file the patch names.
    static func started(customToolCall name: String?, input: Any?) -> AgentToolActivity? {
        guard name == "apply_patch", let patch = input as? String,
              patch.utf8.count <= maximumPatchBytes else { return nil }
        var files: [String] = []
        var added = 0
        var removed = 0
        for line in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            for marker in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] where line.hasPrefix(marker) {
                if let name = fileName(String(line.dropFirst(marker.count))) { files.append(name) }
            }
            if line.hasPrefix("+"), !line.hasPrefix("+++") { added += 1 }
            if line.hasPrefix("-"), !line.hasPrefix("---") { removed += 1 }
        }
        guard let first = files.first else { return nil }
        return AgentToolActivity(tool: "Edit", subject: first, detail: editDetail(files: files.count,
            added: added, removed: removed), stage: .started)
    }

    /// The result of a call issued earlier: the same step, finished, or no
    /// step at all when the call was refused (it never ran, so it must not
    /// go on showing as the session's step).
    static func finished(_ activity: AgentToolActivity, output: Any?) -> AgentToolActivity? {
        let result = outcome(output)
        if result == .refused { return nil }
        return AgentToolActivity(tool: activity.tool, subject: activity.subject,
            detail: result == .interrupted ? "interrupted" : activity.detail, stage: .finished)
    }

    enum Outcome: Equatable { case ran, interrupted, refused }

    /// Codex writes a short header before a command's own output ("Wall
    /// time: …", "Process exited with code 0", "Output:" and then what the
    /// command printed). Only the header is read, so nothing a command
    /// printed can make it look interrupted or refused.
    ///
    /// A refusal has no output of the command's own. Codex words it as
    /// "Permission request denied by user" (older clients), or as its own
    /// failure to start the call, `exec_command failed for …: CreateProcess
    /// { message: "Rejected(\"Denied in Dev Island.\")" }`, alone or as the
    /// error of a failed script ("Script failed … Output: Script error: …").
    static func outcome(_ output: Any?) -> Outcome {
        guard let text = resultText(output), !text.hasPrefix("{") else { return .ran }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).prefix(16)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let header = lines.prefix { $0 != "output:" }
        for line in header {
            if line == "aborted by user" { return .interrupted }
            if isRefusal(line) { return .refused }
        }
        // A failed script's "output" is Codex's own error, not the command's.
        if header.first == "script failed" {
            let scriptError = lines.dropFirst(header.count + 1).prefix(3)
            if scriptError.contains(where: { $0.contains("exec_command failed for") && isRefusal($0) }) {
                return .refused
            }
        }
        return .ran
    }

    private static func isRefusal(_ line: String) -> Bool {
        line.contains("denied in dev island") || line.contains("rejected(")
            || line.contains("denied by user") || line.contains("rejected by user")
            || line.contains("declined by user")
    }

    /// A result is a string, or a short list of text parts; at most 4 KiB of
    /// it is looked at.
    private static func resultText(_ output: Any?) -> String? {
        if let text = output as? String { return String(text.prefix(4_096)) }
        guard let parts = output as? [[String: Any]] else { return nil }
        let text = parts.prefix(8).compactMap { $0["text"] as? String }.joined(separator: "\n")
        return text.isEmpty ? nil : String(text.prefix(4_096))
    }

    /// A step the desktop app records as declined never ran.
    static func isRefused(item: [String: Any]) -> Bool {
        guard let status = item["status"] as? String else { return false }
        return ["declined", "rejected", "denied"].contains(status.lowercased())
    }

    /// The desktop app records each step once it has finished.
    static func finished(item: [String: Any]) -> AgentToolActivity? {
        switch item["type"] as? String {
        case "CommandExecution", "command_execution":
            return command(item)
        case "McpToolCall", "mcp_tool_call":
            guard let server = plain(item["server"]), let tool = plain(item["tool"]) else { return nil }
            return AgentToolActivity(tool: "\(server): \(tool)", stage: .finished)
        case "FileChange", "file_change":
            return fileChange(item["changes"])
        case "WebSearch", "web_search":
            guard let query = item["query"] as? String else { return nil }
            return AgentToolActivity(tool: "WebSearch", subject: CommandTextRedaction.redacted(query),
                                     stage: .finished)
        default:
            return nil
        }
    }

    // MARK: - Steps

    /// Codex classifies each command (`parsed_cmd`): a read names its file,
    /// a search its query, a listing its folder. Anything else, or a command
    /// that mixes kinds, shows as the command itself.
    private static func command(_ item: [String: Any]) -> AgentToolActivity? {
        let parsed = (item["parsed_cmd"] as? [[String: Any]])?.prefix(16) ?? []
        let kinds = Set(parsed.compactMap { $0["type"] as? String })
        if kinds.count == 1, let first = parsed.first {
            switch kinds.first {
            case "read":
                let name = (first["name"] as? String).flatMap(fileName)
                    ?? (first["path"] as? String).flatMap(fileName)
                if let name { return AgentToolActivity(tool: "Read", subject: name, stage: .finished) }
            case "search":
                // A query is part of the command, masked like the rest of it.
                if let query = first["query"] as? String {
                    return AgentToolActivity(tool: "Search", subject: CommandTextRedaction.redacted(query),
                                             stage: .finished)
                }
            case "list_files":
                let folder = (first["path"] as? String).flatMap(fileName)
                return AgentToolActivity(tool: "List", subject: folder, stage: .finished)
            default:
                break
            }
        }
        guard let line = shellCommand(item["command"]) else { return nil }
        let failed = (item["status"] as? String) == "failed"
        return AgentToolActivity(tool: "Bash", subject: commandLine(line),
            detail: failed ? "failed" : nil, stage: .finished)
    }

    private static func fileChange(_ changes: Any?) -> AgentToolActivity? {
        guard let changes = changes as? [String: Any], !changes.isEmpty,
              changes.count <= maximumChanges else { return nil }
        let paths = changes.keys.sorted()
        guard let first = paths.first.flatMap(fileName) else { return nil }
        var added = 0
        var removed = 0
        if paths.count == 1, let change = changes[paths[0]] as? [String: Any],
           let diff = change["unified_diff"] as? String, diff.utf8.count <= maximumDiffBytes {
            for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
                if line.hasPrefix("+"), !line.hasPrefix("+++") { added += 1 }
                if line.hasPrefix("-"), !line.hasPrefix("---") { removed += 1 }
            }
        }
        return AgentToolActivity(tool: "Edit", subject: first,
            detail: editDetail(files: paths.count, added: added, removed: removed), stage: .finished)
    }

    private static func editDetail(files: Int, added: Int, removed: Int) -> String? {
        if files > 1 { return "\(files) files" }
        return added + removed > 0 ? "+\(added) −\(removed)" : nil
    }

    // MARK: - Text

    /// A login shell's script (`zsh -lc "…"`) is the command; otherwise the
    /// arguments joined.
    private static func shellCommand(_ raw: Any?) -> String? {
        if let text = raw as? String { return text }
        guard let argv = raw as? [String], !argv.isEmpty, argv.count <= 64 else { return nil }
        if argv.count >= 3, ["-lc", "-c", "-ilc", "-lic"].contains(argv[1]),
           argv[0].hasSuffix("sh") { return argv[2] }
        return argv.joined(separator: " ")
    }

    /// The first line, with obvious secrets masked before it is cut short.
    static func commandLine(_ command: String) -> String? {
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return CommandTextRedaction.redacted(trimmed)
    }

    /// Only a path's last component is ever shown.
    private static func fileName(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "." else { return nil }
        let name = (trimmed as NSString).lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    /// A short identifier: no spaces or control characters.
    private static func plain(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.utf8.count <= 128,
              text.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0)
                  && !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return text
    }

    /// Built-in tools carry no namespace or `functions`; a different
    /// namespace cannot impersonate the shell.
    private static func isBuiltIn(_ namespace: Any?) -> Bool {
        guard let namespace, !(namespace is NSNull) else { return true }
        return namespace as? String == "functions"
    }
}
