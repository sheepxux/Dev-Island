import AppKit
import Darwin
import Foundation

/// Finds the editors Dev Island can add its terminal extension to, says
/// whether it is there, and adds or removes it when the user asks.
///
/// Adding and removing are done by the editor itself, through the command
/// line tool inside its own application bundle, the same one its "Install
/// from VSIX" command uses. Dev Island writes the package to its own folder
/// and hands the editor that file. It never copies anything into an editor's
/// folders, never edits an editor's settings, and does neither of these
/// things unless the user pressed the button for that editor.
public enum EditorExtensionInstaller {
    public struct Editor: Equatable, Sendable, Identifiable {
        public let bundleIdentifier: String
        /// The name the editor gives itself, such as "Cursor".
        public let name: String
        public let applicationURL: URL
        let commandLineTool: URL
        let extensionsDirectory: URL

        public var id: String { bundleIdentifier }
    }

    public enum State: Equatable, Sendable {
        case notInstalled
        /// Installed, in the version named. A window opened before it was
        /// installed has to be reloaded before it listens.
        case installed(version: String)
    }

    public enum InstallError: Error, Equatable {
        /// The editor's own tool ended with an error, or did not end.
        case editorRefused
        /// The package could not be written to Dev Island's folder.
        case packageUnavailable
    }

    /// Editors built on VS Code that keep the usual layout. One that is not
    /// listed can still install the package by hand.
    static let knownBundleIdentifiers = [
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92",   // Cursor
        "com.exafunction.windsurf",        // Windsurf
        "com.vscodium",
        "com.trae.app",
        "com.trae.solo.app",
        "dev.kiro.desktop",
    ]

    static let packageDirectoryRelativePath = "Library/Application Support/island-app/editor-extension"
    static let maximumProductBytes = 4 * 1_024 * 1_024
    /// An editor's list of installed extensions, with many installed.
    static let maximumListBytes = 16 * 1_024 * 1_024
    /// The editor's tool starts a copy of the editor to do its work.
    static let toolTimeout: TimeInterval = 120

    /// The listed editors that are installed on this Mac and look as
    /// expected inside.
    @MainActor
    public static func installedEditors() -> [Editor] {
        installedEditors(
            applicationURL: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        )
    }

    static func installedEditors(applicationURL: (String) -> URL?, homeDirectory: URL) -> [Editor] {
        knownBundleIdentifiers.compactMap { identifier in
            applicationURL(identifier).flatMap {
                editor(bundleIdentifier: identifier, applicationURL: $0, homeDirectory: homeDirectory)
            }
        }
    }

    /// Reads what the editor says about itself: its name, the name of its
    /// command line tool, and the folder under the user's home it keeps its
    /// data in. `nil` unless all three are plain, and the tool exists inside
    /// the application.
    static func editor(bundleIdentifier: String, applicationURL: URL, homeDirectory: URL) -> Editor? {
        let resources = applicationURL.appendingPathComponent("Contents/Resources/app", isDirectory: true)
        let productURL = resources.appendingPathComponent("product.json")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: productURL.path),
              let size = attributes[.size] as? Int, size > 0, size <= maximumProductBytes,
              let data = try? Data(contentsOf: productURL),
              let product = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let toolName = (product["applicationName"] as? String).flatMap(plainName),
              let dataFolder = (product["dataFolderName"] as? String).flatMap(dataFolderName) else { return nil }
        let name = (product["nameShort"] as? String).flatMap(displayName)
            ?? applicationURL.deletingPathExtension().lastPathComponent
        let tool = resources.appendingPathComponent("bin/\(toolName)")
        // The tool must be a file of the application itself, not a link out
        // of it, and one that only its owner (the system or this user) can
        // change.
        let resolved = tool.resolvingSymlinksInPath().path
        let bundle = applicationURL.resolvingSymlinksInPath().path
        var information = stat()
        guard resolved.hasPrefix(bundle + "/"), resolved.utf8.count <= 4_096,
              lstat(resolved, &information) == 0,
              (information.st_mode & S_IFMT) == S_IFREG,
              information.st_uid == 0 || information.st_uid == geteuid(),
              (information.st_mode & 0o022) == 0,
              (information.st_mode & 0o111) != 0 else { return nil }
        return Editor(
            bundleIdentifier: bundleIdentifier,
            name: name,
            applicationURL: applicationURL,
            commandLineTool: URL(fileURLWithPath: resolved),
            extensionsDirectory: homeDirectory.appendingPathComponent(dataFolder, isDirectory: true)
                .appendingPathComponent("extensions", isDirectory: true)
        )
    }

    /// Letters, digits, `-` and `_` only: the name of a file in `bin`.
    static func plainName(_ raw: String) -> String? {
        guard (1...64).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ byte in
                  (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                      || byte == 0x2D || byte == 0x5F
              }) else { return nil }
        return raw
    }

    /// A single hidden folder name such as `.cursor`.
    static func dataFolderName(_ raw: String) -> String? {
        guard raw.hasPrefix("."), (2...64).contains(raw.utf8.count), !raw.contains(".."),
              raw.utf8.dropFirst().allSatisfy({ byte in
                  (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                      || byte == 0x2D || byte == 0x5F || byte == 0x2E
              }) else { return nil }
        return raw
    }

    static func displayName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 64,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return trimmed
    }

    // MARK: - Is it there

    /// Read from the editor's extensions folder. The editor keeps a list of
    /// what is installed there, `extensions.json`, and that list decides:
    /// after a removal the extension's folder stays on disk for a while,
    /// but it is no longer listed. Only an editor that keeps no such list
    /// is judged by its folders.
    public static func state(of editor: Editor) -> State {
        let directory = editor.extensionsDirectory
        if let listed = listedVersions(in: directory) {
            guard let newest = newest(listed) else { return .notInstalled }
            return .installed(version: newest)
        }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return .notInstalled
        }
        let removed = removedFolders(in: directory)
        let prefix = EditorTerminalExtension.identifier + "-"
        let versions = names.compactMap { name -> String? in
            guard name.lowercased().hasPrefix(prefix), !removed.contains(name) else { return nil }
            let version = String(name.dropFirst(prefix.count))
            guard isVersion(version) else { return nil }
            var isDirectory: ObjCBool = false
            let path = directory.appendingPathComponent(name).path
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
                ? version : nil
        }
        guard let newest = newest(versions) else { return .notInstalled }
        return .installed(version: newest)
    }

    private static func newest(_ versions: [String]) -> String? {
        versions.max(by: { $0.compare($1, options: .numeric) == .orderedAscending })
    }

    /// The versions of this extension the editor lists as installed, or
    /// `nil` when the editor keeps no readable list.
    static func listedVersions(in directory: URL) -> [String]? {
        let url = directory.appendingPathComponent("extensions.json")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int, size <= maximumListBytes,
              let data = try? Data(contentsOf: url),
              let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        return entries.compactMap { entry in
            guard let entry = entry as? [String: Any],
                  let identifier = (entry["identifier"] as? [String: Any])?["id"] as? String,
                  identifier.lowercased() == EditorTerminalExtension.identifier,
                  let version = entry["version"] as? String, isVersion(version) else { return nil }
            return version
        }
    }

    /// An editor removes an extension's folder only when it next starts;
    /// until then it lists the folder in `.obsolete`.
    static func removedFolders(in directory: URL) -> Set<String> {
        let url = directory.appendingPathComponent(".obsolete")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int, size <= maximumProductBytes,
              let data = try? Data(contentsOf: url),
              let listed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        return Set(listed.compactMap { ($0.value as? Bool) == true ? $0.key : nil })
    }

    /// Whether an installed version is older than the one Dev Island has.
    public static func isOutdated(_ version: String) -> Bool {
        version.compare(EditorTerminalExtension.version, options: .numeric) == .orderedAscending
    }

    /// Whether the extension can open its socket for this user at all. A
    /// socket's path may be at most 103 bytes, and the folder is under the
    /// home folder.
    public static func socketPathFits(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let name = String(repeating: "0", count: 16) + "." + EditorTerminalExtension.socketFileExtension
        let path = homeDirectory.path + "/" + EditorTerminalExtension.socketDirectoryRelativePath + "/" + name
        return path.utf8.count <= EditorTerminalExtension.maximumSocketPathBytes
    }

    /// `1.0.0`, with an optional target suffix such as `-darwin-arm64`.
    static func isVersion(_ text: String) -> Bool {
        let core = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.utf8.count <= 6 && $0.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 } }
            && text.utf8.count <= 48
    }

    /// Whether a window of the editor running as `processIdentifier`
    /// answers Dev Island right now. Waits on each window for up to a
    /// second, so it is not for the main thread.
    public static func isListening(processIdentifier: pid_t) -> Bool {
        EditorTerminalNavigator.hasListeningWindow(hostProcessIdentifier: processIdentifier)
    }

    // MARK: - The package

    /// Writes the package to Dev Island's own folder and returns where, for
    /// the editor's tool or for the user to install by hand.
    public static func writePackage(homeDirectory: URL? = nil) throws -> URL {
        let home = homeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        let directory = home.appendingPathComponent(packageDirectoryRelativePath, isDirectory: true)
        let url = directory.appendingPathComponent(EditorTerminalExtension.vsixFileName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let package = EditorTerminalExtension.vsix
            if (try? Data(contentsOf: url)) != package {
                try package.write(to: url, options: .atomic)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        } catch {
            throw InstallError.packageUnavailable
        }
        return url
    }

    // MARK: - Adding and removing

    /// Has the editor install the package. Returns once the editor's tool
    /// has finished and the extension's folder is there.
    public static func install(in editor: Editor) async throws {
        try await install(in: editor, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    static func install(in editor: Editor, homeDirectory: URL) async throws {
        let package = try writePackage(homeDirectory: homeDirectory)
        try await run(editor.commandLineTool, ["--install-extension", package.path, "--force"],
                      homeDirectory: homeDirectory)
        guard case .installed = state(of: editor) else { throw InstallError.editorRefused }
    }

    /// Has the editor remove the extension. Removing one that is not there
    /// is not an error.
    public static func uninstall(from editor: Editor) async throws {
        try await uninstall(from: editor, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    static func uninstall(from editor: Editor, homeDirectory: URL) async throws {
        guard case .installed = state(of: editor) else { return }
        try await run(editor.commandLineTool, ["--uninstall-extension", EditorTerminalExtension.identifier],
                      homeDirectory: homeDirectory)
    }

    /// Runs the editor's tool with a small fixed environment and nothing on
    /// its input. Its output is not read.
    ///
    /// The tool is a script that starts the editor's own program as a child
    /// and waits for it, so it is started as the head of a process group,
    /// and giving up on it ends the whole group. Ending only the script
    /// would leave the editor's program running.
    static func run(
        _ tool: URL,
        _ arguments: [String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        timeout: TimeInterval = toolTimeout
    ) async throws {
        var environment = [
            "HOME": homeDirectory.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
        ]
        for name in ["USER", "LOGNAME", "TMPDIR"] {
            environment[name] = ProcessInfo.processInfo.environment[name]
        }
        let process = try spawn(tool.path, arguments, environment: environment)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var status: Int32 = 0
        while true {
            let finished = waitpid(process, &status, WNOHANG)
            if finished == process { break }
            if finished < 0, errno != EINTR { throw InstallError.editorRefused }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                // The group, then the script itself in case it left it.
                kill(-process, SIGTERM)
                kill(process, SIGTERM)
                try? await Task.sleep(for: .milliseconds(300))
                kill(-process, SIGKILL)
                kill(process, SIGKILL)
                while waitpid(process, &status, 0) < 0, errno == EINTR {}
                throw InstallError.editorRefused
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // WIFEXITED and WEXITSTATUS, which are macros in C.
        guard status & 0x7F == 0, (status >> 8) & 0xFF == 0 else { throw InstallError.editorRefused }
    }

    /// Starts `path` in a process group of its own, with empty input and
    /// its output discarded.
    private static func spawn(_ path: String, _ arguments: [String], environment: [String: String]) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw InstallError.editorRefused }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw InstallError.editorRefused }
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))

        var argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) }
        argv.append(nil)
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") }
        envp.append(nil)
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var process: pid_t = 0
        guard posix_spawn(&process, path, &actions, &attributes, argv, envp) == 0, process > 1 else {
            throw InstallError.editorRefused
        }
        return process
    }
}
