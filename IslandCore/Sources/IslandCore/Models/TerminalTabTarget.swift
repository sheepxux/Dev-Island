import Foundation

/// The exact tab or pane a terminal session runs in, in the terminal's own
/// terms, so a task click can bring that tab forward and not merely the app.
///
/// Each case is an identifier the terminal itself put into the session's
/// environment, and each is used only with that terminal's own documented
/// way of focusing a session: a URL the terminal handles, or its bundled
/// command-line tool. Nothing here needs Automation (Apple Events) or
/// Accessibility permission.
///
/// Like the rest of `SessionJumpContext` these values are captured by the
/// managed hook, validated at the loopback boundary, and kept in memory only
/// while the session is live.
public enum TerminalTabTarget: Codable, Hashable, Sendable {
    /// iTerm2's `ITERM_SESSION_ID`, `w<window>t<tab>p<pane>:<UUID>`.
    case iTermSession(String)
    /// Warp's `WARP_FOCUS_URL`, `<scheme>://session/<32 hex>`, used verbatim.
    case warpSession(String)
    /// WezTerm's `WEZTERM_PANE` and the GUI socket in `WEZTERM_UNIX_SOCKET`.
    case wezTermPane(pane: Int, socketPath: String)
    /// kitty's `KITTY_WINDOW_ID`, the remote-control socket in
    /// `KITTY_LISTEN_ON`, and `KITTY_PID`. Present only when the user has
    /// given kitty a unix listen socket (`listen_on`) with remote control
    /// allowed; `allow_remote_control` alone creates no socket.
    case kittyWindow(window: Int, socketPath: String, processIdentifier: Int32)

    public static let iTermBundleIdentifier = "com.googlecode.iterm2"
    public static let wezTermBundleIdentifier = "com.github.wez.wezterm"
    public static let kittyBundleIdentifier = "net.kovidgoyal.kitty"
    /// Warp ships one bundle per channel: Stable, Preview and so on.
    public static let warpBundleIdentifierPrefix = "dev.warp.Warp"
    static let warpSchemes: Set<String> = ["warp", "warppreview", "warposs", "warpdev", "warplocal"]

    static let maximumSocketPathBytes = 900

    /// The values the hook reported, as headers. Every one is optional.
    struct Reported {
        var iTermSessionID: String?
        var warpFocusURL: String?
        var wezTermPane: String?
        var wezTermSocket: String?
        var kittyWindow: String?
        var kittyListenOn: String?
        var kittyProcess: String?
        /// `TERM`. kitty sets no `TERM_PROGRAM`; this is how it is known.
        var term: String?
        /// A fixed word when the shell runs inside GNU screen or Zellij.
        var multiplexer: String?
    }

    /// The terminal process the identifier itself names: kitty's
    /// `KITTY_PID`, or the pid in WezTerm's `gui-sock-<pid>`. iTerm2 and
    /// Warp name none.
    var hostProcessIdentifier: Int32? {
        switch self {
        case .kittyWindow(_, _, let processIdentifier):
            return processIdentifier
        case .wezTermPane(_, let socketPath):
            let name = URL(fileURLWithPath: socketPath).lastPathComponent
            guard name.hasPrefix("gui-sock-") else { return nil }
            let digits = name.dropFirst("gui-sock-".count)
            guard (1...9).contains(digits.utf8.count),
                  digits.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
            return Int32(digits)
        case .iTermSession, .warpSession:
            return nil
        }
    }

    /// A shell whose `TERM` is kitty's and that carries kitty's window and
    /// process ids runs in kitty, whatever started that kitty.
    static func isHostedByKitty(_ reported: Reported) -> Bool {
        reported.term == "xterm-kitty"
            && identifier(reported.kittyWindow) != nil
            && identifier(reported.kittyProcess) != nil
    }

    /// The target for a session hosted by `bundleIdentifier`, or `nil`.
    ///
    /// Only the identifier that belongs to the hosting terminal is read. A
    /// shell started from iTerm2 that then opens another terminal still
    /// carries iTerm2's variable, and it must not be believed there.
    init?(reported: Reported, hostBundleIdentifier bundleIdentifier: String?) {
        guard let bundleIdentifier else { return nil }
        if bundleIdentifier == Self.iTermBundleIdentifier {
            guard let id = reported.iTermSessionID, Self.isITermSessionID(id) else { return nil }
            self = .iTermSession(id)
        } else if bundleIdentifier.hasPrefix(Self.warpBundleIdentifierPrefix) {
            guard let url = reported.warpFocusURL, Self.isWarpFocusURL(url) else { return nil }
            self = .warpSession(url)
        } else if bundleIdentifier == Self.wezTermBundleIdentifier {
            guard let pane = Self.identifier(reported.wezTermPane),
                  let socket = Self.socketPath(reported.wezTermSocket) else { return nil }
            self = .wezTermPane(pane: pane, socketPath: socket)
        } else if bundleIdentifier == Self.kittyBundleIdentifier {
            // kitty only listens on a unix socket here; a TCP address is
            // not something to hand a window id to.
            guard let window = Self.identifier(reported.kittyWindow),
                  let listenOn = reported.kittyListenOn, listenOn.hasPrefix("unix:"),
                  let socket = Self.socketPath(String(listenOn.dropFirst(5))),
                  let process = Self.identifier(reported.kittyProcess), process > 1,
                  let pid = Int32(exactly: process) else { return nil }
            self = .kittyWindow(window: window, socketPath: socket, processIdentifier: pid)
        } else {
            return nil
        }
    }

    /// `w0t0p0:` then a UUID. iTerm2 uses only the UUID, but its URL handler
    /// needs the prefix and the colon to find it.
    static func isITermSessionID(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard value.utf8.count <= 64, parts.count == 2, UUID(uuidString: String(parts[1])) != nil else {
            return false
        }
        var rest = Substring(parts[0])
        for marker in ["w", "t", "p"] {
            guard rest.hasPrefix(marker) else { return false }
            rest = rest.dropFirst()
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard (1...6).contains(digits.count) else { return false }
            rest = rest.dropFirst(digits.count)
        }
        return rest.isEmpty
    }

    /// One of Warp's channel schemes, the fixed `session` host, and a
    /// 32-character lowercase hex id. Nothing else of a URL is accepted.
    static func isWarpFocusURL(_ value: String) -> Bool {
        guard value.utf8.count <= 64, let separator = value.range(of: "://session/") else { return false }
        let scheme = String(value[..<separator.lowerBound])
        let id = value[separator.upperBound...]
        return warpSchemes.contains(scheme) && id.utf8.count == 32
            && id.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// One to nine ASCII digits.
    static func identifier(_ raw: String?) -> Int? {
        guard let raw, (1...9).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return Int(raw)
    }

    /// An absolute, already-normal path without control characters. Whether
    /// it is a socket, and whose, is checked when it is about to be used.
    private static func socketPath(_ raw: String?) -> String? {
        guard let raw, raw.hasPrefix("/"), raw.utf8.count <= maximumSocketPathBytes,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              URL(fileURLWithPath: raw).standardizedFileURL.path == raw else { return nil }
        return raw
    }
}
