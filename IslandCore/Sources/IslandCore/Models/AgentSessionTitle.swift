import Foundation

/// What the island calls a live session: the name the user gave it in the
/// Agent (`/rename`, `--name`), or else the first line of the first prompt
/// the island saw.
///
/// Memory-only, like the current tool activity. The task's persisted
/// `title` stays the project folder, so prompt text never reaches history,
/// exports, diagnostics, logs or notifications, and it is gone when the
/// session ends.
public struct AgentSessionTitle: Hashable, Sendable {
    public enum Origin: Hashable, Sendable {
        /// Set by the user in the Agent; replaces any earlier title.
        case named
        /// Taken from a prompt; only fills a session that has no title yet.
        case prompt
    }

    public static let maximumCharacters = 80
    public static let maximumUTF8Bytes = 320
    /// Only the start of a prompt is read; the rest is never examined.
    static let maximumScannedUTF8Bytes = 16_384

    /// Replies that say nothing about the work.
    private static let contentFreePrompts: Set<String> = [
        "continue", "continue.", "go on", "继续", "继续。",
    ]

    public let text: String
    public let origin: Origin

    public init?(named raw: String?) {
        guard let raw,
              let text = Self.displayable(Self.prefix(raw).split(whereSeparator: \.isNewline).first.map(String.init))
        else { return nil }
        self.text = text
        self.origin = .named
    }

    /// The first line of the prompt that the user wrote. Pasted blocks are
    /// skipped, and a prompt the Agent wrote itself (one that opens with a
    /// tag, such as a background task report), a bare slash command or a
    /// bare "continue" gives no title.
    public init?(prompt raw: String?) {
        guard let raw else { return nil }
        var insidePaste = false
        var firstLine: String?
        for line in Self.prefix(raw).split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("</pasted_content") {
                insidePaste = false
                continue
            }
            if trimmed.hasPrefix("<pasted_content") {
                insidePaste = true
                continue
            }
            guard !insidePaste, !trimmed.isEmpty else { continue }
            firstLine = trimmed
            break
        }
        guard let firstLine,
              !firstLine.hasPrefix("<"),
              !(firstLine.hasPrefix("/") && !firstLine.contains(where: \.isWhitespace)),
              !Self.contentFreePrompts.contains(firstLine.lowercased()),
              let text = Self.displayable(firstLine) else { return nil }
        self.text = text
        self.origin = .prompt
    }

    /// The title after `incoming` arrives: a name replaces anything, a
    /// prompt only fills a gap, so a row does not change under the pointer
    /// with every turn.
    public static func merging(_ current: AgentSessionTitle?, with incoming: AgentSessionTitle?) -> AgentSessionTitle? {
        guard let incoming else { return current }
        switch incoming.origin {
        case .named: return incoming
        case .prompt: return current ?? incoming
        }
    }

    /// The start of the prompt, cut between characters. A line the cut went
    /// through is incomplete and is dropped, unless it is the only line, in
    /// which case it is far longer than a title and gets its ellipsis.
    private static func prefix(_ raw: String) -> Substring {
        let utf8 = raw.utf8
        guard utf8.count > maximumScannedUTF8Bytes else { return raw[...] }
        var end = utf8.index(utf8.startIndex, offsetBy: maximumScannedUTF8Bytes)
        // Step back off continuation bytes, then to a whole character.
        while end > utf8.startIndex, utf8[end] & 0xC0 == 0x80 { utf8.formIndex(before: &end) }
        let window = raw[..<raw.rangeOfComposedCharacterSequence(at: end).lowerBound]
        guard let lastBreak = window.lastIndex(where: \.isNewline) else { return window }
        return window[..<lastBreak]
    }

    /// One line of plain text: no control, bidirectional or zero-width
    /// characters, runs of white space collapsed, and an ellipsis where it
    /// was cut.
    private static func displayable(_ line: String?) -> String? {
        guard let line else { return nil }
        let scalars = line.unicodeScalars.map { scalar -> Unicode.Scalar in
            if CharacterSet.controlCharacters.contains(scalar)
                || (0x200B...0x200F).contains(scalar.value)
                || (0x202A...0x202E).contains(scalar.value)
                || (0x2066...0x2069).contains(scalar.value)
                || scalar.value == 0xFEFF {
                return " "
            }
            return scalar
        }
        let collapsed = String(String.UnicodeScalarView(scalars))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        let bounded = AgentActionTextPolicy.bounded(
            collapsed, maximumCharacters: maximumCharacters, maximumUTF8Bytes: maximumUTF8Bytes
        )
        guard bounded.count < collapsed.count else { return bounded }
        let room = AgentActionTextPolicy.bounded(
            collapsed, maximumCharacters: maximumCharacters - 1, maximumUTF8Bytes: maximumUTF8Bytes - 3
        )
        return room.trimmingCharacters(in: .whitespaces) + "…"
    }
}
