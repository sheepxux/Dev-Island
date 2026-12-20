import Foundation

/// Puts Dev Island in Claude Code's `statusLine` setting, and takes it out
/// again, so that the limits Claude Code reports there reach the island.
///
/// Claude Code has one status line command. It hands that command a JSON
/// document on stdin after every response, and the 5-hour and weekly limits
/// are in it; there is no other documented place to read them without the
/// user's credentials. So Dev Island has to be that command.
///
/// How the setting is changed and put back is the same for every tool with
/// such a command, and is in `StatusLineCommandInstaller`. For Claude Code:
/// only the user's own `~/.claude/settings.json` is touched, and only
/// `statusLine.command` in it; `padding`, `refreshInterval` and every other
/// key stay. A status line set by a project or by managed settings takes
/// precedence in Claude Code and is left alone.
public enum ClaudeStatusLineInstaller {
    public typealias State = StatusLineCommandInstaller.State
    public typealias EditError = StatusLineCommandInstaller.EditError

    private static let installer = StatusLineCommandInstaller(.claudeCode)

    static var route: String { installer.route }
    static let event = StatusLineCommandInstaller.event
    static var marker: String { installer.marker }
    static let key = StatusLineCommandInstaller.key
    static let maximumOriginalBytes = StatusLineCommandInstaller.maximumOriginalBytes

    public static var defaultSettingsURL: URL { installer.defaultSettingsURL }

    static func relayInvocation(port: Int = LocalHooksInstaller.defaultPort) -> String {
        installer.relayInvocation(port: port)
    }

    /// The whole command when Dev Island's is the only status line.
    static func ownCommand(port: Int = LocalHooksInstaller.defaultPort) -> String {
        installer.ownCommand(port: port)
    }

    static func wrapperPrefix(port: Int = LocalHooksInstaller.defaultPort) -> String {
        installer.wrapperPrefix(port: port)
    }

    /// The user's command wrapped so that it still runs exactly as before.
    static func wrappingCommand(_ original: String, port: Int = LocalHooksInstaller.defaultPort) -> String? {
        installer.wrappingCommand(original, port: port)
    }

    /// The user's command inside a wrapper Dev Island wrote, or `nil` when
    /// the command is not exactly such a wrapper.
    static func original(inWrapping command: String, port: Int = LocalHooksInstaller.defaultPort) -> String? {
        installer.original(inWrapping: command, port: port)
    }

    public static func state(settingsURL: URL? = nil) -> State {
        installer.state(settingsURL: settingsURL)
    }

    static func state(of value: Any?) -> State {
        installer.state(of: value)
    }

    /// Idempotent. Throws, and changes nothing, when the file cannot be read
    /// or the status line is one Dev Island should not touch.
    public static func install(settingsURL: URL? = nil) throws {
        try installer.install(settingsURL: settingsURL)
    }

    /// Idempotent. Puts the user's own command back, or removes the setting
    /// Dev Island added. A status line that is not Dev Island's is left as
    /// it is.
    public static func uninstall(settingsURL: URL? = nil) throws {
        try installer.uninstall(settingsURL: settingsURL)
    }

    static func shellQuoted(_ text: String) -> String {
        StatusLineCommandInstaller.shellQuoted(text)
    }

    static func shellUnquoted(_ word: String) -> String? {
        StatusLineCommandInstaller.shellUnquoted(word)
    }
}
