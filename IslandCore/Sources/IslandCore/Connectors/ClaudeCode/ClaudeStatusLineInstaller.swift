import Foundation

/// Puts Dev Island in Claude Code's `statusLine` setting, and takes it out
/// again, so that the limits Claude Code reports there reach the island.
///
/// Claude Code has one status line command. It hands that command a JSON
/// document on stdin after every response, and the 5-hour and weekly limits
/// are in it; there is no other documented place to read them without the
/// user's credentials. So Dev Island has to be that command.
///
/// - With no status line configured, the command is the launcher alone. It
///   prints a short line of the limits, because a configured status line
///   replaces part of Claude Code's own footer.
/// - With a status line already there, the command becomes a wrapper: stdin
///   is read once, a copy goes to the launcher in the background with its
///   output discarded, and the user's own command then runs on the same
///   input, in the same shell, with its output and exit status untouched.
///   Nothing waits on Dev Island, and if Dev Island or its launcher is gone
///   the user's status line still runs.
///
/// Only `statusLine.command` is changed; `padding`, `refreshInterval` and
/// every other key stay. Removal puts the original command back, taken out
/// of the wrapper itself, so nothing else has to be remembered.
///
/// Only the user's own `~/.claude/settings.json` is touched. A status line
/// set by a project or by managed settings takes precedence in Claude Code
/// and is left alone; sessions that use it report nothing here.
public enum ClaudeStatusLineInstaller {
    public enum State: Equatable, Sendable {
        /// No status line is configured.
        case absent
        /// The user's own command is there; it can be wrapped.
        case foreign
        /// Dev Island's command is there.
        case installed(wrapsExisting: Bool)
        /// It mentions Dev Island's relay but is not a line Dev Island
        /// wrote. Left alone.
        case modified
        /// A `statusLine` value Dev Island cannot wrap.
        case unsupported
        /// The settings file cannot be read as a JSON object.
        case unreadable
    }

    public enum EditError: LocalizedError, Equatable {
        case unreadableSettings
        case unsupportedStatusLine
        case modifiedStatusLine

        public var errorDescription: String? {
            switch self {
            case .unreadableSettings:
                "Claude Code's settings file could not be read. Nothing was changed."
            case .unsupportedStatusLine:
                "Claude Code's status line is set in a way Dev Island cannot wrap. Nothing was changed."
            case .modifiedStatusLine:
                "Claude Code's status line mentions Dev Island but was edited by hand. Nothing was changed."
            }
        }
    }

    static let route = "/usage/claude-code"
    static let event = "StatusLine"
    static let marker = "--route \(route)"
    static let key = "statusLine"
    static let maximumOriginalBytes = 8 * 1_024

    public static var defaultSettingsURL: URL { LocalAgentDescriptor.claudeCode.configURL }

    static func relayInvocation(port: Int = LocalHooksInstaller.defaultPort) -> String {
        "\(LocalHookLauncher.shellPath) --route \(route) --event \(event) --port \(port)"
    }

    /// The whole command when Dev Island's is the only status line.
    static func ownCommand(port: Int = LocalHooksInstaller.defaultPort) -> String {
        "\(relayInvocation(port: port)) 2>/dev/null || true"
    }

    static func wrapperPrefix(port: Int = LocalHooksInstaller.defaultPort) -> String {
        #"dev_island_in=$(cat); { printf '%s\n' "$dev_island_in" | "#
            + relayInvocation(port: port)
            + #"; } >/dev/null 2>&1 & printf '%s\n' "$dev_island_in" | eval "#
    }

    /// The user's command wrapped so that it still runs exactly as before.
    static func wrappingCommand(_ original: String, port: Int = LocalHooksInstaller.defaultPort) -> String? {
        guard isWrappable(original) else { return nil }
        return wrapperPrefix(port: port) + shellQuoted(original)
    }

    /// The user's command inside a wrapper Dev Island wrote, or `nil` when
    /// the command is not exactly such a wrapper.
    static func original(inWrapping command: String, port: Int = LocalHooksInstaller.defaultPort) -> String? {
        // Compared as bytes throughout. Swift compares strings by what they
        // look like, so a quote followed by a combining mark is not "a
        // quote" to it; the shell reads bytes.
        let prefix = Array(wrapperPrefix(port: port).utf8)
        let bytes = Array(command.utf8)
        guard bytes.starts(with: prefix),
              let original = shellUnquoted(String(decoding: bytes[prefix.count...], as: UTF8.self)),
              let rewrapped = wrappingCommand(original, port: port),
              sameBytes(rewrapped, command) else { return nil }
        return original
    }

    public static func state(settingsURL: URL? = nil) -> State {
        let url = settingsURL ?? defaultSettingsURL
        guard let snapshot = try? ManagedConfigFile.snapshotIfExists(at: url) else {
            return ManagedConfigFile.pathEntryExists(at: url) ? .unreadable : .absent
        }
        guard let root = (try? JSONSerialization.jsonObject(with: snapshot.data)) as? [String: Any] else {
            return .unreadable
        }
        return state(of: root[key])
    }

    static func state(of value: Any?) -> State {
        guard let value else { return .absent }
        guard let statusLine = value as? [String: Any],
              statusLine["type"] as? String == "command",
              let command = statusLine["command"] as? String else { return .unsupported }
        if sameBytes(command, ownCommand()) { return .installed(wrapsExisting: false) }
        if original(inWrapping: command) != nil { return .installed(wrapsExisting: true) }
        if containsBytes(command, marker) { return .modified }
        return isWrappable(command) ? .foreign : .unsupported
    }

    /// Idempotent. Throws, and changes nothing, when the file cannot be read
    /// or the status line is one Dev Island should not touch.
    public static func install(settingsURL: URL? = nil) throws {
        let url = settingsURL ?? defaultSettingsURL
        let original = try ManagedConfigFile.snapshotIfExists(at: url)
        var root = try root(from: original?.data)
        switch state(of: root[key]) {
        case .installed:
            return
        case .absent:
            root[key] = ["type": "command", "command": ownCommand()]
        case .foreign:
            guard var statusLine = root[key] as? [String: Any],
                  let command = statusLine["command"] as? String,
                  let wrapped = wrappingCommand(command) else { throw EditError.unsupportedStatusLine }
            statusLine["command"] = wrapped
            root[key] = statusLine
        case .modified:
            throw EditError.modifiedStatusLine
        case .unsupported:
            throw EditError.unsupportedStatusLine
        case .unreadable:
            throw EditError.unreadableSettings
        }
        try write(root, to: url, replacing: original)
    }

    /// Idempotent. Puts the user's own command back, or removes the setting
    /// Dev Island added. A status line that is not Dev Island's is left as
    /// it is.
    public static func uninstall(settingsURL: URL? = nil) throws {
        let url = settingsURL ?? defaultSettingsURL
        guard let original = try ManagedConfigFile.snapshotIfExists(at: url) else { return }
        var root = try root(from: original.data)
        switch state(of: root[key]) {
        case .installed(wrapsExisting: false):
            root.removeValue(forKey: key)
        case .installed(wrapsExisting: true):
            guard var statusLine = root[key] as? [String: Any],
                  let command = statusLine["command"] as? String,
                  let restored = self.original(inWrapping: command) else { return }
            statusLine["command"] = restored
            root[key] = statusLine
        case .modified:
            throw EditError.modifiedStatusLine
        case .absent, .foreign, .unsupported, .unreadable:
            return
        }
        try write(root, to: url, replacing: original)
    }

    // MARK: - Private

    private static func root(from data: Data?) throws -> [String: Any] {
        guard let data else { return [:] }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw EditError.unreadableSettings
        }
        return root
    }

    /// Fails when the file changed since it was read, rather than overwrite
    /// what Claude Code or the user wrote in between.
    private static func write(
        _ root: [String: Any],
        to url: URL,
        replacing original: ManagedConfigFile.Snapshot?
    ) throws {
        try HookConfigEditor.writeData(
            HookConfigEditor.serializedRoot(root, matching: original?.data),
            to: url,
            expecting: original.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent
        )
    }

    private static func isWrappable(_ command: String) -> Bool {
        !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && command.utf8.count <= maximumOriginalBytes
            && !command.unicodeScalars.contains { $0.value == 0 }
            && !containsBytes(command, marker)
    }

    private static func sameBytes(_ left: String, _ right: String) -> Bool {
        left.utf8.elementsEqual(right.utf8)
    }

    private static func containsBytes(_ text: String, _ part: String) -> Bool {
        Data(text.utf8).range(of: Data(part.utf8)) != nil
    }

    /// One single-quoted shell word. Inside single quotes the shell reads
    /// every character as itself, so only the quote needs care: it ends the
    /// word, adds an escaped quote, and opens the word again.
    ///
    /// Done one Unicode scalar at a time. A quote followed by a combining
    /// mark is a single character to Swift, and a search for "a quote" would
    /// step over it and leave it unescaped for the shell to act on.
    static func shellQuoted(_ text: String) -> String {
        var quoted = String.UnicodeScalarView()
        quoted.append("'")
        for scalar in text.unicodeScalars {
            if scalar == "'" {
                quoted.append(contentsOf: escapedQuote)
            } else {
                quoted.append(scalar)
            }
        }
        quoted.append("'")
        return String(quoted)
    }

    /// The text of one single-quoted word, or `nil` when the word is
    /// anything else: a quote inside it that is not the escaped form ends
    /// the word early, and what follows would be run.
    static func shellUnquoted(_ word: String) -> String? {
        let scalars = Array(word.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "'", scalars.last == "'" else { return nil }
        let inner = scalars[1..<(scalars.count - 1)]
        var restored = String.UnicodeScalarView()
        var index = inner.startIndex
        while index < inner.endIndex {
            if inner[index] == "'" {
                let end = index + escapedQuote.count
                guard end <= inner.endIndex, inner[index..<end].elementsEqual(escapedQuote) else { return nil }
                restored.append("'")
                index = end
            } else {
                restored.append(inner[index])
                index += 1
            }
        }
        return String(restored)
    }

    private static let escapedQuote = Array(#"'\''"#.unicodeScalars)
}
