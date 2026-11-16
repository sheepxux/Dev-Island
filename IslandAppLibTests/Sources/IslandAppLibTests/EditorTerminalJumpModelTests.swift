import Foundation
import XCTest
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class EditorTerminalJumpModelTests: XCTestCase {
    private func editor(_ identifier: String, _ name: String) -> EditorExtensionInstaller.Editor {
        EditorExtensionInstaller.Editor(
            bundleIdentifier: identifier, name: name,
            applicationURL: URL(fileURLWithPath: "/Applications/\(name).app"),
            commandLineTool: URL(fileURLWithPath: "/Applications/\(name).app/Contents/Resources/app/bin/tool"),
            extensionsDirectory: URL(fileURLWithPath: "/tmp/\(name)/extensions"))
    }

    private final class Harness {
        var editors: [EditorExtensionInstaller.Editor] = []
        var states: [String: EditorExtensionInstaller.State] = [:]
        var running: [String: [pid_t]] = [:]
        var listening: Set<pid_t> = []
        var installs: [String] = []
        var removals: [String] = []
        var installError: Error?
        var removeError: Error?
        var packageError: Error?
        var revealed: [URL] = []
        var listeningQuestions = 0
        var refreshes = 0
        var pathFits = true
        var pauses: [TimeInterval] = []
        /// Held open to keep an install or a removal in flight.
        var gate: CheckedContinuation<Void, Never>?
        var holds = false
    }

    private func model(_ harness: Harness) -> EditorTerminalJumpModel {
        EditorTerminalJumpModel(dependencies: .init(
            editors: { harness.refreshes += 1; return harness.editors },
            state: { harness.states[$0.id] ?? .notInstalled },
            runningProcesses: { harness.running[$0] ?? [] },
            isListening: { process in
                await MainActor.run {
                    harness.listeningQuestions += 1
                    return harness.listening.contains(process)
                }
            },
            install: { editor in
                harness.installs.append(editor.id)
                if harness.holds { await withCheckedContinuation { harness.gate = $0 } }
                if let error = harness.installError { throw error }
                harness.states[editor.id] = .installed(version: "1.0.0")
            },
            uninstall: { editor in
                harness.removals.append(editor.id)
                if let error = harness.removeError { throw error }
                harness.states[editor.id] = .notInstalled
            },
            writePackage: {
                if let error = harness.packageError { throw error }
                return URL(fileURLWithPath: "/tmp/package.vsix")
            },
            reveal: { harness.revealed.append($0) },
            socketPathFits: { harness.pathFits },
            pause: { seconds in await MainActor.run { harness.pauses.append(seconds) } }
        ))
    }

    private func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }

    func testRefreshOnlyReadsWhatIsThere() async {
        let harness = Harness()
        harness.editors = [editor("a", "Cursor"), editor("b", "Windsurf"), editor("c", "Code")]
        harness.states = ["a": .installed(version: "1.0.0"), "b": .installed(version: "1.0.0")]
        harness.running = ["a": [100, 101], "c": [300]]
        harness.listening = [101]
        let model = model(harness)

        model.refresh()
        XCTAssertEqual(model.rows.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(model.rows.map(\.isRunning), [true, false, true])
        XCTAssertEqual(model.rows.map(\.isListening), [false, false, false], "not known until the windows are asked")
        await settle()
        XCTAssertEqual(model.rows.map(\.isListening), [true, false, false], "one of Cursor's two processes answers")
        XCTAssertEqual(model.rows.map(\.state), [.installed(version: "1.0.0"), .installed(version: "1.0.0"), .notInstalled])
        XCTAssertTrue(harness.installs.isEmpty)
        XCTAssertTrue(harness.removals.isEmpty)
        XCTAssertTrue(harness.revealed.isEmpty)
        XCTAssertTrue(model.busy.isEmpty)

        // What was known is kept while the windows are asked again.
        model.refresh()
        XCTAssertEqual(model.rows.map(\.isListening), [true, false, false])
        harness.listening = []
        model.refresh()
        await settle()
        XCTAssertEqual(model.rows.map(\.isListening), [false, false, false])
    }

    func testInstallingIsAskedOnceAndShownWhileItRuns() async {
        let harness = Harness()
        harness.editors = [editor("a", "Cursor")]
        harness.holds = true
        let model = model(harness)
        model.refresh()

        model.install("a")
        model.install("a")
        model.remove("a")
        await settle()
        XCTAssertEqual(harness.installs, ["a"], "a second press while it runs does nothing")
        XCTAssertTrue(harness.removals.isEmpty)
        XCTAssertEqual(model.busy, ["a"])

        harness.gate?.resume()
        await settle()
        XCTAssertTrue(model.busy.isEmpty)
        XCTAssertEqual(model.rows.first?.state, .installed(version: "1.0.0"), "read again once it is done")
        XCTAssertTrue(model.failures.isEmpty)
        XCTAssertEqual(harness.pauses, [EditorTerminalJumpModel.settleDelay])
        XCTAssertEqual(harness.refreshes, 3, "at once, and again when the editor's windows have had a moment")

        model.install("unknown")
        await settle()
        XCTAssertEqual(harness.installs, ["a"], "only an editor that is listed")
    }

    func testAFailureIsShownForThatEditorUntilTheNextAttempt() async {
        let harness = Harness()
        harness.editors = [editor("a", "Cursor"), editor("b", "Windsurf")]
        harness.states = ["b": .installed(version: "1.0.0")]
        harness.installError = EditorExtensionInstaller.InstallError.editorRefused
        harness.removeError = EditorExtensionInstaller.InstallError.editorRefused
        let model = model(harness)
        model.refresh()

        model.install("a")
        model.remove("b")
        await settle()
        XCTAssertEqual(model.failures, ["a": .install, "b": .remove])
        XCTAssertEqual(model.rows.map(\.state), [.notInstalled, .installed(version: "1.0.0")])

        harness.installError = nil
        model.install("a")
        await settle()
        XCTAssertEqual(model.failures, ["b": .remove])
        XCTAssertEqual(model.rows.first?.state, .installed(version: "1.0.0"))

        harness.removeError = nil
        model.remove("b")
        await settle()
        XCTAssertTrue(model.failures.isEmpty)
        XCTAssertEqual(harness.removals, ["b", "b"])
    }

    func testThePackageIsShownInFinderOrItsFailureSaid() {
        let harness = Harness()
        let model = model(harness)
        model.revealPackage()
        XCTAssertEqual(harness.revealed.map(\.path), ["/tmp/package.vsix"])
        XCTAssertFalse(model.packageFailed)

        harness.packageError = EditorExtensionInstaller.InstallError.packageUnavailable
        model.revealPackage()
        XCTAssertEqual(harness.revealed.count, 1)
        XCTAssertTrue(model.packageFailed)
        harness.packageError = nil
        model.revealPackage()
        XCTAssertFalse(model.packageFailed)
    }

    func testAHomeFolderTooLongForTheSocketIsSaid() {
        let harness = Harness()
        let model = model(harness)
        model.refresh()
        XCTAssertTrue(model.socketPathFits)
        harness.pathFits = false
        model.refresh()
        XCTAssertFalse(model.socketPathFits)
    }

    func testTheWordsSayWhatIsThereAndWhatTheButtonDoes() {
        typealias P = EditorTerminalJumpPresentation
        func row(_ state: EditorExtensionInstaller.State, running: Bool, listening: Bool) -> EditorTerminalJumpModel.Row {
            .init(editor: editor("a", "Cursor"), state: state, isRunning: running, isListening: listening)
        }
        let installed = EditorExtensionInstaller.State.installed(version: EditorTerminalExtension.version)
        let older = EditorExtensionInstaller.State.installed(version: "0.9.0")
        let statuses = [
            P.status(row(.notInstalled, running: true, listening: false)),
            P.status(row(.notInstalled, running: true, listening: true)),
            P.status(row(installed, running: true, listening: true)),
            P.status(row(installed, running: true, listening: false)),
            P.status(row(installed, running: false, listening: false)),
            P.status(row(older, running: true, listening: true)),
        ]
        XCTAssertEqual(statuses[0], "Not installed")
        XCTAssertTrue(statuses[1].hasPrefix("Removed."), "removing it does not stop the copies already loaded")
        XCTAssertEqual(statuses[2], "Installed and running")
        XCTAssertTrue(statuses[3].contains("another profile"), "reloading is not always enough, and that is said")
        XCTAssertEqual(statuses[4], "Installed")
        XCTAssertEqual(statuses[5], "Installed. An update is available.")
        XCTAssertEqual(Set(statuses).count, statuses.count)

        XCTAssertEqual(P.action(row(.notInstalled, running: false, listening: false)), .install)
        XCTAssertEqual(P.action(row(.notInstalled, running: true, listening: true)), .install)
        XCTAssertEqual(P.action(row(installed, running: false, listening: false)), .remove)
        XCTAssertEqual(P.action(row(older, running: false, listening: false)), .update)
        XCTAssertEqual(P.actionTitle(row(.notInstalled, running: false, listening: false)), "Install")
        XCTAssertEqual(P.actionTitle(row(installed, running: false, listening: false)), "Remove")
        XCTAssertEqual(P.actionTitle(row(older, running: false, listening: false)), "Update")
        XCTAssertNotEqual(P.message(.install), P.message(.remove))

        let keys = statuses + [P.title, P.subtitle, P.noEditors, P.manualTitle, P.manualSubtitle, P.showPackage,
                               P.packageFailed, P.pathTooLong, "Install", "Remove", "Update",
                               P.message(.install), P.message(.remove)]
        for key in keys {
            XCTAssertEqual(L10n.string(key, language: .english), key)
            XCTAssertNotEqual(L10n.string(key, language: .simplifiedChinese), key, key)
        }
    }
}
