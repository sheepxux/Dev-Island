import Foundation

/// A bounded, display-only preview of the file edit an Agent is asking to
/// make: which file, and what would be removed and added.
///
/// It is derived from the same tool input the approval request already
/// carries as text, so it adds no data flow of its own. The file on disk is
/// never read: an edit names its own old and new text, which is enough to
/// show what changes without knowing where in the file it sits. Like the
/// request it belongs to, the preview lives in memory only.
public struct AgentFileChange: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// Replaces part of an existing file.
        case edit
        /// Writes the whole file, new or existing.
        case write
    }

    public struct Line: Hashable, Sendable {
        public enum Change: String, Hashable, Sendable {
            case removed
            case added
            /// Unchanged text shown around a change for orientation.
            case context
            /// Stands between two separate edits to the same file.
            case separator
        }

        public let change: Change
        public let text: String
    }

    /// Lines shown before the preview says how many more there are.
    public static let maximumLines = 160
    /// A line longer than this is cut; the request's own text keeps it all.
    public static let maximumLineCharacters = 240
    /// Unchanged lines kept on each side of a change.
    public static let contextLines = 2
    public static let maximumPathCharacters = 256
    /// Edits read from one multi-edit request.
    public static let maximumEdits = 32

    public let kind: Kind
    /// Last path component, for the heading.
    public let fileName: String
    /// Where the file is, relative to the session's directory when it is
    /// inside it. `nil` for a file at the top of that directory.
    public let directory: String?
    public let lines: [Line]
    /// Totals across the whole change, including lines not shown.
    public let addedCount: Int
    public let removedCount: Int
    /// Changed lines that did not fit under `maximumLines`.
    public let hiddenLineCount: Int

    /// "+3 −1", the same notation the live activity line uses.
    public var summary: String {
        switch (addedCount, removedCount) {
        case (0, 0): return ""
        case (let added, 0): return "+\(added)"
        case (0, let removed): return "−\(removed)"
        case (let added, let removed): return "+\(added) −\(removed)"
        }
    }

    /// Builds the preview from a tool's input object, by shape rather than
    /// by tool name, so every vendor that follows the same convention is
    /// covered: a path plus old and new text, a path plus a list of such
    /// edits, or a path plus the whole content. Anything else is not a file
    /// edit and yields `nil`.
    init?(toolInput: [String: HookJSONValue], workingDirectory: String?) {
        guard let rawPath = (toolInput["file_path"] ?? toolInput["notebook_path"] ?? toolInput["path"])?.stringValue,
              let location = Self.location(of: rawPath, workingDirectory: workingDirectory) else { return nil }

        var hunks: [(removed: [Substring], added: [Substring])] = []
        let kind: Kind
        if case .array(let edits)? = toolInput["edits"] {
            kind = .edit
            for edit in edits.prefix(Self.maximumEdits) {
                guard let object = edit.objectValue,
                      let old = object["old_string"]?.stringValue,
                      let new = object["new_string"]?.stringValue else { return nil }
                hunks.append((Self.splitLines(old), Self.splitLines(new)))
            }
            guard !hunks.isEmpty else { return nil }
        } else if let old = toolInput["old_string"]?.stringValue,
                  let new = toolInput["new_string"]?.stringValue {
            kind = .edit
            hunks.append((Self.splitLines(old), Self.splitLines(new)))
        } else if let content = (toolInput["content"] ?? toolInput["new_source"])?.stringValue {
            kind = .write
            hunks.append(([], Self.splitLines(content)))
        } else {
            return nil
        }

        var lines: [Line] = []
        var added = 0, removed = 0, hidden = 0
        for (index, hunk) in hunks.enumerated() {
            // An edit quotes some unchanged text so the Agent can find its
            // place; what the two sides share at either end is context.
            var prefix = 0
            while prefix < hunk.removed.count, prefix < hunk.added.count,
                  hunk.removed[prefix] == hunk.added[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < hunk.removed.count - prefix, suffix < hunk.added.count - prefix,
                  hunk.removed[hunk.removed.count - 1 - suffix] == hunk.added[hunk.added.count - 1 - suffix] { suffix += 1 }
            let removedLines = hunk.removed[prefix..<(hunk.removed.count - suffix)]
            let addedLines = hunk.added[prefix..<(hunk.added.count - suffix)]
            added += addedLines.count
            removed += removedLines.count

            var rows: [Line] = []
            if index > 0 { rows.append(Line(change: .separator, text: "")) }
            let before = hunk.removed[max(0, prefix - Self.contextLines)..<prefix]
            let afterStart = hunk.removed.count - suffix
            let after = hunk.removed[afterStart..<min(hunk.removed.count, afterStart + Self.contextLines)]
            rows += before.map { Line(change: .context, text: Self.clipped($0)) }
            rows += removedLines.map { Line(change: .removed, text: Self.clipped($0)) }
            rows += addedLines.map { Line(change: .added, text: Self.clipped($0)) }
            rows += after.map { Line(change: .context, text: Self.clipped($0)) }

            for row in rows {
                if lines.count < Self.maximumLines {
                    lines.append(row)
                } else if row.change == .removed || row.change == .added {
                    hidden += 1
                }
            }
        }

        self.kind = kind
        self.fileName = location.fileName
        self.directory = location.directory
        self.lines = lines
        self.addedCount = added
        self.removedCount = removed
        self.hiddenLineCount = hidden
    }

    /// The heading for a path: its last component, and its directory made
    /// relative to the session's working directory when it lies inside it.
    /// Control characters and over-long paths are refused rather than shown.
    static func location(of rawPath: String, workingDirectory: String?) -> (fileName: String, directory: String?)? {
        guard !rawPath.isEmpty, rawPath.count <= maximumPathCharacters,
              rawPath.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        var components = rawPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let fileName = components.popLast(), !fileName.isEmpty else { return nil }
        if let workingDirectory, rawPath.hasPrefix("/") {
            let base = workingDirectory.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if !base.isEmpty, components.count >= base.count, Array(components.prefix(base.count)) == base {
                components.removeFirst(base.count)
                return (fileName, components.isEmpty ? nil : components.joined(separator: "/"))
            }
        }
        guard !components.isEmpty else { return (fileName, nil) }
        // Outside the project the full directory is noise; its last two
        // components are enough to tell two files of the same name apart.
        let tail = components.suffix(2).joined(separator: "/")
        return (fileName, components.count > 2 ? "…/" + tail : (rawPath.hasPrefix("/") ? "/" + tail : tail))
    }

    private static func splitLines(_ text: String) -> [Substring] {
        guard !text.isEmpty else { return [] }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // A trailing newline ends the last line; it is not one more empty line.
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    private static func clipped(_ line: Substring) -> String {
        let cleaned = line.unicodeScalars.map { scalar -> Character in
            // Tabs stay readable as spaces; other control characters must
            // not reach the text renderer.
            if scalar == "\t" { return " " }
            return CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
        }
        let text = String(cleaned)
        guard text.count > maximumLineCharacters else { return text }
        return String(text.prefix(maximumLineCharacters)) + "…"
    }
}
