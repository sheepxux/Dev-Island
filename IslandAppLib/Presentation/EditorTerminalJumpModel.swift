import AppKit
import Foundation
import IslandCore
import Observation

/// What Settings shows about the terminal extension for each editor on this
/// Mac, and the two things the user can ask for: install it, remove it.
///
/// Nothing here acts on its own. An editor is touched only from `install`
/// and `remove`, which Settings calls from a button, and both go through the
/// editor's own tool. Reading is all `refresh` does.
@MainActor
@Observable
public final class EditorTerminalJumpModel {
    public struct Row: Identifiable, Equatable {
        public let editor: EditorExtensionInstaller.Editor
        public var state: EditorExtensionInstaller.State
        /// The editor is open right now.
        public var isRunning: Bool
        /// At least one of its windows answers Dev Island.
        public var isListening: Bool

        public var id: String { editor.id }
    }

    public enum Failure: Equatable {
        case install
        case remove
    }

    struct Dependencies {
        var editors: @MainActor () -> [EditorExtensionInstaller.Editor]
        var state: (EditorExtensionInstaller.Editor) -> EditorExtensionInstaller.State
        var runningProcesses: @MainActor (String) -> [pid_t]
        var isListening: @Sendable (pid_t) async -> Bool
        var install: (EditorExtensionInstaller.Editor) async throws -> Void
        var uninstall: (EditorExtensionInstaller.Editor) async throws -> Void
        var writePackage: () throws -> URL
        var reveal: @MainActor (URL) -> Void
        var socketPathFits: () -> Bool
        var pause: @Sendable (TimeInterval) async -> Void

        static var live: Self {
            Self(
                editors: { EditorExtensionInstaller.installedEditors() },
                state: { EditorExtensionInstaller.state(of: $0) },
                runningProcesses: { identifier in
                    NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                        .filter { !$0.isTerminated }.map(\.processIdentifier)
                },
                isListening: { process in
                    await Task.detached(priority: .utility) {
                        EditorExtensionInstaller.isListening(processIdentifier: process)
                    }.value
                },
                install: { try await EditorExtensionInstaller.install(in: $0) },
                uninstall: { try await EditorExtensionInstaller.uninstall(from: $0) },
                writePackage: { try EditorExtensionInstaller.writePackage() },
                reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
                socketPathFits: { EditorExtensionInstaller.socketPathFits() },
                pause: { try? await Task.sleep(for: .seconds($0)) }
            )
        }
    }

    public private(set) var rows: [Row] = []
    /// Editors whose tool is at work.
    public private(set) var busy: Set<String> = []
    public private(set) var failures: [String: Failure] = [:]
    /// The package for installing by hand could not be written.
    public private(set) var packageFailed = false
    /// Whether the extension can work for this user at all: its socket has
    /// to fit under the home folder.
    public private(set) var socketPathFits = true

    /// How long an editor's open windows are given to notice a change
    /// before they are asked again.
    static let settleDelay: TimeInterval = 3

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var generation = 0

    public convenience init() {
        self.init(dependencies: .live)
    }

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    /// Reads which editors are here, whether each has the extension and
    /// whether its windows answer. Changes nothing.
    public func refresh() {
        generation += 1
        let current = generation
        socketPathFits = dependencies.socketPathFits()
        let editors = dependencies.editors()
        var listening: [String: Bool] = [:]
        for row in rows { listening[row.id] = row.isListening }
        rows = editors.map { editor in
            Row(editor: editor, state: dependencies.state(editor),
                isRunning: !dependencies.runningProcesses(editor.bundleIdentifier).isEmpty,
                isListening: listening[editor.id] ?? false)
        }
        let processes = Dictionary(uniqueKeysWithValues: editors.map {
            ($0.id, dependencies.runningProcesses($0.bundleIdentifier))
        })
        let isListening = dependencies.isListening
        Task { @MainActor [weak self] in
            var answers: [String: Bool] = [:]
            for (identifier, pids) in processes {
                var any = false
                for pid in pids where !any { any = await isListening(pid) }
                answers[identifier] = any
            }
            guard let self, self.generation == current else { return }
            for index in self.rows.indices {
                self.rows[index].isListening = answers[self.rows[index].id] ?? false
            }
        }
    }

    /// The user pressed Install for this editor.
    public func install(_ identifier: String) {
        act(on: identifier, failure: .install) { [dependencies] in try await dependencies.install($0) }
    }

    /// The user pressed Remove for this editor.
    public func remove(_ identifier: String) {
        act(on: identifier, failure: .remove) { [dependencies] in try await dependencies.uninstall($0) }
    }

    /// Writes the package and shows it in Finder, for an editor that is not
    /// listed.
    public func revealPackage() {
        do {
            dependencies.reveal(try dependencies.writePackage())
            packageFailed = false
        } catch {
            packageFailed = true
        }
    }

    private func act(
        on identifier: String,
        failure: Failure,
        _ work: @escaping (EditorExtensionInstaller.Editor) async throws -> Void
    ) {
        guard !busy.contains(identifier), let editor = rows.first(where: { $0.id == identifier })?.editor else { return }
        busy.insert(identifier)
        failures.removeValue(forKey: identifier)
        Task { @MainActor [weak self] in
            var failed = false
            do { try await work(editor) } catch { failed = true }
            guard let self else { return }
            self.busy.remove(identifier)
            if failed { self.failures[identifier] = failure }
            self.refresh()
            // The editor's open windows pick the change up a moment later.
            await self.dependencies.pause(Self.settleDelay)
            self.refresh()
        }
    }
}

/// The words Settings uses for it. English keys for `L10n`.
enum EditorTerminalJumpPresentation {
    static let title = "Editor Terminals"
    static let subtitle =
        "In editors built on VS Code, show the terminal a session runs in when you click it. This needs a small extension in the editor. Dev Island installs it with the editor's own tool when you press Install. The extension only tells Dev Island which shell each terminal runs, and shows one when asked."
    static let noEditors = "No supported editor was found on this Mac."
    static let manualTitle = "Other Editors"
    static let manualSubtitle =
        "Any editor built on VS Code can install the extension file with its \"Install from VSIX\" command."
    static let showPackage = "Show Extension File"
    static let packageFailed = "The extension file could not be written."

    static let pathTooLong =
        "The extension cannot work for this account: the path of your home folder is too long for its socket."

    enum Action: Equatable { case install, update, remove }

    static func status(_ row: EditorTerminalJumpModel.Row) -> String {
        switch row.state {
        case .notInstalled:
            // Removing it does not stop the copies already loaded.
            return row.isListening
                ? "Removed. Its open windows keep answering until they are reloaded."
                : "Not installed"
        case .installed(let version):
            if EditorExtensionInstaller.isOutdated(version) { return "Installed. An update is available." }
            if row.isListening { return "Installed and running" }
            return row.isRunning
                ? "Installed, but no open window answers yet. Reload the editor's windows. A window that uses another profile needs the extension installed in that profile."
                : "Installed"
        }
    }

    static func action(_ row: EditorTerminalJumpModel.Row) -> Action {
        switch row.state {
        case .notInstalled: return .install
        case .installed(let version): return EditorExtensionInstaller.isOutdated(version) ? .update : .remove
        }
    }

    static func actionTitle(_ row: EditorTerminalJumpModel.Row) -> String {
        switch action(row) {
        case .install: return "Install"
        case .update: return "Update"
        case .remove: return "Remove"
        }
    }

    static func message(_ failure: EditorTerminalJumpModel.Failure) -> String {
        switch failure {
        case .install: return "The editor could not install the extension."
        case .remove: return "The editor could not remove the extension."
        }
    }
}
