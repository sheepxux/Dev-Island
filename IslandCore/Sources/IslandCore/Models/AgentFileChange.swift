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
    /// A longer line is cut to a window of this many characters. For a line
    /// that changed, the window is placed where the two versions differ.
    public static let maximumLineCharacters = 240
    /// One character can carry any number of combining marks, so a row is
    /// bounded in bytes as well.
    public static let maximumLineUTF8Bytes = 960
    /// Unchanged lines kept on each side of a change.
    public static let contextLines = 2
    public static let maximumPathCharacters = 256
    public static let maximumPathUTF8Bytes = 1_024
    /// Characters kept before the first difference in a long changed line.
    static let leadingContextCharacters = 40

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
    /// Separate edits in the request, and how many of them replace every
    /// occurrence of their old text rather than one. The lines show a single
    /// occurrence, so the card has to say when there may be more.
    public let editCount: Int
    public let editsReplacingEveryOccurrence: Int

    /// "+3 −1", the same notation the live activity line uses.
    public var summary: String {
        switch (addedCount, removedCount) {
        case (0, 0): return ""
        case (let added, 0): return "+\(added)"
        case (0, let removed): return "−\(removed)"
        case (let added, let removed): return "+\(added) −\(removed)"
        }
    }

    /// Every key a previewed input may carry. An input with any other key
    /// says something the preview cannot show (a repository and branch, a
    /// write mode, a notebook cell), so it gets no preview and the card
    /// prints the input itself.
    private static let recognizedKeys: Set<String> = [
        "file_path", "path", "old_string", "new_string", "edits", "content", "replace_all", "description",
    ]
    private static let recognizedEditKeys: Set<String> = ["old_string", "new_string", "replace_all"]

    private struct Hunk {
        let removed: [Substring]
        let added: [Substring]

        init(removed: [Substring], added: [Substring]) {
            self.removed = removed
            self.added = added
        }

        /// The two sides of one edit, or `nil` when rows of text could not
        /// show how they differ.
        init?(old: String, new: String) {
            // A row shows a line's text, not the break that ends it, so the
            // two sides must agree on one kind of break. An edit that turns
            // CRLF into LF changes every line and no row would say so.
            var breaks = Set<Character>()
            for text in [old, new] {
                for character in text where character.isNewline { breaks.insert(character) }
            }
            guard breaks.count <= 1 else { return nil }
            // A break at the end of one side only splits or joins a line.
            // It is kept as an empty last line, which is a row of its own.
            let endsDiffer = !old.isEmpty && !new.isEmpty
                && (old.last?.isNewline == true) != (new.last?.isNewline == true)
            self.init(removed: AgentFileChange.splitLines(old, keepingEmptyLastLine: endsDiffer),
                      added: AgentFileChange.splitLines(new, keepingEmptyLastLine: endsDiffer))
        }
    }

    /// Builds the preview from a tool's input object, by shape rather than
    /// by tool name, so every vendor that follows the same convention is
    /// covered: one path plus old and new text, a list of such edits, or the
    /// whole content. The preview stands in for the raw input on the card,
    /// so it is built only when it can account for all of that input:
    /// exactly one of the three shapes, and no key outside them. Anything
    /// else yields `nil`.
    init?(toolInput: [String: HookJSONValue], workingDirectory: String?) {
        guard toolInput.keys.allSatisfy(Self.recognizedKeys.contains) else { return nil }
        let paths = ["file_path", "path"].compactMap { toolInput[$0] }
        guard paths.count == 1, let rawPath = paths[0].stringValue,
              let location = Self.location(of: rawPath, workingDirectory: workingDirectory),
              let replacesAll = Self.flag(toolInput["replace_all"]) else { return nil }
        switch toolInput["description"] {
        case nil, .null?, .string?: break
        default: return nil
        }

        let hasEdits = toolInput["edits"] != nil
        let hasPair = toolInput["old_string"] != nil || toolInput["new_string"] != nil
        let hasContent = toolInput["content"] != nil
        guard [hasEdits, hasPair, hasContent].filter({ $0 }).count == 1 else { return nil }

        var hunks: [Hunk] = []
        var replacingEveryOccurrence = 0
        let kind: Kind
        if hasEdits {
            guard !replacesAll, case .array(let edits)? = toolInput["edits"], !edits.isEmpty else { return nil }
            kind = .edit
            for edit in edits {
                guard let object = edit.objectValue,
                      object.keys.allSatisfy(Self.recognizedEditKeys.contains),
                      let old = object["old_string"]?.stringValue,
                      let new = object["new_string"]?.stringValue,
                      let everyOccurrence = Self.flag(object["replace_all"]),
                      let hunk = Hunk(old: old, new: new) else { return nil }
                hunks.append(hunk)
                if everyOccurrence { replacingEveryOccurrence += 1 }
            }
        } else if hasPair {
            guard let old = toolInput["old_string"]?.stringValue,
                  let new = toolInput["new_string"]?.stringValue,
                  let hunk = Hunk(old: old, new: new) else { return nil }
            kind = .edit
            hunks.append(hunk)
            if replacesAll { replacingEveryOccurrence = 1 }
        } else {
            guard !replacesAll, let content = toolInput["content"]?.stringValue else { return nil }
            kind = .write
            hunks.append(Hunk(removed: [], added: Self.splitLines(content)))
        }

        var lines: [Line] = []
        var added = 0, removed = 0, hidden = 0
        // Rows are built only while there is room to show them; what does
        // not fit is counted, never rendered.
        var hasRoom: Bool { lines.count < Self.maximumLines }
        for (index, hunk) in hunks.enumerated() {
            // An edit quotes some unchanged text so the Agent can find its
            // place; what the two sides share at either end is context.
            // Lines are the same only when they are the same bytes: text
            // that merely looks or sorts the same is still a change.
            var prefix = 0
            while prefix < hunk.removed.count, prefix < hunk.added.count,
                  Self.identical(hunk.removed[prefix], hunk.added[prefix]) { prefix += 1 }
            var suffix = 0
            while suffix < hunk.removed.count - prefix, suffix < hunk.added.count - prefix,
                  Self.identical(hunk.removed[hunk.removed.count - 1 - suffix],
                                 hunk.added[hunk.added.count - 1 - suffix]) { suffix += 1 }
            let removedLines = hunk.removed[prefix..<(hunk.removed.count - suffix)]
            let addedLines = hunk.added[prefix..<(hunk.added.count - suffix)]
            // An edit none of whose rows would be marked as changed cannot
            // be shown as an edit; the card prints the input instead.
            guard kind == .write || !removedLines.isEmpty || !addedLines.isEmpty else { return nil }
            added += addedLines.count
            removed += removedLines.count

            if index > 0, hasRoom { lines.append(Line(change: .separator, text: "")) }
            for line in hunk.removed[max(0, prefix - Self.contextLines)..<prefix] where hasRoom {
                lines.append(Line(change: .context, text: Self.window(Self.cleaned(line), startingAt: 0)))
            }
            // The line a removed line became sits at the same distance from
            // the top of the change or from its bottom (the same place when
            // both sides have as many lines). Both rows of such a pair are
            // cut at the same place: where they differ.
            let shift = addedLines.count - removedLines.count
            var starts: [Int: Int] = [:]   // offset into addedLines -> window start
            for (offset, line) in removedLines.enumerated() {
                guard hasRoom else { hidden += 1; continue }
                let old = Self.cleaned(line)
                var start = 0, partner = offset
                for candidate in (shift == 0 ? [offset] : [offset, offset + shift])
                where (0..<addedLines.count).contains(candidate) {
                    let found = Self.differenceStart(old, Self.cleaned(addedLines[addedLines.startIndex + candidate]))
                    if found > start { (start, partner) = (found, candidate) }
                }
                if start > starts[partner] ?? 0 { starts[partner] = start }
                lines.append(Line(change: .removed, text: Self.window(old, startingAt: start)))
            }
            for (offset, line) in addedLines.enumerated() {
                guard hasRoom else { hidden += 1; continue }
                lines.append(Line(change: .added, text: Self.window(Self.cleaned(line), startingAt: starts[offset] ?? 0)))
            }
            let afterStart = hunk.removed.count - suffix
            for line in hunk.removed[afterStart..<min(hunk.removed.count, afterStart + Self.contextLines)] where hasRoom {
                lines.append(Line(change: .context, text: Self.window(Self.cleaned(line), startingAt: 0)))
            }
        }

        self.kind = kind
        self.fileName = location.fileName
        self.directory = location.directory
        self.lines = lines
        self.addedCount = added
        self.removedCount = removed
        self.hiddenLineCount = hidden
        self.editCount = hunks.count
        self.editsReplacingEveryOccurrence = replacingEveryOccurrence
    }

    /// An absent flag is off; anything but a Boolean is not understood.
    private static func flag(_ value: HookJSONValue?) -> Bool? {
        switch value {
        case nil: return false
        case .bool(let value)?: return value
        default: return nil
        }
    }

    /// The heading for a path: its last component, and its directory made
    /// relative to the session's working directory when it lies inside it.
    /// Control characters and over-long paths are refused rather than shown.
    static func location(of rawPath: String, workingDirectory: String?) -> (fileName: String, directory: String?)? {
        guard !rawPath.isEmpty, rawPath.utf8.count <= maximumPathUTF8Bytes,
              rawPath.count <= maximumPathCharacters,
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

    /// Every line ending counts once: LF, CR and CRLF alike, so a file with
    /// Windows line endings is previewed line by line.
    private static func splitLines(_ text: String, keepingEmptyLastLine: Bool = false) -> [Substring] {
        guard !text.isEmpty else { return [] }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // A trailing newline ends the last line; it is not one more empty line.
        if !keepingEmptyLastLine, lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    private static func identical(_ lhs: Substring, _ rhs: Substring) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    /// Tabs stay readable as spaces; other control and format characters
    /// must not reach the text renderer, where they could hide or reorder
    /// what is shown.
    private static func cleaned(_ line: Substring) -> String {
        String(String.UnicodeScalarView(line.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? " " : scalar
        }))
    }

    /// Bytes of shared text kept before the first difference, so that the
    /// difference itself always fits in the row.
    static let leadingContextUTF8Bytes = maximumLineUTF8Bytes / 4

    private static func fitsARow(_ line: String) -> Bool {
        line.utf8.count <= maximumLineUTF8Bytes && line.count <= maximumLineCharacters
    }

    /// Where two versions of a line first differ, less a little context.
    private static func differenceStart(_ old: String, _ new: String) -> Int {
        guard !fitsARow(old) || !fitsARow(new) else { return 0 }
        var shared = 0
        var index = old.startIndex
        for (lhs, rhs) in zip(old, new) {
            guard lhs.utf8.elementsEqual(rhs.utf8) else { break }
            shared += 1
            index = old.index(after: index)
        }
        var start = shared, bytes = 0
        while start > 0, shared - start < leadingContextCharacters {
            let previous = old.index(before: index)
            let size = old[previous].utf8.count
            guard bytes + size <= leadingContextUTF8Bytes else { break }
            bytes += size
            start -= 1
            index = previous
        }
        return start
    }

    /// At most `maximumLineCharacters` and `maximumLineUTF8Bytes` of the
    /// line from `start`, with an ellipsis on each side that was cut.
    private static func window(_ text: String, startingAt start: Int) -> String {
        var lower = text.index(text.startIndex, offsetBy: max(0, start), limitedBy: text.endIndex) ?? text.endIndex
        var upper = lower
        var characters = 0, bytes = 0
        func take(_ character: Character) -> Bool {
            let size = character.utf8.count
            guard characters < maximumLineCharacters, bytes + size <= maximumLineUTF8Bytes else { return false }
            characters += 1
            bytes += size
            return true
        }
        while upper < text.endIndex, take(text[upper]) { upper = text.index(after: upper) }
        // The rest of the line fit: spend what is left on the text before it.
        if upper == text.endIndex {
            while lower > text.startIndex, take(text[text.index(before: lower)]) { lower = text.index(before: lower) }
        }
        return (lower > text.startIndex ? "…" : "") + String(text[lower..<upper]) + (upper < text.endIndex ? "…" : "")
    }
}
