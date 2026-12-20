import AppKit
import Foundation
import XCTest
@testable import IslandCore

/// Exact tab jump in Terminal and Ghostty, the two terminals that can only
/// be asked through Apple events. It is off until the user turns it on, and
/// then macOS asks for each terminal.
///
/// Nothing here sends an Apple event to another app: the steps run against
/// a recorded environment, and the event machinery is exercised with a
/// script that addresses no application.
final class TerminalAutomationTests: XCTestCase {
    private typealias Navigator = TerminalAutomationNavigator

    private func task(bundle: String = TerminalAutomation.terminalBundleIdentifier,
                      tty: String? = "ttys004",
                      folder: String = "file:///Users/me/app",
                      tmux: Bool = false,
                      multiplexer: String? = nil) throws -> AgentTask {
        var task = AgentTask(id: "synthetic-session", source: "claude-code", title: "Synthetic", status: .running,
                             createdAt: .distantPast, updatedAt: .distantPast, taskURL: folder)
        task.jumpContext = try XCTUnwrap(SessionJumpContext(
            terminalBundleIdentifier: bundle, terminalProgram: nil, tty: tty,
            tmuxEnvironment: tmux ? "/tmp/synthetic-tmux,55,0" : nil, tmuxPane: tmux ? "%3" : nil,
            reportedTab: .init(multiplexer: multiplexer)
        ))
        return task
    }

    // MARK: - What is sent

    func testTheScriptsReadOnlyWhatTellsTabsApartAndSelectOne() {
        let sources = [Navigator.terminalSource, Navigator.ghosttySource]
        // Nothing that reads a tab's text, types into it, runs something in
        // it, or reaches past the terminal.
        let forbidden = [
            "do script", "do shell script", "contents", "history", "input text", "perform action",
            "keystroke", "key code", "system events", "clipboard", "custom title", "processes",
            "close", "quit", "delete", "make new", "run script", "load script", "open location",
        ]
        for source in sources {
            let lowered = source.lowercased()
            for word in forbidden {
                XCTAssertFalse(lowered.contains(word), "a script must not contain “\(word)”")
            }
        }
        XCTAssertTrue(Navigator.terminalSource.contains(#"tell application id "com.apple.Terminal""#))
        XCTAssertTrue(Navigator.ghosttySource.contains(#"tell application id "com.mitchellh.ghostty""#))
        // Every line that addresses a terminal is one of these, so a new
        // one cannot slip in unnoticed.
        let allowed: Set<String> = [
            "set windowID to id of aWindow",
            "set devices to tty of every tab of aWindow",
            "set theWindow to window id windowID",
            "set selected of tab tabNumber of theWindow to true",
            "if miniaturized of theWindow then set miniaturized of theWindow to false",
            "set frontmost of theWindow to true",
            "set theFolder to (working directory of aTerminal) as text",
            "set theDevice to (tty of aTerminal) as text",
            "set end of found to {(id of aTerminal) as text, theFolder, theDevice}",
            "focus (first terminal whose id is wantedID)",
        ]
        let structural = ["on ", "end ", "tell ", "with timeout", "repeat ", "try", "return ", "if (item ",
                          "set devices to {}", "set found to {}", "set theFolder to \"\"", "set theDevice to \"\"",
                          "if errorNumber is -1712 then error number -1712",
                          "if (count of found) is greater than 511 then exit repeat"]
        for source in sources {
            for line in source.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) })
            where !line.isEmpty && !structural.contains(where: line.hasPrefix) {
                XCTAssertTrue(allowed.contains(line), "unexpected line sent to a terminal: \(line)")
            }
        }
    }

    func testAQuestionThatGoesUnansweredEndsTheScript() {
        // Each question to a terminal waits at most a second, on the app's
        // main thread. A `try` that swallowed the timeout would wait again
        // for every further tab, so every `try` hands a timeout on.
        for source in [Navigator.terminalSource, Navigator.ghosttySource] {
            let lines = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertFalse(lines.contains { $0.hasPrefix("with timeout") && $0 != "with timeout of 1 second" })
            let tries = lines.filter { $0 == "try" }.count
            XCTAssertGreaterThan(tries, 0)
            XCTAssertEqual(lines.filter { $0 == "on error number errorNumber" }.count, tries)
            XCTAssertEqual(lines.filter { $0 == "if errorNumber is -1712 then error number -1712" }.count, tries)
            // Everything sent to the terminal is inside the timeout.
            let tells = lines.filter { $0.hasPrefix("tell application id") }.count
            XCTAssertEqual(lines.filter { $0 == "with timeout of 1 second" }.count, tells)
        }
    }

    /// The terms a script uses, looked up in the terminal's own scripting
    /// definition. Compiling does not prove them: AppleScript accepts any
    /// single unknown word as a variable.
    private func definition(of bundleIdentifier: String) throws -> XMLDocument {
        guard let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier),
              let name = Bundle(url: application)?.infoDictionary?["OSAScriptingDefinition"] as? String else {
            throw XCTSkip("\(bundleIdentifier) is not installed here")
        }
        let file = application.appendingPathComponent("Contents/Resources").appendingPathComponent(name)
        return try XMLDocument(contentsOf: file, options: [])
    }

    private func count(_ path: String, in document: XMLDocument) throws -> Int {
        try document.nodes(forXPath: path).count
    }

    func testTerminalsDictionaryHasEveryTermItsScriptUses() throws {
        let sdef = try definition(of: TerminalAutomation.terminalBundleIdentifier)
        for path in [
            "//class[@name='tab']/property[@name='tty' and @code='ttty' and @type='text']",
            "//class[@name='tab']/property[@name='selected' and @code='tbsl' and @type='boolean']",
            "//class[@name='window']/property[@name='id' and @type='integer']",
            "//class[@name='window']/property[@name='miniaturized' and @type='boolean']",
            "//class[@name='window']/property[@name='frontmost' and @type='boolean']",
            "//class[@name='window']//element[@type='tab']",
        ] {
            XCTAssertGreaterThan(try count(path, in: sdef), 0, path)
        }
    }

    func testGhosttysDictionaryHasEveryTermItsScriptUses() throws {
        let sdef = try definition(of: TerminalAutomation.ghosttyBundleIdentifier)
        for path in [
            "//class[@name='application']/element[@type='terminal']",
            "//class[@name='terminal']/property[@name='id' and @type='text']",
            "//class[@name='terminal']/property[@name='working directory' and @type='text']",
            "//command[@name='focus']",
        ] {
            XCTAssertGreaterThan(try count(path, in: sdef), 0, path)
        }
        // `tty` arrives with a later Ghostty; when it is there it is text.
        let devices = try count("//class[@name='terminal']/property[@name='tty']", in: sdef)
        XCTAssertEqual(try count("//class[@name='terminal']/property[@name='tty' and @type='text']", in: sdef), devices)
    }

    @MainActor
    func testTheScriptsCompileAgainstTheTerminalsOwnDictionaries() throws {
        // A check of the scripts' own syntax. Compiling reads the app's
        // scripting dictionary from its bundle; it does not start the app
        // and sends it nothing.
        for (bundleIdentifier, source) in [
            (TerminalAutomation.terminalBundleIdentifier, Navigator.terminalSource),
            (TerminalAutomation.ghosttyBundleIdentifier, Navigator.ghosttySource),
        ] {
            // Naming an app that is not installed would make AppleScript
            // ask where it is.
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) != nil else { continue }
            let script = try XCTUnwrap(NSAppleScript(source: source))
            var error: NSDictionary?
            XCTAssertTrue(script.compileAndReturnError(&error), "\(bundleIdentifier): \(String(describing: error))")
        }
    }

    // MARK: - A hook's values are data, never script text

    @MainActor
    func testAParameterTravelsAsDataOfTheEventAndIsNeverCompiled() throws {
        let hostile = #"" & (do shell script "touch /tmp/never") & ""#
        let event = Navigator.Scripts.event("focustab", [hostile])
        XCTAssertEqual(event.eventClass, 0x6173_6372)   // 'ascr'
        XCTAssertEqual(event.eventID, 0x7073_6272)      // 'psbr'
        XCTAssertEqual(event.paramDescriptor(forKeyword: 0x736E_616D)?.stringValue, "focustab")   // 'snam'
        let parameters = try XCTUnwrap(event.paramDescriptor(forKeyword: keyDirectObject))
        XCTAssertEqual(parameters.numberOfItems, 1)
        XCTAssertEqual(parameters.atIndex(1)?.stringValue, hostile)

        // The same path the navigator uses, against a script that addresses
        // no application: the handler receives the text exactly as given.
        let local = """
        on giveback(theText)
        	return theText & "!"
        end giveback

        on sample()
        	return {{"7", "/Users/me/app", ""}, {"8", "file:///Users/me/web/", "/dev/ttys009"}, {"", "/x", ""}, {"9", "/y"}}
        end sample
        """
        let scripts = Navigator.Scripts()
        XCTAssertEqual(scripts.call("giveback", [hostile], source: local, for: "test.none", process: 0)?.stringValue,
                       hostile + "!")
        XCTAssertNil(scripts.call("nosuchhandler", [], source: local, for: "test.none", process: 0))
        XCTAssertNil(scripts.call("giveback", ["x"], source: "this is not a script (", for: "test.broken", process: 0))
        // A terminal that was started again gets a script compiled anew:
        // it may be a newer version whose dictionary has one more property.
        let other = "on giveback(theText)\n\treturn \"again\"\nend giveback"
        XCTAssertEqual(scripts.call("giveback", ["x"], source: other, for: "test.none", process: 0)?.stringValue, "x!")
        XCTAssertEqual(scripts.call("giveback", ["x"], source: other, for: "test.none", process: 7)?.stringValue, "again")

        // Rows come back as lists of three texts; anything else is dropped.
        let rows = try XCTUnwrap(scripts.call("sample", [], source: local, for: "test.rows", process: 0))
        XCTAssertEqual(Navigator.ghosttyTerminals(from: rows), [
            .init(id: "7", workingDirectory: "/Users/me/app", tty: ""),
            .init(id: "8", workingDirectory: "file:///Users/me/web/", tty: "/dev/ttys009"),
        ])
        XCTAssertEqual(Navigator.ghosttyTerminals(from: NSAppleEventDescriptor.list()), [])
    }

    // MARK: - Which tab is the session's

    func testASessionIsKnownByItsDeviceAndItsFolder() throws {
        XCTAssertEqual(Navigator.session(for: try task()),
                       .init(device: "/dev/ttys004", workingDirectory: "/Users/me/app"))
        XCTAssertEqual(Navigator.session(for: try task(tty: nil)),
                       .init(device: nil, workingDirectory: "/Users/me/app"))
        XCTAssertEqual(Navigator.session(for: try task(folder: "")),
                       .init(device: "/dev/ttys004", workingDirectory: nil))
        XCTAssertNil(Navigator.session(for: try task(tty: nil, folder: "https://example.com/x")))
        // No hook context at all still leaves the folder.
        var bare = try task()
        bare.jumpContext = nil
        XCTAssertEqual(Navigator.session(for: bare), .init(device: nil, workingDirectory: "/Users/me/app"))
    }

    func testInsideAMultiplexerNothingIdentifiesTheTab() throws {
        // The device is the multiplexer's own, and the folder of the tab
        // that shows it is wherever the multiplexer was started.
        XCTAssertNil(Navigator.session(for: try task(tmux: true)))
        XCTAssertNil(Navigator.session(for: try task(multiplexer: "screen")))
        XCTAssertNil(Navigator.session(for: try task(multiplexer: "zellij")))
        XCTAssertEqual(try task(multiplexer: "zellij").jumpContext?.isInsideMultiplexer, true)
        XCTAssertEqual(try task().jumpContext?.isInsideMultiplexer, false)
    }

    func testAFolderHasOneSpellingHoweverItWasWritten() {
        XCTAssertEqual(Navigator.normalizedDirectory("/Users/me/app"), "/Users/me/app")
        XCTAssertEqual(Navigator.normalizedDirectory("/Users/me/app/"), "/Users/me/app")
        XCTAssertEqual(Navigator.normalizedDirectory("/Users/me/./app/../app"), "/Users/me/app")
        XCTAssertEqual(Navigator.normalizedDirectory("file:///Users/me/app/"), "/Users/me/app")
        XCTAssertEqual(Navigator.normalizedDirectory("file:///Users/me/my%20app"), "/Users/me/my app")
        XCTAssertNil(Navigator.normalizedDirectory(""))
        XCTAssertNil(Navigator.normalizedDirectory("relative/path"))
        XCTAssertNil(Navigator.normalizedDirectory("~/app"))
        XCTAssertNil(Navigator.normalizedDirectory("/Users/me/app\n/etc"))
        XCTAssertNil(Navigator.normalizedDirectory("/" + String(repeating: "a", count: 4_097)))
    }

    func testAFolderReachedThroughALinkIsTheSameFolder() throws {
        // The hook may report the physical folder and the terminal the one
        // the shell was told.
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("island-automation-\(UUID().uuidString)", isDirectory: true)
        let real = base.appendingPathComponent("real", isDirectory: true)
        let link = base.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let physical = try XCTUnwrap(Navigator.normalizedDirectory(real.path))
        XCTAssertEqual(Navigator.normalizedDirectory(link.path), physical)
        XCTAssertEqual(Navigator.normalizedDirectory(link.absoluteString), physical)
        XCTAssertEqual(Navigator.ghosttyTerminal(
            for: .init(device: nil, workingDirectory: physical),
            among: [.init(id: "a", workingDirectory: link.path + "/", tty: "")]), "a")
    }

    func testAGhosttyThatReportsDevicesIsMatchedByDeviceOnly() {
        let terminals: [Navigator.GhosttyTerminal] = [
            .init(id: "a", workingDirectory: "/Users/me/app", tty: "/dev/ttys001"),
            .init(id: "b", workingDirectory: "/Users/me/app", tty: "/dev/ttys004"),
            .init(id: "c", workingDirectory: "/Users/me/web", tty: "ttys009"),
        ]
        let session = Navigator.Session(device: "/dev/ttys004", workingDirectory: "/Users/me/app")
        XCTAssertEqual(Navigator.ghosttyTerminal(for: session, among: terminals), "b")
        // Either spelling of a device.
        XCTAssertEqual(Navigator.ghosttyTerminal(
            for: .init(device: "/dev/ttys009", workingDirectory: nil), among: terminals), "c")
        // The session's tab is gone: its folder must not stand in for it,
        // even though exactly one other terminal is in that folder.
        XCTAssertNil(Navigator.ghosttyTerminal(
            for: .init(device: "/dev/ttys777", workingDirectory: "/Users/me/web"), among: terminals))
        XCTAssertNil(Navigator.ghosttyTerminal(
            for: .init(device: nil, workingDirectory: "/Users/me/web"), among: terminals))
        // Two terminals claiming one device are not told apart.
        XCTAssertNil(Navigator.ghosttyTerminal(for: session, among: terminals + [
            .init(id: "d", workingDirectory: "/x", tty: "/dev/ttys004"),
        ]))
    }

    func testAGhosttyWithoutDevicesIsMatchedOnlyByAFolderOneTerminalIsIn() {
        let terminals: [Navigator.GhosttyTerminal] = [
            .init(id: "a", workingDirectory: "/Users/me/app/", tty: ""),
            .init(id: "b", workingDirectory: "file:///Users/me/web", tty: ""),
            .init(id: "c", workingDirectory: "/Users/me/web/", tty: ""),
        ]
        XCTAssertEqual(Navigator.ghosttyTerminal(
            for: .init(device: "/dev/ttys004", workingDirectory: "/Users/me/app"), among: terminals), "a")
        // Two terminals in one folder cannot be told apart, so neither is
        // selected.
        XCTAssertNil(Navigator.ghosttyTerminal(
            for: .init(device: "/dev/ttys004", workingDirectory: "/Users/me/web"), among: terminals))
        XCTAssertNil(Navigator.ghosttyTerminal(
            for: .init(device: "/dev/ttys004", workingDirectory: "/Users/me/other"), among: terminals))
        XCTAssertNil(Navigator.ghosttyTerminal(
            for: .init(device: "/dev/ttys004", workingDirectory: nil), among: terminals))
        XCTAssertNil(Navigator.ghosttyTerminal(
            for: .init(device: nil, workingDirectory: "/Users/me/app"), among: []))
        // A terminal that does not say where it is could be the session's
        // own, so the one terminal that is in the folder is not taken for it.
        for unknown in ["", "relative", "~/app"] {
            XCTAssertNil(Navigator.ghosttyTerminal(
                for: .init(device: "/dev/ttys004", workingDirectory: "/Users/me/app"),
                among: terminals + [.init(id: "d", workingDirectory: unknown, tty: "")]), unknown)
        }
    }

    // MARK: - What macOS answered

    func testEachSystemAnswerIsReadForWhatItMeans() {
        XCTAssertEqual(TerminalAutomation.Permission(status: noErr), .granted)
        XCTAssertEqual(TerminalAutomation.Permission(status: -1743), .denied)         // errAEEventNotPermitted
        XCTAssertEqual(TerminalAutomation.Permission(status: -1744), .undetermined)   // would require consent
        XCTAssertEqual(TerminalAutomation.Permission(status: -600), .notRunning)      // procNotFound
        XCTAssertEqual(TerminalAutomation.Permission(status: -1712), .unknown)        // errAETimeout
        XCTAssertEqual(TerminalAutomation.Permission(status: -50), .unknown)
    }

    func testItIsOffUntilTheUserTurnsItOn() throws {
        XCTAssertEqual(TerminalAutomation.preferenceKey, "island.terminalTabAutomation")
        let name = "island.tests.terminal-automation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(TerminalAutomation.isEnabled(in: defaults))
        // Only a stored boolean turns it on, not text that reads like one.
        for text in ["YES", "1", "true"] {
            defaults.set(text, forKey: TerminalAutomation.preferenceKey)
            XCTAssertFalse(TerminalAutomation.isEnabled(in: defaults), text)
        }
        defaults.set(true, forKey: TerminalAutomation.preferenceKey)
        XCTAssertTrue(TerminalAutomation.isEnabled(in: defaults))
        defaults.set(false, forKey: TerminalAutomation.preferenceKey)
        XCTAssertFalse(TerminalAutomation.isEnabled(in: defaults))
        XCTAssertEqual(TerminalAutomation.supportedBundleIdentifiers, ["com.apple.Terminal", "com.mitchellh.ghostty"])
        XCTAssertEqual(TerminalAutomation.systemSettingsURL?.scheme, "x-apple.systempreferences")
    }

    @MainActor
    func testACheckForAProcessThatCannotBeATerminalAsksNothing() async {
        // launchd and the kernel are never asked about.
        let first = await TerminalAutomation.permission(forProcess: 1)
        let zero = await TerminalAutomation.permission(forProcess: 0)
        let none = await TerminalAutomation.permission(forBundleIdentifier: "invalid.dev-island.not-installed")
        XCTAssertEqual(first, .unknown)
        XCTAssertEqual(zero, .unknown)
        XCTAssertEqual(none, .notRunning)
    }

    @MainActor
    func testTurningItOffWhileAPromptIsUpAsksAboutNoFurtherTerminal() async {
        var enabled = true
        var asked: [pid_t] = []
        await TerminalAutomation.requestPermission(
            forProcesses: [710_001, 710_002], isEnabled: { enabled },
            request: { process in
                asked.append(process)
                enabled = false   // the user switches it off before answering
                return .granted
            }
        )
        XCTAssertEqual(asked, [710_001])

        // Left on, each running terminal is asked about, one after another.
        asked = []
        await TerminalAutomation.requestPermission(
            forProcesses: [710_003, 710_004], isEnabled: { true },
            request: { process in asked.append(process); return .denied }
        )
        XCTAssertEqual(asked, [710_003, 710_004])

        // Off from the start: nothing.
        asked = []
        await TerminalAutomation.requestPermission(
            forProcesses: [710_005], isEnabled: { false },
            request: { process in asked.append(process); return .granted }
        )
        XCTAssertEqual(asked, [])
    }

    // MARK: - The order of the steps

    /// Records what `select` asked of the system.
    @MainActor
    private final class Recorder {
        var log: [String] = []
        var permission = TerminalAutomation.Permission.granted
        var running = true
        var rows: [[String]] = []
        var focusSucceeds = true
        var onList: () -> Void = {}

        var environment: TerminalAutomationNavigator.Environment {
            .init(
                permission: { [self] pid in log.append("permission \(pid)"); return permission },
                requestPermission: { [self] pid in log.append("request \(pid)") },
                isRunning: { [self] bundle, pid in log.append("running \(bundle) \(pid)"); return running },
                call: { [self] handler, parameters, source, bundle, pid in
                    XCTAssertEqual(pid, 4242)
                    log.append("\(handler)(\(parameters.joined(separator: ","))) → \(bundle)")
                    switch handler {
                    case "focustab":
                        XCTAssertEqual(source, TerminalAutomationNavigator.terminalSource)
                        return NSAppleEventDescriptor(boolean: focusSucceeds)
                    case "listterminals":
                        XCTAssertEqual(source, TerminalAutomationNavigator.ghosttySource)
                        onList()
                        let list = NSAppleEventDescriptor.list()
                        for (index, values) in rows.enumerated() {
                            let row = NSAppleEventDescriptor.list()
                            for (offset, value) in values.enumerated() {
                                row.insert(NSAppleEventDescriptor(string: value), at: offset + 1)
                            }
                            list.insert(row, at: index + 1)
                        }
                        return list
                    case "focusterminal":
                        XCTAssertEqual(source, TerminalAutomationNavigator.ghosttySource)
                        return focusSucceeds ? NSAppleEventDescriptor(boolean: true) : nil
                    default:
                        XCTFail("unexpected handler \(handler)")
                        return nil
                    }
                }
            )
        }
    }

    private let terminal = TerminalAutomation.terminalBundleIdentifier
    private let ghostty = TerminalAutomation.ghosttyBundleIdentifier

    @MainActor
    private func select(_ task: AgentTask, in bundle: String, enabled: Bool = true, _ recorder: Recorder,
                        isCancelled: @escaping @Sendable () -> Bool = { false }) async -> Bool {
        await Navigator.select(task, hostBundleIdentifier: bundle, hostProcessIdentifier: 4242,
                               isEnabled: enabled, environment: recorder.environment, isCancelled: isCancelled)
    }

    @MainActor
    func testWhileItIsOffNothingIsAskedOfMacOSOrOfATerminal() async throws {
        let recorder = Recorder()
        let terminalResult = await select(try task(), in: terminal, enabled: false, recorder)
        let ghosttyResult = await select(try task(bundle: ghostty), in: ghostty, enabled: false, recorder)
        XCTAssertFalse(terminalResult)
        XCTAssertFalse(ghosttyResult)
        XCTAssertEqual(recorder.log, [])
    }

    @MainActor
    func testOnlyTerminalAndGhosttyAreEverAskedThisWay() async throws {
        let recorder = Recorder()
        for bundle in ["com.googlecode.iterm2", "org.alacritty", "com.apple.Terminal.evil", "com.microsoft.VSCode"] {
            let result = await select(try task(bundle: bundle), in: bundle, recorder)
            XCTAssertFalse(result, bundle)
        }
        XCTAssertEqual(recorder.log, [])
    }

    @MainActor
    func testTerminalIsAskedForTheTabWithTheSessionsDevice() async throws {
        let recorder = Recorder()
        let result = await select(try task(), in: terminal, recorder)
        XCTAssertTrue(result)
        XCTAssertEqual(recorder.log, [
            "permission 4242",
            "running com.apple.Terminal 4242",
            "focustab(/dev/ttys004) → com.apple.Terminal",
        ])

        // No tab has that device any more.
        let gone = Recorder()
        gone.focusSucceeds = false
        let missed = await select(try task(), in: terminal, gone)
        XCTAssertFalse(missed)
    }

    @MainActor
    func testTerminalIsNotAskedWithoutADeviceOrInsideAMultiplexer() async throws {
        let recorder = Recorder()
        let noDevice = await select(try task(tty: nil), in: terminal, recorder)
        let tmux = await select(try task(tmux: true), in: terminal, recorder)
        let screen = await select(try task(multiplexer: "screen"), in: terminal, recorder)
        let ghosttyInZellij = await select(try task(bundle: ghostty, multiplexer: "zellij"), in: ghostty, recorder)
        XCTAssertFalse(noDevice)
        XCTAssertFalse(tmux)
        XCTAssertFalse(screen)
        XCTAssertFalse(ghosttyInZellij)
        XCTAssertEqual(recorder.log, [])
    }

    @MainActor
    func testWithoutTheUsersConsentNoScriptRuns() async throws {
        for permission in [TerminalAutomation.Permission.denied, .notRunning, .unknown] {
            let recorder = Recorder()
            recorder.permission = permission
            let result = await select(try task(), in: terminal, recorder)
            XCTAssertFalse(result)
            XCTAssertEqual(recorder.log, ["permission 4242"], "\(permission)")
        }
        // Not asked yet: macOS may ask now, and this jump does not wait.
        let recorder = Recorder()
        recorder.permission = .undetermined
        let result = await select(try task(bundle: ghostty), in: ghostty, recorder)
        XCTAssertFalse(result)
        XCTAssertEqual(recorder.log, ["permission 4242", "request 4242"])
    }

    @MainActor
    func testATerminalThatQuitMeanwhileIsNotStartedAgainByAScript() async throws {
        for bundle in [terminal, ghostty] {
            let recorder = Recorder()
            recorder.running = false
            let result = await select(try task(bundle: bundle), in: bundle, recorder)
            XCTAssertFalse(result)
            XCTAssertEqual(recorder.log, ["permission 4242", "running \(bundle) 4242"])
        }
    }

    @MainActor
    func testGhosttyIsAskedForItsTerminalsAndThenToFocusTheSessionsOne() async throws {
        let recorder = Recorder()
        recorder.rows = [["a1", "/Users/me/web", ""], ["b2", "/Users/me/app/", ""]]
        let result = await select(try task(bundle: ghostty), in: ghostty, recorder)
        XCTAssertTrue(result)
        XCTAssertEqual(recorder.log, [
            "permission 4242",
            "running com.mitchellh.ghostty 4242",
            "listterminals() → com.mitchellh.ghostty",
            "running com.mitchellh.ghostty 4242",
            "focusterminal(b2) → com.mitchellh.ghostty",
        ])

        // With devices reported (a later Ghostty), the device decides.
        let exact = Recorder()
        exact.rows = [["a1", "/Users/me/app", "/dev/ttys001"], ["b2", "/Users/me/web", "/dev/ttys004"]]
        let exactResult = await select(try task(bundle: ghostty), in: ghostty, exact)
        XCTAssertTrue(exactResult)
        XCTAssertEqual(exact.log.last, "focusterminal(b2) → com.mitchellh.ghostty")
    }

    @MainActor
    func testGhosttyFocusesNothingWhenTheTabCannotBeToldApartOrTheJumpWasCancelled() async throws {
        let ambiguous = Recorder()
        ambiguous.rows = [["a1", "/Users/me/app", ""], ["b2", "/Users/me/app", ""]]
        let ambiguousResult = await select(try task(bundle: ghostty), in: ghostty, ambiguous)
        XCTAssertFalse(ambiguousResult)
        XCTAssertFalse(ambiguous.log.contains { $0.hasPrefix("focusterminal") })

        let cancelled = Recorder()
        cancelled.rows = [["a1", "/Users/me/app", ""]]
        let flag = TaskNavigationCancellation()
        cancelled.onList = { flag.cancel() }
        let cancelledResult = await select(try task(bundle: ghostty), in: ghostty, cancelled,
                                           isCancelled: { flag.isCancelled })
        XCTAssertFalse(cancelledResult)
        XCTAssertFalse(cancelled.log.contains { $0.hasPrefix("focusterminal") })

        let failed = Recorder()
        failed.rows = [["a1", "/Users/me/app", ""]]
        failed.focusSucceeds = false
        let failedResult = await select(try task(bundle: ghostty), in: ghostty, failed)
        XCTAssertFalse(failedResult)
    }

    // MARK: - Where the step sits in a jump

    @MainActor
    func testAJumpReachesTheTabStepForTerminalAndGhosttyOnly() async throws {
        func asked(_ task: AgentTask, running bundle: String) async -> [String] {
            var order: [String] = []
            let pane = TaskNavigationCancellation()   // a flag the pane step can raise from any thread
            let host = SourceAppResolver.HostApplication(bundleIdentifier: bundle, processIdentifier: 42)
            let result = await SourceAppResolver.activateAppAwaitingHandoff(
                for: task, cancellation: TaskNavigationCancellation(), runningApplications: [host],
                selectPane: { _, _ in pane.cancel(); return true },
                selectTab: { _, asked, _ in order.append("tab \(asked.bundleIdentifier)"); return false },
                activateHost: { _ in order.append("activate"); return true }
            )
            XCTAssertTrue(result)
            return (pane.isCancelled ? ["pane"] : []) + order
        }
        // The tab step comes before activation and its answer changes nothing.
        let inTerminal = await asked(try task(), running: terminal)
        let inGhostty = await asked(try task(bundle: ghostty), running: ghostty)
        XCTAssertEqual(inTerminal, ["tab com.apple.Terminal", "activate"])
        XCTAssertEqual(inGhostty, ["tab com.mitchellh.ghostty", "activate"])
        // A terminal that offers no way to select a tab is only activated.
        let inAlacritty = await asked(try task(bundle: "org.alacritty"), running: "org.alacritty")
        XCTAssertEqual(inAlacritty, ["activate"])
        // tmux selects its own pane; screen and Zellij select nothing.
        let inTmux = await asked(try task(tmux: true), running: terminal)
        let inScreen = await asked(try task(multiplexer: "screen"), running: terminal)
        XCTAssertEqual(inTmux, ["pane", "activate"])
        XCTAssertEqual(inScreen, ["activate"])
        // The session ran in Ghostty, which has quit: Terminal comes
        // forward as the fallback and is not asked for a tab it never had.
        let fallback = await asked(try task(bundle: ghostty), running: terminal)
        XCTAssertEqual(fallback, ["activate"])
    }

    // MARK: - What the app declares

    func testTheAppSaysWhyItAsksAndCarriesOnlyTheOneEntitlement() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        func plist(_ path: String) throws -> [String: Any] {
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        }
        let usage = try XCTUnwrap(try plist("IslandApp/Resources/Info.plist")["NSAppleEventsUsageDescription"] as? String)
        XCTAssertTrue(usage.contains("terminal tab"))
        // macOS shows the reason in the user's language. The English copy
        // is the one in Info.plist; the Chinese one is a translation.
        func reason(_ language: String) throws -> String {
            let file = root.appendingPathComponent("IslandAppLib/Resources/\(language).lproj/InfoPlist.strings")
            let strings = try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String])
            XCTAssertEqual(Array(strings.keys), ["NSAppleEventsUsageDescription"])
            return try XCTUnwrap(strings["NSAppleEventsUsageDescription"])
        }
        XCTAssertEqual(try reason("en"), usage)
        XCTAssertTrue(try reason("zh-Hans").contains("终端标签页"))
        let entitlements = try plist("scripts/release/DevIsland.entitlements")
        XCTAssertEqual(entitlements.keys.sorted(), ["com.apple.security.automation.apple-events"])
        XCTAssertEqual(entitlements["com.apple.security.automation.apple-events"] as? Bool, true)
    }
}
