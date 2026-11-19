import Darwin
import Foundation
import XCTest
@testable import IslandCore

/// A task click brings forward the exact tab of a terminal that names its
/// own tabs and can focus one without system permission: iTerm2 and Warp by
/// a URL they handle, WezTerm and kitty by the tool inside their bundle.
final class TerminalTabTargetTests: XCTestCase {
    private let uuid = "1B2C3D4E-5F60-4789-A0B1-C2D3E4F5A6B7"
    private let warpID = "0123456789abcdef0123456789abcdef"

    private func context(bundle: String? = nil, program: String? = nil, tmux: String? = nil, tmuxPane: String? = nil,
                         _ reported: TerminalTabTarget.Reported) -> SessionJumpContext? {
        SessionJumpContext(terminalBundleIdentifier: bundle, terminalProgram: program, tty: "ttys004",
                           tmuxEnvironment: tmux, tmuxPane: tmuxPane, reportedTab: reported)
    }

    func testEachTerminalsOwnIdentifierIsReadInThatTerminal() {
        XCTAssertEqual(
            context(bundle: "com.googlecode.iterm2", .init(iTermSessionID: "w0t2p1:\(uuid)"))?.terminalTab,
            .iTermSession("w0t2p1:\(uuid)")
        )
        XCTAssertEqual(
            context(program: "iTerm.app", .init(iTermSessionID: "w0t2p1:\(uuid)"))?.terminalTab,
            .iTermSession("w0t2p1:\(uuid)"), "TERM_PROGRAM alone identifies the terminal too"
        )
        XCTAssertEqual(
            context(bundle: "dev.warp.Warp-Preview", .init(warpFocusURL: "warppreview://session/\(warpID)"))?.terminalTab,
            .warpSession("warppreview://session/\(warpID)")
        )
        XCTAssertEqual(
            context(bundle: "com.github.wez.wezterm",
                    .init(wezTermPane: "7", wezTermSocket: "/Users/dev/.local/share/wezterm/gui-sock-4242"))?.terminalTab,
            .wezTermPane(pane: 7, socketPath: "/Users/dev/.local/share/wezterm/gui-sock-4242")
        )
        XCTAssertEqual(
            context(bundle: "net.kovidgoyal.kitty",
                    .init(kittyWindow: "3", kittyListenOn: "unix:/tmp/kitty-4242", kittyProcess: "4242"))?.terminalTab,
            .kittyWindow(window: 3, socketPath: "/tmp/kitty-4242", processIdentifier: 4242)
        )
    }

    func testAnIdentifierInheritedIntoAnotherTerminalIsNotBelieved() {
        // A shell started in iTerm2 that opened Ghostty still carries this.
        let everything = TerminalTabTarget.Reported(
            iTermSessionID: "w0t0p0:\(uuid)", warpFocusURL: "warp://session/\(warpID)",
            wezTermPane: "1", wezTermSocket: "/tmp/gui-sock-1",
            kittyWindow: "1", kittyListenOn: "unix:/tmp/kitty-1", kittyProcess: "55"
        )
        for bundle in ["com.mitchellh.ghostty", "com.apple.Terminal", "com.microsoft.VSCode"] {
            let context = context(bundle: bundle, everything)
            XCTAssertNotNil(context, bundle)
            XCTAssertNil(context?.terminalTab, bundle)
        }
        // Each terminal reads only its own.
        XCTAssertEqual(context(bundle: "net.kovidgoyal.kitty", everything)?.terminalTab,
                       .kittyWindow(window: 1, socketPath: "/tmp/kitty-1", processIdentifier: 55))
    }

    func testInsideTmuxTheTerminalsIdentifierIsStaleAndIgnored() {
        let reported = TerminalTabTarget.Reported(iTermSessionID: "w0t0p0:\(uuid)")
        XCTAssertNil(context(bundle: "com.googlecode.iterm2", tmux: "/tmp/tmux-501/default,734,2", tmuxPane: "%3",
                             reported)?.terminalTab)
        // Even a tmux hint that does not validate means the shell is in tmux.
        XCTAssertNil(context(bundle: "com.googlecode.iterm2", tmux: "garbage", reported)?.terminalTab)
        XCTAssertNil(context(bundle: "com.googlecode.iterm2", tmuxPane: "%3", reported)?.terminalTab)
    }

    func testInsideScreenOrZellijTheTerminalsIdentifierIsStaleToo() {
        for multiplexer in ["screen", "zellij", "screenzellij"] {
            XCTAssertNil(context(bundle: "com.googlecode.iterm2",
                                 .init(iTermSessionID: "w0t0p0:\(uuid)", multiplexer: multiplexer))?.terminalTab, multiplexer)
        }
        XCTAssertNotNil(context(bundle: "com.googlecode.iterm2",
                                .init(iTermSessionID: "w0t0p0:\(uuid)", multiplexer: ""))?.terminalTab)
        XCTAssertNotNil(context(bundle: "com.googlecode.iterm2", .init(iTermSessionID: "w0t0p0:\(uuid)"))?.terminalTab)
    }

    func testKittyIsKnownByItsOwnTermAndIdsWhateverStartedIt() {
        // kitty sets no TERM_PROGRAM, and started from a key binding it has
        // no bundle identifier in its environment either.
        let kitty = TerminalTabTarget.Reported(kittyWindow: "3", kittyListenOn: "unix:/tmp/kitty-900",
                                               kittyProcess: "900", term: "xterm-kitty")
        let bare = context(kitty)
        XCTAssertEqual(bare?.terminalBundleIdentifier, "net.kovidgoyal.kitty")
        XCTAssertEqual(bare?.terminalTab, .kittyWindow(window: 3, socketPath: "/tmp/kitty-900", processIdentifier: 900))

        // Started from an iTerm2 shell it inherits iTerm2's variables.
        var inherited = kitty
        inherited.iTermSessionID = "w0t0p0:\(uuid)"
        let fromITerm = context(bundle: "com.googlecode.iterm2", program: "iTerm.app", inherited)
        XCTAssertEqual(fromITerm?.terminalBundleIdentifier, "net.kovidgoyal.kitty")
        XCTAssertEqual(fromITerm?.terminalTab, .kittyWindow(window: 3, socketPath: "/tmp/kitty-900", processIdentifier: 900),
                       "not iTerm2's tab")

        // Without kitty's own TERM, kitty's ids alone prove nothing.
        var other = inherited
        other.term = "xterm-256color"
        XCTAssertEqual(context(bundle: "com.googlecode.iterm2", other)?.terminalTab, .iTermSession("w0t0p0:\(uuid)"))
        // A kitty variant that named itself keeps its own name.
        XCTAssertEqual(context(bundle: "net.kovidgoyal.kitty-quick-access", kitty)?.terminalBundleIdentifier,
                       "net.kovidgoyal.kitty-quick-access")
    }

    func testAnIdentifierNamesItsTerminalProcessWhenItCan() {
        XCTAssertEqual(TerminalTabTarget.wezTermPane(pane: 1, socketPath: "/Users/dev/.local/share/wezterm/gui-sock-4242").hostProcessIdentifier, 4242)
        XCTAssertNil(TerminalTabTarget.wezTermPane(pane: 1, socketPath: "/tmp/mux-sock").hostProcessIdentifier)
        XCTAssertNil(TerminalTabTarget.wezTermPane(pane: 1, socketPath: "/tmp/gui-sock-").hostProcessIdentifier)
        XCTAssertNil(TerminalTabTarget.wezTermPane(pane: 1, socketPath: "/tmp/gui-sock-12x").hostProcessIdentifier)
        XCTAssertNil(TerminalTabTarget.iTermSession("w0t0p0:\(uuid)").hostProcessIdentifier)
        XCTAssertNil(TerminalTabTarget.warpSession("warp://session/\(warpID)").hostProcessIdentifier)
    }

    func testMalformedIdentifiersAreRefused() {
        for bad in [uuid, "w0t0p0\(uuid)", "w0t0:\(uuid)", "w0t0p0:\(uuid)x", "wxt0p0:\(uuid)", "w0t0p0:not-a-uuid",
                    "w0t0p0:\(uuid):extra", "w1234567t0p0:\(uuid)", " w0t0p0:\(uuid)", "w0t0p0:\(uuid)\nX: y"] {
            XCTAssertFalse(TerminalTabTarget.isITermSessionID(bad), bad)
        }
        for bad in ["warp://session/\(warpID.uppercased())", "warp://session/\(warpID.dropLast())",
                    "warp://session/\(warpID)0", "warp://action/new_tab?path=/", "https://session/\(warpID)",
                    "warp://session/\(warpID)?x=1", "warp://evil@session/\(warpID)", "warp:session/\(warpID)"] {
            XCTAssertFalse(TerminalTabTarget.isWarpFocusURL(bad), bad)
        }
        for scheme in ["warp", "warppreview", "warposs", "warpdev", "warplocal"] {
            XCTAssertTrue(TerminalTabTarget.isWarpFocusURL("\(scheme)://session/\(warpID)"), scheme)
        }

        let wez = "com.github.wez.wezterm"
        XCTAssertNil(context(bundle: wez, .init(wezTermPane: "7", wezTermSocket: "relative/gui-sock-1"))?.terminalTab)
        XCTAssertNil(context(bundle: wez, .init(wezTermPane: "7", wezTermSocket: "/tmp/../etc/gui-sock-1"))?.terminalTab)
        XCTAssertNil(context(bundle: wez, .init(wezTermPane: "-1", wezTermSocket: "/tmp/gui-sock-1"))?.terminalTab)
        XCTAssertNil(context(bundle: wez, .init(wezTermPane: "7; rm -rf ~", wezTermSocket: "/tmp/gui-sock-1"))?.terminalTab)
        XCTAssertNil(context(bundle: wez, .init(wezTermPane: "7"))?.terminalTab)

        let kitty = "net.kovidgoyal.kitty"
        XCTAssertNil(context(bundle: kitty, .init(kittyWindow: "3", kittyListenOn: "tcp:127.0.0.1:5000", kittyProcess: "9"))?.terminalTab,
                     "a network address is not somewhere to send a window id")
        XCTAssertNil(context(bundle: kitty, .init(kittyWindow: "3", kittyListenOn: "unix:@abstract", kittyProcess: "9"))?.terminalTab)
        XCTAssertNil(context(bundle: kitty, .init(kittyWindow: "3", kittyListenOn: "unix:/tmp/kitty-9"))?.terminalTab,
                     "without the kitty process a window id cannot be tied to the running kitty")
        XCTAssertNil(context(bundle: kitty, .init(kittyWindow: "3", kittyProcess: "9"))?.terminalTab,
                     "no socket means the user has not turned remote control on")
    }
}

final class TerminalTabNavigatorTests: XCTestCase {
    private let uuid = "1B2C3D4E-5F60-4789-A0B1-C2D3E4F5A6B7"
    private let warpID = "0123456789abcdef0123456789abcdef"

    private func host(_ bundle: String, pid: Int32 = 4242, version: String? = nil, schemes: Set<String> = []) -> TerminalTabNavigator.Host {
        .init(bundleIdentifier: bundle, processIdentifier: pid,
              bundleURL: URL(fileURLWithPath: "/Applications/Example.app"), version: version, urlSchemes: schemes)
    }

    func testITermIsAskedWithItsRevealURL() throws {
        let target = TerminalTabTarget.iTermSession("w0t2p1:\(uuid)")
        let step = TerminalTabNavigator.step(for: target, host: host("com.googlecode.iterm2", version: "3.5.11", schemes: ["iterm2"]))
        guard case .openURL(let url)? = step else { return XCTFail("expected a URL") }
        XCTAssertEqual(url.absoluteString, "iterm2:reveal?sessionid=w0t2p1:\(uuid)",
                       "no slashes after the scheme, and the whole value")

        // The handler does not exist before 3.5.
        for old in ["3.4.23", "3.4", "2.9.20140903", "", "nightly", nil] {
            XCTAssertNil(TerminalTabNavigator.step(for: target, host: host("com.googlecode.iterm2", version: old, schemes: ["iterm2"])),
                         old ?? "nil")
        }
        for new in ["3.5.0", "3.5", "3.6.0beta3", "4.0", "3.10.1"] {
            XCTAssertNotNil(TerminalTabNavigator.step(for: target, host: host("com.googlecode.iterm2", version: new, schemes: ["iterm2"])),
                            new)
        }
        XCTAssertNil(TerminalTabNavigator.step(for: target, host: host("com.googlecode.iterm2", version: "3.5.11")),
                     "a build that does not declare the scheme is not sent the URL")
        XCTAssertNil(TerminalTabNavigator.step(for: target, host: host("com.apple.Terminal", version: "3.5.11", schemes: ["iterm2"])))
    }

    func testWarpIsAskedOnlyByTheChannelThatIssuedTheLink() {
        let preview = TerminalTabTarget.warpSession("warppreview://session/\(warpID)")
        XCTAssertEqual(
            TerminalTabNavigator.step(for: preview, host: host("dev.warp.Warp-Preview", schemes: ["warppreview"])),
            .openURL(URL(string: "warppreview://session/\(warpID)")!)
        )
        XCTAssertNil(TerminalTabNavigator.step(for: preview, host: host("dev.warp.Warp-Stable", schemes: ["warp"])),
                     "Stable does not handle a Preview link")
        XCTAssertNil(TerminalTabNavigator.step(for: preview, host: host("com.googlecode.iterm2", schemes: ["warppreview"])))
        XCTAssertNil(TerminalTabNavigator.step(for: .warpSession("warp://action/new_tab?path=/"),
                                               host: host("dev.warp.Warp-Stable", schemes: ["warp"])),
                     "only a session link is ever opened")
    }

    func testWezTermIsAskedThroughItsOwnToolAndSocket() {
        let socket = "/Users/dev/.local/share/wezterm/gui-sock-4242"
        XCTAssertEqual(
            TerminalTabNavigator.step(for: .wezTermPane(pane: 7, socketPath: socket), host: host("com.github.wez.wezterm")),
            .run(tool: "wezterm", arguments: ["cli", "--no-auto-start", "activate-pane", "--pane-id", "7"],
                 environment: ["WEZTERM_UNIX_SOCKET": socket], socketPath: socket)
        )
        XCTAssertNil(TerminalTabNavigator.step(for: .wezTermPane(pane: 7, socketPath: socket),
                                               host: host("com.github.wez.wezterm", pid: 9000)),
                     "a socket from before a restart belongs to a WezTerm that is gone")
        XCTAssertNil(TerminalTabNavigator.step(for: .wezTermPane(pane: 7, socketPath: "/tmp/mux-sock"),
                                               host: host("com.github.wez.wezterm")))
    }

    func testKittyIsAskedOnlyWhileTheSameKittyRuns() {
        XCTAssertEqual(
            TerminalTabNavigator.step(for: .kittyWindow(window: 3, socketPath: "/tmp/kitty-4242", processIdentifier: 4242),
                                      host: host("net.kovidgoyal.kitty")),
            .run(tool: "kitten",
                 arguments: ["@", "--to", "unix:/tmp/kitty-4242", "--use-password=never", "focus-window", "--match", "id:3"],
                 environment: [:], socketPath: "/tmp/kitty-4242"),
            "a password file in kitty's config must not make kitten ask for a key"
        )
        XCTAssertEqual(
            TerminalTabTarget.kittyWindow(window: 3, socketPath: "/tmp/kitty-4242", processIdentifier: 4242).hostProcessIdentifier,
            4242
        )
        XCTAssertNil(TerminalTabNavigator.step(for: .kittyWindow(window: 3, socketPath: "/tmp/kitty-4242", processIdentifier: 4242),
                                               host: host("net.kovidgoyal.kitty", pid: 5000)),
                     "window ids start again with a new kitty")
    }

    // MARK: Running the terminal's tool

    private func makeBundle(tool: String, script: String, mode: mode_t = 0o755) throws -> URL {
        let bundle = FileManager.default.temporaryDirectory
            .appendingPathComponent("tab-\(UUID().uuidString.prefix(8)).app", isDirectory: true)
        let directory = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent(tool)
        try Data(script.utf8).write(to: executable)
        XCTAssertEqual(chmod(executable.path, mode), 0)
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle) }
        return bundle
    }

    /// A real unix socket of the current user, kept open for the test.
    private func makeSocket() throws -> String {
        let path = "/tmp/di-\(UUID().uuidString.prefix(8)).sock"
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: Array(path.utf8).prefix(buffer.count - 1))
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        addTeardownBlock { close(descriptor); unlink(path) }
        return path
    }

    func testTheToolRunsFromInsideTheBundleWithOnlyItsArgumentsAndSocket() throws {
        let record = FileManager.default.temporaryDirectory.appendingPathComponent("tab-\(UUID().uuidString.prefix(8)).txt")
        addTeardownBlock { try? FileManager.default.removeItem(at: record) }
        let bundle = try makeBundle(tool: "wezterm", script: """
        #!/bin/sh
        printf '%s\\n' "$WEZTERM_UNIX_SOCKET" "$#" "$@" "${SECRET_FROM_PARENT:-unset}" > '\(record.path)'
        """)
        let socket = try makeSocket()
        setenv("SECRET_FROM_PARENT", "must-not-leak", 1)
        defer { unsetenv("SECRET_FROM_PARENT") }

        XCTAssertTrue(TerminalTabNavigator.run(
            tool: "wezterm", in: bundle,
            arguments: ["cli", "--no-auto-start", "activate-pane", "--pane-id", "7"],
            environment: ["WEZTERM_UNIX_SOCKET": socket], socketPath: socket
        ))
        let lines = try String(contentsOf: record, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, [socket, "5", "cli", "--no-auto-start", "activate-pane", "--pane-id", "7", "unset"],
                       "argument-only, and nothing inherited from this process")
    }

    func testNothingRunsWithoutASocketOfTheCurrentUserOrATrustworthyTool() throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("tab-\(UUID().uuidString.prefix(8)).ran")
        addTeardownBlock { try? FileManager.default.removeItem(at: marker) }
        let script = "#!/bin/sh\ntouch '\(marker.path)'\n"
        let socket = try makeSocket()
        let good = try makeBundle(tool: "kitten", script: script)
        let arguments = ["@", "--to", "unix:" + socket, "focus-window", "--match", "id:3"]

        // Not a socket.
        XCTAssertFalse(TerminalTabNavigator.run(tool: "kitten", in: good, arguments: arguments, environment: [:],
                                                socketPath: marker.deletingLastPathComponent().path))
        XCTAssertFalse(TerminalTabNavigator.run(tool: "kitten", in: good, arguments: arguments, environment: [:],
                                                socketPath: "/tmp/di-no-such-socket"))
        // A tool others may write.
        let writable = try makeBundle(tool: "kitten", script: script, mode: 0o777)
        XCTAssertFalse(TerminalTabNavigator.run(tool: "kitten", in: writable, arguments: arguments, environment: [:], socketPath: socket))
        // A tool that is not in the bundle.
        XCTAssertFalse(TerminalTabNavigator.run(tool: "wezterm", in: good, arguments: arguments, environment: [:], socketPath: socket))
        XCTAssertNil(TerminalTabNavigator.validatedTool("../../kitten", in: good))
        // A link that leaves the bundle.
        let escaping = try makeBundle(tool: "placeholder", script: script)
        try FileManager.default.createSymbolicLink(
            at: escaping.appendingPathComponent("Contents/MacOS/kitten"),
            withDestinationURL: good.appendingPathComponent("Contents/MacOS/kitten")
        )
        XCTAssertNil(TerminalTabNavigator.validatedTool("kitten", in: escaping))

        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "none of those ran anything")
        XCTAssertTrue(TerminalTabNavigator.run(tool: "kitten", in: good, arguments: arguments, environment: [:], socketPath: socket))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    func testAToolThatFailsOrHangsIsNotASelection() throws {
        let socket = try makeSocket()
        let failing = try makeBundle(tool: "kitten", script: "#!/bin/sh\nexit 3\n")
        XCTAssertFalse(TerminalTabNavigator.run(tool: "kitten", in: failing, arguments: ["@"], environment: [:], socketPath: socket))
        let hanging = try makeBundle(tool: "kitten", script: "#!/bin/sh\nsleep 30\n")
        let started = Date()
        XCTAssertFalse(TerminalTabNavigator.run(tool: "kitten", in: hanging, arguments: ["@"], environment: [:],
                                                socketPath: socket, timeout: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        XCTAssertEqual(TerminalTabNavigator.timeout, 2.0)
    }
}

/// Where the tab step sits in a jump: after nothing, before activation, and
/// never deciding whether the app comes forward.
final class TerminalTabJumpSequenceTests: XCTestCase {
    private let host = SourceAppResolver.HostApplication(bundleIdentifier: "com.googlecode.iterm2", processIdentifier: 42)

    private func task(tmux: Bool = false, bundle: String = "com.googlecode.iterm2") throws -> AgentTask {
        var task = AgentTask(id: "synthetic-session", source: "claude-code", title: "Synthetic", status: .running,
                             createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        task.jumpContext = try XCTUnwrap(SessionJumpContext(
            terminalBundleIdentifier: bundle, terminalProgram: nil, tty: "ttys004",
            tmuxEnvironment: tmux ? "/tmp/synthetic-tmux,55,0" : nil, tmuxPane: tmux ? "%3" : nil,
            reportedTab: .init(iTermSessionID: "w0t0p0:1B2C3D4E-5F60-4789-A0B1-C2D3E4F5A6B7")
        ))
        return task
    }

    @MainActor
    func testTheTabIsSelectedBeforeTheAppIsActivatedAndItsFailureChangesNothing() async throws {
        for selected in [true, false] {
            var order: [String] = []
            let result = await SourceAppResolver.activateAppAwaitingHandoff(
                for: try task(), cancellation: TaskNavigationCancellation(), runningApplications: [host],
                selectPane: { _, _ in XCTFail("no tmux here"); return false },
                selectTab: { task, asked, _ in
                    XCTAssertEqual(asked, self.host)
                    XCTAssertNotNil(task.jumpContext?.terminalTab)
                    order.append("tab")
                    return selected
                },
                activateHost: { _ in order.append("activate"); return true }
            )
            XCTAssertTrue(result)
            XCTAssertEqual(order, ["tab", "activate"])
        }
    }

    @MainActor
    func testATmuxSessionSelectsItsPaneAndNeverAsksForATab() async throws {
        var order: [String] = []
        let result = await SourceAppResolver.activateAppAwaitingHandoff(
            for: try task(tmux: true), cancellation: TaskNavigationCancellation(), runningApplications: [host],
            selectPane: { _, _ in true },
            selectTab: { _, _, _ in order.append("tab"); return true },
            activateHost: { _ in order.append("activate"); return true }
        )
        XCTAssertTrue(result)
        XCTAssertEqual(order, ["activate"])
    }

    @MainActor
    func testATabIsNeverAskedOfATerminalOtherThanTheOneThatHostedTheSession() async throws {
        // iTerm2 is not running; the jump falls back to Terminal.
        let terminal = SourceAppResolver.HostApplication(bundleIdentifier: "com.apple.Terminal", processIdentifier: 7)
        var asked = false
        let result = await SourceAppResolver.activateAppAwaitingHandoff(
            for: try task(), cancellation: TaskNavigationCancellation(), runningApplications: [terminal],
            selectPane: { _, _ in false },
            selectTab: { _, _, _ in asked = true; return true },
            activateHost: { $0 == terminal }
        )
        XCTAssertTrue(result)
        XCTAssertFalse(asked)
    }

    @MainActor
    func testACancelledJumpDoesNotActivateAfterTheTabStep() async throws {
        let cancellation = TaskNavigationCancellation()
        var activations = 0
        let result = await SourceAppResolver.activateAppAwaitingHandoff(
            for: try task(), cancellation: cancellation, runningApplications: [host],
            selectPane: { _, _ in false },
            selectTab: { _, _, _ in cancellation.cancel(); return true },
            activateHost: { _ in activations += 1; return true }
        )
        XCTAssertFalse(result)
        XCTAssertEqual(activations, 0)
    }

    @MainActor
    func testWithSeveralProcessesOfOneTerminalTheOneTheSessionNamesIsAskedAndActivated() async throws {
        let first = SourceAppResolver.HostApplication(bundleIdentifier: "net.kovidgoyal.kitty", processIdentifier: 500)
        let second = SourceAppResolver.HostApplication(bundleIdentifier: "net.kovidgoyal.kitty", processIdentifier: 900)
        func kittyTask(pid: String) throws -> AgentTask {
            var task = AgentTask(id: "synthetic-session", source: "claude-code", title: "Synthetic", status: .running,
                                 createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
            task.jumpContext = try XCTUnwrap(SessionJumpContext(
                terminalBundleIdentifier: "net.kovidgoyal.kitty", terminalProgram: nil, tty: "ttys004",
                tmuxEnvironment: nil, tmuxPane: nil,
                reportedTab: .init(kittyWindow: "3", kittyListenOn: "unix:/tmp/kitty-\(pid)", kittyProcess: pid)
            ))
            return task
        }
        for (pid, expected) in [("900", second), ("777", first)] {
            var asked: [SourceAppResolver.HostApplication] = []
            var activated: [SourceAppResolver.HostApplication] = []
            let result = await SourceAppResolver.activateAppAwaitingHandoff(
                for: try kittyTask(pid: pid), cancellation: TaskNavigationCancellation(),
                runningApplications: [first, second],
                selectPane: { _, _ in false },
                selectTab: { _, host, _ in asked.append(host); return true },
                activateHost: { activated.append($0); return true }
            )
            XCTAssertTrue(result)
            XCTAssertEqual(asked, [expected], "session in kitty \(pid)")
            XCTAssertEqual(activated, [expected])
        }
    }

    func testTheLauncherDropsAnyHintThatHoldsAControlCharacter() {
        let script = LocalHooksInstaller.launcherScript()
        for variable in LocalHooksInstaller.launcherHintVariables {
            XCTAssertTrue(script.contains("case \"${\(variable):-}\" in *[[:cntrl:]]*) \(variable)= ;; esac"), variable)
        }
        // Every variable a header interpolates is guarded.
        let interpolated = Set(script.components(separatedBy: "${").dropFirst().compactMap { piece -> String? in
            let name = piece.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            return name.isEmpty ? nil : String(name)
        })
        // DECIDE is set by the launcher itself, empty or from arithmetic,
        // before it is ever sent; PAYLOAD is the request body, never a header.
        XCTAssertTrue(script.contains("DECIDE=\"\""))
        XCTAssertTrue(script.contains("DECIDE=$(( LEFT - "))
        let unguarded = interpolated.subtracting(LocalHooksInstaller.launcherHintVariables)
            .subtracting(["PORT", "ROUTE", "MODE", "PPID", "STY", "ZELLIJ", "HOME", "DECIDE", "PAYLOAD"])
        XCTAssertEqual(unguarded, [],
                       "validated earlier, numeric, reduced to a fixed word, or a file path rather than header text")
        XCTAssertTrue(script.contains("-H \"X-Dev-Island-Multiplexer: ${STY:+screen}${ZELLIJ:+zellij}\""))
        XCTAssertTrue(script.contains("-H \"X-Dev-Island-Term: ${TERM:-}\""))
    }

    func testTheLauncherReportsEachTerminalsIdentifier() {
        let script = LocalHooksInstaller.launcherScript()
        for (header, variable) in [
            ("X-Dev-Island-ITerm-Session", "ITERM_SESSION_ID"), ("X-Dev-Island-Warp-Focus", "WARP_FOCUS_URL"),
            ("X-Dev-Island-WezTerm-Pane", "WEZTERM_PANE"), ("X-Dev-Island-WezTerm-Socket", "WEZTERM_UNIX_SOCKET"),
            ("X-Dev-Island-Kitty-Window", "KITTY_WINDOW_ID"), ("X-Dev-Island-Kitty-Listen", "KITTY_LISTEN_ON"),
            ("X-Dev-Island-Kitty-PID", "KITTY_PID"),
        ] {
            XCTAssertTrue(script.contains("-H \"\(header): ${\(variable):-}\""), header)
        }
    }
}
