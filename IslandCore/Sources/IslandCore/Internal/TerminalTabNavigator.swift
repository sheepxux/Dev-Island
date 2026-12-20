import AppKit
import Darwin
import Foundation

/// Brings forward the exact tab or pane a terminal session runs in, using
/// only what the terminal itself offers for that: a URL it handles (iTerm2,
/// Warp) or the command-line tool inside its own bundle (WezTerm, kitty).
///
/// No Automation (Apple Events) or Accessibility permission is involved, no
/// shell is used, and no second copy of a terminal is asked for. The URL
/// steps go to the bundle of the running terminal, where Launch Services
/// picks the receiving process (and would start the app again if it exited
/// in that instant); the tool steps talk to the control socket the hook
/// reported, matched against the running process's id.
///
/// Selection is best effort. Whatever happens here, the caller still
/// activates the terminal app, exactly as it did before. WezTerm selects
/// the tab inside its own window but has no way to raise that window, so
/// with several WezTerm windows the one that comes forward may be another.
enum TerminalTabNavigator {
    /// The running terminal a step would be addressed to.
    struct Host: Equatable, Sendable {
        let bundleIdentifier: String
        let processIdentifier: Int32
        let bundleURL: URL?
        /// `CFBundleShortVersionString` of that bundle.
        var version: String?
        /// URL schemes the bundle declares, lowercased.
        var urlSchemes: Set<String> = []
    }

    enum Step: Equatable {
        /// A URL the terminal handles, delivered to that very app.
        case openURL(URL)
        /// The terminal's own tool, by its name inside the bundle, with the
        /// socket it will talk to.
        case run(tool: String, arguments: [String], environment: [String: String], socketPath: String)
    }

    static let timeout: TimeInterval = 2.0
    private static let maximumOutputBytes = 4 * 1_024
    /// iTerm2 handles `iterm2:reveal` from this version on.
    static let minimumITermVersion = [3, 5]

    /// What to do for `target` in `host`, or `nil` when the terminal that is
    /// running is not the one the identifier came from, or cannot do it.
    static func step(for target: TerminalTabTarget, host: Host) -> Step? {
        switch target {
        case .iTermSession(let id):
            guard host.bundleIdentifier == TerminalTabTarget.iTermBundleIdentifier,
                  TerminalTabTarget.isITermSessionID(id),
                  isAtLeast(host.version, minimumITermVersion),
                  host.urlSchemes.contains("iterm2") else { return nil }
            // The handler matches the path "reveal" with no slashes after
            // the scheme, and wants the whole `w0t0p0:UUID` value.
            var components = URLComponents()
            components.scheme = "iterm2"
            components.path = "reveal"
            components.queryItems = [URLQueryItem(name: "sessionid", value: id)]
            return components.url.map(Step.openURL)

        case .warpSession(let focusURL):
            // Each Warp channel has its own scheme; the URL goes only to a
            // running Warp that declares the scheme it was issued with.
            guard host.bundleIdentifier.hasPrefix(TerminalTabTarget.warpBundleIdentifierPrefix),
                  TerminalTabTarget.isWarpFocusURL(focusURL),
                  let url = URL(string: focusURL), let scheme = url.scheme?.lowercased(),
                  host.urlSchemes.contains(scheme) else { return nil }
            return .openURL(url)

        case .wezTermPane(let pane, let socketPath):
            // The GUI names its socket after its own process, so a socket
            // from before a restart never matches the terminal running now.
            guard host.bundleIdentifier == TerminalTabTarget.wezTermBundleIdentifier, pane >= 0,
                  URL(fileURLWithPath: socketPath).lastPathComponent == "gui-sock-\(host.processIdentifier)"
            else { return nil }
            return .run(
                tool: "wezterm",
                arguments: ["cli", "--no-auto-start", "activate-pane", "--pane-id", String(pane)],
                environment: ["WEZTERM_UNIX_SOCKET": socketPath],
                socketPath: socketPath
            )

        case .kittyWindow(let window, let socketPath, let processIdentifier):
            // Window ids start again with every kitty process.
            guard host.bundleIdentifier == TerminalTabTarget.kittyBundleIdentifier, window >= 0,
                  processIdentifier == host.processIdentifier else { return nil }
            // A password file in kitty's config directory would make kitten
            // insist on a key this child never has; the plain form is what
            // a socket with remote control allowed accepts.
            return .run(
                tool: "kitten",
                arguments: ["@", "--to", "unix:" + socketPath, "--use-password=never",
                            "focus-window", "--match", "id:\(window)"],
                environment: [:],
                socketPath: socketPath
            )
        }
    }

    /// The live host for a running application.
    @MainActor
    static func host(for application: NSRunningApplication) -> Host? {
        guard let bundleIdentifier = application.bundleIdentifier, !application.isTerminated else { return nil }
        let information = application.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary }
        let schemes = (information?["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
            .map { $0.lowercased() }
        return Host(
            bundleIdentifier: bundleIdentifier,
            processIdentifier: application.processIdentifier,
            bundleURL: application.bundleURL,
            version: information?["CFBundleShortVersionString"] as? String,
            urlSchemes: Set(schemes)
        )
    }

    /// Select the session's tab in `host`. `false` when there was nothing
    /// to do or it did not work; the caller activates the app either way.
    @MainActor
    static func select(
        _ context: SessionJumpContext,
        host: Host,
        isCancelled: @escaping @Sendable () -> Bool
    ) async -> Bool {
        guard !isCancelled(), let target = context.terminalTab,
              let step = step(for: target, host: host) else { return false }
        switch step {
        case .openURL(let url):
            return await open(url, in: host)
        case .run(let tool, let arguments, let environment, let socketPath):
            guard let bundleURL = host.bundleURL else { return false }
            return await Task.detached(priority: .userInitiated) {
                run(tool: tool, in: bundleURL, arguments: arguments, environment: environment,
                    socketPath: socketPath, isCancelled: isCancelled)
            }.value
        }
    }

    /// Hand the URL to the running terminal's bundle, never to whatever
    /// else may have registered the scheme, and without asking for a new
    /// instance.
    @MainActor
    private static func open(_ url: URL, in host: Host) async -> Bool {
        // A fresh lookup: the cached list still shows a process that exited
        // earlier in this turn of the run loop.
        guard let applicationURL = host.bundleURL,
              let live = NSRunningApplication(processIdentifier: host.processIdentifier),
              !live.isTerminated else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        configuration.promptsUserIfNeeded = false
        do {
            let application = try await NSWorkspace.shared.open(
                [url], withApplicationAt: applicationURL, configuration: configuration
            )
            return application.processIdentifier == host.processIdentifier
        } catch {
            return false
        }
    }

    /// Run the terminal's own tool from inside its bundle through the shared
    /// bounded runner: argument-only, a fixed small environment, a deadline,
    /// and the socket checked to be a socket of the current user.
    static func run(
        tool: String,
        in bundleURL: URL,
        arguments: [String],
        environment: [String: String],
        socketPath: String,
        timeout: TimeInterval = timeout,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> Bool {
        guard !isCancelled(), isOwnSocket(socketPath),
              let executable = validatedTool(tool, in: bundleURL) else { return false }
        guard let result = BoundedChildProcess.run(
            executableURL: executable,
            arguments: arguments,
            environment: childEnvironment().merging(environment) { _, specific in specific },
            outputLimit: maximumOutputBytes,
            timeout: timeout,
            isCancelled: isCancelled
        ) else { return false }
        return !result.timedOut && !result.exceededOutputLimit && result.exitCode == 0 && !isCancelled()
    }

    /// A socket that exists and belongs to the current user.
    static func isOwnSocket(_ path: String) -> Bool {
        var information = stat()
        guard path.hasPrefix("/"), lstat(path, &information) == 0 else { return false }
        return (information.st_mode & S_IFMT) == S_IFSOCK && information.st_uid == geteuid()
    }

    /// `Contents/MacOS/<tool>` of the terminal's bundle: a regular
    /// executable owned by root or the current user that no one else can
    /// write, and that really lies inside that bundle.
    static func validatedTool(_ tool: String, in bundleURL: URL) -> URL? {
        guard !tool.isEmpty, tool.utf8.allSatisfy({ ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D }) else { return nil }
        let directory = bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath()
        let concrete = directory.appendingPathComponent(tool).resolvingSymlinksInPath()
        guard concrete.path.hasPrefix(directory.path + "/"), concrete.path.utf8.count <= 4_096 else { return nil }
        var information = stat()
        guard lstat(concrete.path, &information) == 0,
              (information.st_mode & S_IFMT) == S_IFREG,
              information.st_uid == 0 || information.st_uid == geteuid(),
              (information.st_mode & 0o022) == 0,
              (information.st_mode & 0o111) != 0 else { return nil }
        return concrete
    }

    /// The terminal's tool is the user's own program and finds its runtime
    /// files through HOME, so that is kept; nothing else is inherited.
    private static func childEnvironment(
        parent: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var result = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
        ]
        for key in ["HOME", "LANG", "LC_ALL", "LC_CTYPE"] {
            guard let value = parent[key], !value.isEmpty, value.utf8.count <= 1_024,
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { continue }
            result[key] = value
        }
        return result
    }

    /// Compares the leading numeric components: "3.5.11" and "3.6" are at
    /// least 3.5; "3.4.23", an empty or a non-numeric version are not.
    static func isAtLeast(_ version: String?, _ minimum: [Int]) -> Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").prefix(minimum.count).map { part -> Int? in
            let digits = part.prefix { $0.isASCII && $0.isNumber }
            return digits.isEmpty ? nil : Int(digits)
        }
        guard parts.count == minimum.count, !parts.contains(nil) else { return false }
        for (have, need) in zip(parts.compactMap { $0 }, minimum) where have != need {
            return have > need
        }
        return true
    }
}
