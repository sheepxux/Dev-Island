import Darwin
import Foundation
import XCTest
@testable import IslandCore

// MARK: - The package

final class EditorTerminalExtensionPackageTests: XCTestCase {
    func testTheChecksumIsTheOneEveryZipReaderComputes() {
        XCTAssertEqual(StoredZipArchive.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(StoredZipArchive.crc32(Data()), 0)
    }

    func testThePackageIsAZipTheSystemReadsWithEveryFileIntact() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-vsix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let package = directory.appendingPathComponent(EditorTerminalExtension.vsixFileName)
        try EditorTerminalExtension.vsix.write(to: package)
        XCTAssertEqual(EditorTerminalExtension.vsix, EditorTerminalExtension.vsix, "the same bytes every time")

        func unzip(_ arguments: [String]) throws -> (status: Int32, output: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        let test = try unzip(["-t", package.path])
        XCTAssertEqual(test.status, 0, test.output)
        let listing = try unzip(["-Z1", package.path])
        XCTAssertEqual(listing.output.split(separator: "\n").map(String.init), [
            "[Content_Types].xml", "extension.vsixmanifest", "extension/package.json",
            "extension/extension.js", "extension/README.md", "extension/LICENSE.txt",
        ])
        let source = try unzip(["-p", package.path, "extension/extension.js"])
        XCTAssertEqual(source.output, EditorTerminalExtension.source)
    }

    func testTheManifestsNameTheSameExtension() throws {
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(EditorTerminalExtension.packageManifest.utf8)) as? [String: Any])
        XCTAssertEqual(manifest["name"] as? String, "terminal-jump")
        XCTAssertEqual(manifest["publisher"] as? String, "devisland")
        XCTAssertEqual(manifest["version"] as? String, EditorTerminalExtension.version)
        XCTAssertEqual(manifest["main"] as? String, "./extension.js")
        XCTAssertEqual(manifest["extensionKind"] as? [String], ["ui"], "it runs on this Mac, not on a remote host")
        XCTAssertEqual(manifest["activationEvents"] as? [String], ["onStartupFinished"])
        XCTAssertNil(manifest["contributes"], "no commands, settings, views or menus")
        XCTAssertNil(manifest["dependencies"])
        XCTAssertEqual(EditorTerminalExtension.identifier, "devisland.terminal-jump")

        let xml = EditorTerminalExtension.vsixManifest
        XCTAssertTrue(xml.contains(#"Id="terminal-jump" Version="\#(EditorTerminalExtension.version)" Publisher="devisland""#))
        XCTAssertTrue(xml.contains(#"<InstallationTarget Id="Microsoft.VisualStudio.Code" />"#))
        XCTAssertTrue(xml.contains(#"Path="extension/package.json""#))
        XCTAssertNoThrow(try XMLDocument(xmlString: xml))
        XCTAssertNoThrow(try XMLDocument(xmlString: EditorTerminalExtension.contentTypes))
    }

    /// What the extension is allowed to touch, read off its own source.
    func testTheSourceReachesForNothingBeyondItsSocket() {
        let source = EditorTerminalExtension.source
        let required = Set(source.components(separatedBy: "require('").dropFirst().compactMap {
            $0.components(separatedBy: "')").first
        })
        XCTAssertEqual(required, ["vscode", "net", "fs", "os", "path", "crypto"])
        XCTAssertFalse(source.contains("require(\""), "every module is named in one way, so the list above is complete")
        for forbidden in ["child_process", "http", "fetch(", "eval(", "Function(", "import(", "sendText",
                          "onDidWriteTerminalData", "shellIntegration", "getConfiguration", "executeCommand", "clipboard",
                          "process.env", "readFile", "writeFile"] {
            XCTAssertFalse(source.contains(forbidden), forbidden)
        }
        XCTAssertTrue(source.contains("'Library', 'Application Support', 'island-app', 'editors'"))
        XCTAssertEqual(EditorTerminalExtension.socketDirectoryRelativePath,
                       "Library/Application Support/island-app/editors")
        XCTAssertTrue(source.contains("const PROTOCOL = \(EditorTerminalExtension.protocolVersion);"))
        XCTAssertTrue(source.contains("const MAXIMUM_REQUEST_BYTES = \(EditorTerminalExtension.maximumRequestBytes);"))
        XCTAssertTrue(source.contains("const MAXIMUM_TERMINALS = \(EditorTerminalExtension.maximumTerminals);"))
    }
}

// MARK: - Reading what a window says

final class EditorTerminalNavigatorParsingTests: XCTestCase {
    func testOnlyTheExtensionsOwnSocketNamesAreSockets() {
        XCTAssertTrue(EditorTerminalNavigator.isSocketName("0123456789abcdef.sock"))
        for bad in ["0123456789abcde.sock", "0123456789abcdefg.sock", "0123456789ABCDEF.sock", "0123456789abcdef.txt",
                    "../23456789abcdef.sock", "0123456789abcdef.sock ", "", ".sock"] {
            XCTAssertFalse(EditorTerminalNavigator.isSocketName(bad), bad)
        }
    }

    func testAWindowsAnswerIsReadAsProcessIdsAndNothingMore() throws {
        let folder = "/Users/someone/project"
        let window = try XCTUnwrap(EditorTerminalNavigator.Window([
            "terminals": [["pid": 4242], ["pid": 1], ["pid": 0], ["pid": -5], ["pid": true], ["pid": 12.5],
                          ["pid": "77"], ["pid": 5_000_000_000], "junk", ["other": 9], ["pid": 4343]],
            "remote": NSNull(),
            "workspace": folder,
        ]))
        XCTAssertEqual(window.shells, [4242, 4343])
        XCTAssertFalse(window.isRemote)
        XCTAssertEqual(window.workspacePath, folder, "kept as given; nothing on disk is looked at yet")
        for bad in ["relative/path", "", "/a\nb", "/" + String(repeating: "a", count: 5_000)] {
            XCTAssertNil(EditorTerminalNavigator.Window(["terminals": [Any](), "remote": NSNull(), "workspace": bad])?
                .workspacePath, bad.prefix(20).description)
        }
        XCTAssertNil(EditorTerminalNavigator.Window(["terminals": [Any](), "remote": NSNull(), "workspace": 7])?.workspacePath)

        XCTAssertNil(EditorTerminalNavigator.Window(["remote": NSNull()]), "no list of terminals is no answer")
        XCTAssertNil(EditorTerminalNavigator.Window(["terminals": "none"]))
        let many = (0..<400).map { ["pid": 100 + $0] }
        XCTAssertEqual(EditorTerminalNavigator.Window(["terminals": many, "remote": NSNull()])?.shells.count, 256)
    }

    /// A remote window's process ids belong to another machine.
    func testAnythingButAnExplicitNullMeansTheWindowIsRemote() {
        func isRemote(_ value: Any?) -> Bool? {
            var answer: [String: Any] = ["terminals": [[String: Any]]()]
            if let value { answer["remote"] = value }
            return EditorTerminalNavigator.Window(answer)?.isRemote
        }
        XCTAssertEqual(isRemote(NSNull()), false)
        XCTAssertEqual(isRemote("ssh-remote"), true)
        XCTAssertEqual(isRemote(""), true)
        XCTAssertEqual(isRemote(false), true)
        XCTAssertEqual(isRemote(nil), true, "a window that does not say is not taken for local")
    }

    /// The real folder of the system's temporary directory, which is
    /// itself reached through a link.
    private func physicalTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-workspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let resolved = try XCTUnwrap(realpath(directory.path, nil))
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    func testAWorkspaceIsOpenedOnlyByItsRealPath() throws {
        let directory = try physicalTemporaryDirectory()
        let workspaceFile = directory.appendingPathComponent("mine.code-workspace")
        let otherFile = directory.appendingPathComponent("notes.txt")
        try Data("{}".utf8).write(to: workspaceFile)
        try Data("x".utf8).write(to: otherFile)

        XCTAssertEqual(EditorTerminalNavigator.workspaceURL(directory.path)?.path, directory.path)
        XCTAssertEqual(EditorTerminalNavigator.workspaceURL(workspaceFile.path)?.path, workspaceFile.path)
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(otherFile.path), "a file that is not a workspace")
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(directory.path + "/missing"))
        XCTAssertNil(EditorTerminalNavigator.workspaceURL("relative/path"))
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(""))
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(directory.path + "\n"))
        XCTAssertNil(EditorTerminalNavigator.workspaceURL("/" + String(repeating: "a", count: 5_000)))

        // macOS hands an editor the path with every link resolved, and the
        // editor looks for the window by the path it was opened with. A
        // window opened through a link would not be found: a second window
        // would open. Such a path is never handed over.
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory.appendingPathComponent("real"))
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("real/project"), withIntermediateDirectories: true)
        XCTAssertNotNil(EditorTerminalNavigator.workspaceURL(directory.path + "/real/project"))
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(directory.path + "/link/project"), "through a link")
        XCTAssertNil(EditorTerminalNavigator.workspaceURL("/tmp"), "itself a link to /private/tmp")
        XCTAssertNotNil(EditorTerminalNavigator.workspaceURL("/private/tmp"))
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(directory.path + "/"), "not the path as an editor writes it")
        XCTAssertNil(EditorTerminalNavigator.workspaceURL(directory.path + "/real/../real/project"))
    }

    /// A folder on a volume that stopped answering must not hold up a jump.
    func testLookingAtTheFolderIsGivenUpOnWhenTheDiskDoesNotAnswer() throws {
        let directory = try physicalTemporaryDirectory()
        XCTAssertEqual(EditorTerminalNavigator.boundedWorkspaceURL(directory.path)?.path, directory.path)
        let started = Date()
        XCTAssertNil(EditorTerminalNavigator.boundedWorkspaceURL(directory.path, timeout: 0.2) { _ in
            usleep(1_500_000)
            return URL(fileURLWithPath: "/private/tmp")
        })
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testDescentIsFollowedUpwardsAFewStepsAndNoFurther() {
        let parents: [pid_t: pid_t] = [50: 40, 40: 30, 30: 20, 20: 1, 90: 91, 91: 90]
        func descends(_ process: pid_t, _ ancestor: pid_t) -> Bool {
            EditorTerminalNavigator.descends(process, from: ancestor) { parents[$0] }
        }
        XCTAssertTrue(descends(50, 50))
        XCTAssertTrue(descends(50, 40))
        XCTAssertTrue(descends(50, 20))
        XCTAssertFalse(descends(20, 50), "an ancestor does not descend from its child")
        XCTAssertFalse(descends(50, 77))
        XCTAssertFalse(descends(90, 77), "a loop ends")
        var chain: [pid_t: pid_t] = [:]
        for pid in 100..<130 { chain[pid_t(pid)] = pid_t(pid + 1) }
        XCTAssertTrue(EditorTerminalNavigator.descends(100, from: 108) { chain[$0] })
        XCTAssertFalse(EditorTerminalNavigator.descends(100, from: 109) { chain[$0] }, "eight steps up, not nine")
        XCTAssertTrue(EditorTerminalNavigator.descends(getpid(), from: getppid()), "against the kernel")
        XCTAssertFalse(EditorTerminalNavigator.descends(getppid(), from: getpid()))
    }

    func testTheKernelNamesTheTerminalAProcessSitsOn() {
        let finished = Process()
        finished.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        XCTAssertNoThrow(try finished.run())
        finished.waitUntilExit()
        XCTAssertNil(EditorTerminalNavigator.controllingTerminal(of: finished.processIdentifier), "no such process")
        XCTAssertNil(EditorTerminalNavigator.terminalDevice(named: "ttyszz9999"))
        XCTAssertNil(EditorTerminalNavigator.terminalDevice(named: "../etc/passwd"))
        XCTAssertNil(EditorTerminalNavigator.terminalDevice(named: "null"), "a device, but not a terminal by name")
    }
}

// MARK: - The folder of sockets

final class EditorTerminalSocketFolderTests: XCTestCase {
    private func shortHome() throws -> URL {
        // A socket path may be at most 103 bytes, so the folder is short.
        let home = URL(fileURLWithPath: "/private/tmp/di-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    private func listen(at path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        XCTAssertLessThan(bytes.count, MemoryLayout.size(ofValue: address.sun_path))
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(descriptor, 4) == 0 else {
            close(descriptor)
            throw POSIXError(.EADDRINUSE)
        }
        return descriptor
    }

    func testOnlyThisUsersSocketsInAFolderNobodyElseCanWriteToAreAsked() throws {
        let home = try shortHome()
        let folder = home.appendingPathComponent("e", isDirectory: true)
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: folder), [], "no folder, no windows")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let first = try listen(at: folder.path + "/00000000000000aa.sock")
        let second = try listen(at: folder.path + "/00000000000000bb.sock")
        let misnamed = try listen(at: folder.path + "/window.sock")
        defer { [first, second, misnamed].forEach { close($0) } }
        try Data().write(to: folder.appendingPathComponent("00000000000000cc.sock"))   // a plain file

        XCTAssertEqual(EditorTerminalNavigator.sockets(in: folder),
                       [folder.path + "/00000000000000aa.sock", folder.path + "/00000000000000bb.sock"])

        try FileManager.default.setAttributes([.posixPermissions: 0o770], ofItemAtPath: folder.path)
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: folder), [], "others may put sockets there")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

        let link = home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: link), [], "a link is not the folder")
    }

    func testNoMoreWindowsAreAskedThanAnEditorCouldHave() throws {
        let home = try shortHome()
        let folder = home.appendingPathComponent("e", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var descriptors: [Int32] = []
        defer { descriptors.forEach { close($0) } }
        for index in 0..<(EditorTerminalNavigator.maximumWindows + 6) {
            descriptors.append(try listen(at: folder.path + "/" + String(format: "%016x", index) + ".sock"))
        }
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: folder).count, EditorTerminalNavigator.maximumWindows)
    }

    /// A window that says nothing, says too much, or hangs up early costs a
    /// bounded wait and yields no answer.
    func testAWindowThatDoesNotAnswerProperlyIsGivenUpOn() throws {
        let home = try shortHome()
        let folder = home.appendingPathComponent("e", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var environment = EditorTerminalNavigator.Environment.live
        environment.directory = folder
        // This test process answers for the window. Run from a terminal it
        // sits on one, which the cases below are not about.
        environment.controllingTerminal = { _ in nil }

        func answer(_ behaviour: @escaping @Sendable (Int32) -> Void, name: String) throws -> ([String: Any]?, TimeInterval) {
            let path = folder.path + "/" + name
            let listener = try listen(at: path)
            defer { close(listener) }
            Thread.detachNewThread {
                let connection = accept(listener, nil, nil)
                guard connection >= 0 else { return }
                var buffer = [UInt8](repeating: 0, count: 4_096)
                _ = read(connection, &buffer, buffer.count)
                behaviour(connection)
                close(connection)
            }
            let started = Date()
            let result = EditorTerminalNavigator.request(["v": 1, "op": "list"], socketPath: path,
                                                         hostProcessIdentifier: getpid(), environment: environment,
                                                         timeout: 0.4)
            return (result, Date().timeIntervalSince(started))
        }
        func send(_ text: String) -> @Sendable (Int32) -> Void {
            { connection in _ = text.withCString { write(connection, $0, strlen($0)) } }
        }

        let good = try answer(send(#"{"v":1,"terminals":[]}"# + "\n"), name: "0000000000000001.sock")
        XCTAssertNotNil(good.0)

        let silent = try answer({ _ in usleep(900_000) }, name: "0000000000000002.sock")
        XCTAssertNil(silent.0)
        XCTAssertLessThan(silent.1, 0.8, "the wait is bounded")

        XCTAssertNil(try answer(send(#"{"v":1,"terminals":[]}"#), name: "0000000000000003.sock").0,
                     "hung up before the line ended")
        XCTAssertNil(try answer(send(#"{"v":2,"terminals":[]}"# + "\n"), name: "0000000000000004.sock").0,
                     "another protocol")
        XCTAssertNil(try answer(send(#"{"v":1,"error":"unsupported"}"# + "\n"), name: "0000000000000005.sock").0)
        XCTAssertNil(try answer(send("[1,2,3]\n"), name: "0000000000000006.sock").0)
        XCTAssertNil(try answer(send("not json\n"), name: "0000000000000007.sock").0)
        let flood = String(repeating: "x", count: EditorTerminalNavigator.maximumResponseBytes + 4_096)
        XCTAssertNil(try answer(send(flood), name: "0000000000000008.sock").0, "more than an answer could be")

        // Whoever answers must belong to the editor being activated, and
        // must not sit on a terminal. Otherwise not a byte is sent.
        func heard(_ change: (inout EditorTerminalNavigator.Environment) -> Void, name: String) throws -> Int {
            let path = folder.path + "/" + name
            let listener = try listen(at: path)
            defer { close(listener) }
            let received = ByteCount()
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                defer { done.signal() }
                let connection = accept(listener, nil, nil)
                guard connection >= 0 else { return }
                defer { close(connection) }
                var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
                setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                var buffer = [UInt8](repeating: 0, count: 4_096)
                let count = read(connection, &buffer, buffer.count)
                received.set(max(count, 0))
                if count > 0 { _ = "{\"v\":1,\"terminals\":[]}\n".withCString { write(connection, $0, strlen($0)) } }
            }
            var changed = environment
            change(&changed)
            let result = EditorTerminalNavigator.request(["v": 1, "op": "list"], socketPath: path,
                                                         hostProcessIdentifier: getpid(), environment: changed, timeout: 0.3)
            XCTAssertEqual(result == nil, received.value == 0, name)
            _ = done.wait(timeout: .now() + 2)
            return received.value
        }
        XCTAssertGreaterThan(try heard({ _ in }, name: "0000000000000009.sock"), 0)
        XCTAssertEqual(try heard({ $0.descends = { _, _ in false } }, name: "000000000000000a.sock"), 0,
                       "not of that editor")
        XCTAssertEqual(try heard({ $0.controllingTerminal = { _ in 5 } }, name: "000000000000000b.sock"), 0,
                       "something started in one of the editor's terminals")

        XCTAssertNil(EditorTerminalNavigator.request(["v": 1, "op": "list"], socketPath: folder.path + "/0000000000000000.sock",
                                                     hostProcessIdentifier: getpid(), environment: environment, timeout: 0.3),
                     "nothing listens there")
    }
}

// MARK: - The extension itself, run by Node, asked by the navigator

/// The extension's own source is run under Node with a stand-in for the
/// editor's API, and the real navigator talks to it over the real socket.
/// The terminal is a real pseudo-terminal and the kernel says who sits on
/// it. What this does not cover is an editor: its API is imitated here.
final class EditorTerminalExtensionRunTests: XCTestCase {
    private static let node: String? = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "\(home)/.local/bin/node",
                          "\(home)/.volta/bin/node", "/usr/bin/node"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    private static let editorStandIn = #"""
        'use strict';
        const fs = require('fs');
        const config = JSON.parse(process.env.DEV_ISLAND_TEST_WINDOW);
        module.exports = {
          window: {
            terminals: config.terminals.map((entry) => ({
              get processId() {
                if (entry.pid === 'never') return new Promise(() => {});
                if (entry.pid === 'fails') return Promise.reject(new Error('no process'));
                return Promise.resolve(entry.pid);
              },
              show(preserveFocus) {
                fs.appendFileSync(config.log, 'show ' + entry.pid + ' ' + preserveFocus + '\n');
              },
            })),
          },
          workspace: {
            workspaceFile: config.workspaceFile
              ? { scheme: config.workspaceFile.scheme, fsPath: config.workspaceFile.path }
              : undefined,
            workspaceFolders: (config.folders || []).map((folder) => ({
              uri: { scheme: folder.scheme || 'file', fsPath: folder.path },
            })),
          },
          env: { remoteName: config.remote || undefined },
        };

        """#

    private static let driver = #"""
        'use strict';
        const extension = require('./extension.js');
        const context = { subscriptions: [] };
        extension.activate(context).then(() => {
          process.stdout.write('ready ' + context.subscriptions.length + '\n');
        });
        process.stdin.on('end', () => {
          extension.deactivate();
          process.exit(0);
        });
        process.stdin.resume();

        """#

    private final class Window {
        let process = Process()
        let input = Pipe()
        private(set) var subscriptions = -1
        private var isReady = false

        init(node: String, home: URL, extensionDirectory: URL, configuration: [String: Any],
             script: String = "run.js") throws {
            // Started in a session of its own, as an editor's helper is: it
            // has no terminal, wherever these tests are run from.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = ["-e", "use POSIX; POSIX::setsid(); exec @ARGV or exit 127", node,
                                 extensionDirectory.appendingPathComponent(script).path]
            process.currentDirectoryURL = extensionDirectory
            process.environment = [
                "HOME": home.path,
                "PATH": "/usr/bin:/bin",
                "DEV_ISLAND_TEST_WINDOW": String(decoding: try JSONSerialization.data(withJSONObject: configuration),
                                                 as: UTF8.self),
            ]
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            // A window that never says it is ready is ended, which ends the
            // wait below.
            let started = process
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { [weak self] in
                if self?.isReady == false, started.isRunning { started.terminate() }
            }
            var text = ""
            while !text.contains("\n") {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                text += String(decoding: chunk, as: UTF8.self)
            }
            isReady = true
            guard text.hasPrefix("ready ") else {
                process.terminate()
                throw XCTSkip("the extension did not start under Node: \(text.debugDescription)")
            }
            subscriptions = Int(text.dropFirst(6).trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
        }

        /// Closing the window: the extension is deactivated.
        func close() {
            try? input.fileHandleForWriting.close()
            let deadline = Date().addingTimeInterval(5)
            while process.isRunning, Date() < deadline { usleep(20_000) }
            if process.isRunning { process.terminate() }
        }
    }

    private struct Fixture {
        let node: String
        let home: URL
        let extensionDirectory: URL
        let log: URL
        var folder: URL { home.appendingPathComponent(EditorTerminalExtension.socketDirectoryRelativePath, isDirectory: true) }
        var environment: EditorTerminalNavigator.Environment {
            var environment = EditorTerminalNavigator.Environment.live
            environment.directory = folder
            return environment
        }
        var shown: [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
    }

    private func fixture() throws -> Fixture {
        guard let node = Self.node else { throw XCTSkip("Node is needed to run the extension's source") }
        // Short, because a socket path may be at most 103 bytes.
        let home = URL(fileURLWithPath: "/private/tmp/di-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
        let directory = home.appendingPathComponent("ext", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("node_modules/vscode"),
                                                withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try Data(EditorTerminalExtension.source.utf8).write(to: directory.appendingPathComponent("extension.js"))
        try Data(Self.driver.utf8).write(to: directory.appendingPathComponent("run.js"))
        try Data(Self.editorStandIn.utf8).write(to: directory.appendingPathComponent("node_modules/vscode/index.js"))
        return Fixture(node: node, home: home, extensionDirectory: directory, log: home.appendingPathComponent("shown.log"))
    }

    /// A copy of the extension with one waiting time shortened, so that
    /// what happens after a minute can be seen in a test.
    private func variant(_ fixture: Fixture, _ name: String, replacing constant: String, with value: String) throws -> String {
        let source = EditorTerminalExtension.source
        XCTAssertEqual(source.components(separatedBy: constant).count, 2, "exactly one \(constant)")
        try Data(source.replacingOccurrences(of: constant, with: value).utf8)
            .write(to: fixture.extensionDirectory.appendingPathComponent("\(name).js"))
        try Data(Self.driver.replacingOccurrences(of: "./extension.js", with: "./\(name).js").utf8)
            .write(to: fixture.extensionDirectory.appendingPathComponent("run-\(name).js"))
        return "run-\(name).js"
    }

    private func open(_ fixture: Fixture, terminals: [Any], folders: [String] = [], workspaceFile: [String: String]? = nil,
                      remote: String? = nil, script: String = "run.js") throws -> Window {
        var configuration: [String: Any] = [
            "terminals": terminals.map { ["pid": $0] },
            "folders": folders.map { ["path": $0] },
            "log": fixture.log.path,
        ]
        if let workspaceFile { configuration["workspaceFile"] = workspaceFile }
        if let remote { configuration["remote"] = remote }
        let window = try Window(node: fixture.node, home: fixture.home, extensionDirectory: fixture.extensionDirectory,
                                configuration: configuration, script: script)
        addTeardownBlock { window.close() }
        return window
    }

    /// A shell on a real pseudo-terminal: its process id and its terminal.
    private func terminal() throws -> (pid: pid_t, tty: String) {
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        script.arguments = ["-q", "/dev/null", "/bin/sh", "-c", "tty; echo shell:$$; exec /bin/sleep 120"]
        script.standardInput = FileHandle.nullDevice
        let output = Pipe()
        script.standardOutput = output
        script.standardError = FileHandle.nullDevice
        try script.run()
        addTeardownBlock { if script.isRunning { script.terminate() } }
        var text = ""
        let deadline = Date().addingTimeInterval(5)
        while text.range(of: #"shell:[0-9]+\s"#, options: .regularExpression) == nil, Date() < deadline {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            text += String(decoding: chunk, as: UTF8.self)
        }
        let tty = try XCTUnwrap(text.range(of: #"ttys[0-9]+"#, options: .regularExpression).map { String(text[$0]) }, text)
        let shell = try XCTUnwrap(text.range(of: #"shell:[0-9]+"#, options: .regularExpression)
            .flatMap { pid_t(text[$0].dropFirst(6)) }, text)
        return (shell, tty)
    }

    private func context(_ tty: String, inMultiplexer: Bool = false) throws -> SessionJumpContext {
        try XCTUnwrap(SessionJumpContext(terminalBundleIdentifier: "com.todesktop.230313mzl4w4u92",
                                         terminalProgram: "vscode", tty: tty,
                                         tmuxEnvironment: inMultiplexer ? "/tmp/tmux-501/default,1,0" : nil,
                                         tmuxPane: inMultiplexer ? "%1" : nil))
    }

    func testTheWindowThatHasTheSessionsTerminalShowsIt() throws {
        let fixture = try fixture()
        let session = try terminal()
        let workspace = fixture.home.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        // One window without the terminal, one with it among others.
        _ = try open(fixture, terminals: [Int(getpid()), "never", "fails"], folders: [fixture.home.path])
        let window = try open(fixture, terminals: [Int(getpid()), Int(session.pid), "never"], folders: [workspace.path])
        XCTAssertEqual(window.subscriptions, 1)
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: fixture.folder).count, 2)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fixture.folder.path)[.posixPermissions] as? Int, 0o700)

        let selection = EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                       environment: fixture.environment)
        XCTAssertEqual(selection?.workspace?.path, workspace.path)
        XCTAssertEqual(fixture.shown, ["show \(session.pid) false"], "that terminal, and with focus")

        XCTAssertTrue(EditorTerminalNavigator.hasListeningWindow(hostProcessIdentifier: getpid(),
                                                                 environment: fixture.environment))
        XCTAssertFalse(EditorTerminalNavigator.hasListeningWindow(hostProcessIdentifier: session.pid,
                                                                  environment: fixture.environment),
                       "the windows are this process's, not that one's")
    }

    func testNothingIsShownWhenNoWindowHasTheTerminal() throws {
        let fixture = try fixture()
        let session = try terminal()
        _ = try open(fixture, terminals: [Int(getpid())], folders: [fixture.home.path])

        XCTAssertNil(EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                    environment: fixture.environment))
        // A window that has it, but works on another machine: its process
        // ids are not this Mac's.
        _ = try open(fixture, terminals: [Int(session.pid)], folders: [fixture.home.path], remote: "ssh-remote")
        XCTAssertNil(EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                    environment: fixture.environment))
        XCTAssertEqual(fixture.shown, [])
    }

    func testAWindowIsNotAskedForAnotherEditorOrASessionInsideAMultiplexer() throws {
        let fixture = try fixture()
        let session = try terminal()
        _ = try open(fixture, terminals: [Int(session.pid)], folders: [fixture.home.path])

        // The window belongs to this test process, not to that one.
        XCTAssertNil(EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: session.pid,
                                                    environment: fixture.environment))
        XCTAssertNil(EditorTerminalNavigator.select(try context(session.tty, inMultiplexer: true),
                                                    hostProcessIdentifier: getpid(), environment: fixture.environment))
        XCTAssertNil(EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                    environment: fixture.environment, isCancelled: { true }))
        XCTAssertEqual(fixture.shown, [])
    }

    func testWhatAWindowSaysItHasOpen() throws {
        let fixture = try fixture()
        let session = try terminal()
        func workspace(folders: [String], file: [String: String]? = nil) throws -> URL?? {
            let window = try open(fixture, terminals: [Int(session.pid)], folders: folders, workspaceFile: file)
            defer { window.close() }
            return EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                  environment: fixture.environment).map(\.workspace)
        }
        let one = fixture.home.appendingPathComponent("one", isDirectory: true)
        let two = fixture.home.appendingPathComponent("two", isDirectory: true)
        let saved = fixture.home.appendingPathComponent("both.code-workspace")
        for folder in [one, two] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("{}".utf8).write(to: saved)

        XCTAssertEqual(try workspace(folders: [one.path])??.path, one.path)
        XCTAssertEqual(try workspace(folders: [one.path, two.path], file: ["scheme": "file", "path": saved.path])??.path,
                       saved.path, "a saved workspace is what opens its window")
        // The same folder, named through the link that /tmp is: the terminal
        // is shown, but nothing is handed to the editor to open.
        let linked = "/tmp/" + fixture.home.lastPathComponent + "/one"
        XCTAssertTrue(FileManager.default.fileExists(atPath: linked))
        XCTAssertEqual(try workspace(folders: [linked]), .some(nil))
        // The terminal is shown all the same; there is just nothing that
        // would bring that window forward.
        XCTAssertEqual(try workspace(folders: []), .some(nil))
        XCTAssertEqual(try workspace(folders: [one.path, two.path]), .some(nil), "several loose folders")
        XCTAssertEqual(try workspace(folders: [one.path, two.path], file: ["scheme": "untitled", "path": "/x"]), .some(nil))
        XCTAssertEqual(fixture.shown.count, 6)
    }

    func testClosingAWindowRemovesItsSocket() throws {
        let fixture = try fixture()
        let window = try open(fixture, terminals: [Int(getpid())])
        let sockets = EditorTerminalNavigator.sockets(in: fixture.folder)
        XCTAssertEqual(sockets.count, 1)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: sockets[0])[.posixPermissions] as? Int, 0o600)
        window.close()
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: fixture.folder), [])
    }

    /// A window that died without closing leaves its socket file, and
    /// nothing listens on it. A window that is only just starting looks the
    /// same for a moment, so a young one is left alone; the app simply gets
    /// no answer from it.
    func testACrashedWindowsSocketIsClearedOnlyOnceItIsOld() throws {
        let fixture = try fixture()
        let session = try terminal()
        let crashed = try open(fixture, terminals: [Int(session.pid)])
        let abandoned = try XCTUnwrap(EditorTerminalNavigator.sockets(in: fixture.folder).first)
        kill(crashed.process.processIdentifier, SIGKILL)
        crashed.process.waitUntilExit()
        XCTAssertTrue(FileManager.default.fileExists(atPath: abandoned))

        let next = try open(fixture, terminals: [Int(getpid())])
        XCTAssertTrue(EditorTerminalNavigator.sockets(in: fixture.folder).contains(abandoned),
                      "seconds old: it may be a window that is starting")
        XCTAssertNil(EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                    environment: fixture.environment))
        next.close()

        // The same, with "a minute" shortened to nothing.
        let impatient = try variant(fixture, "impatient", replacing: "const ABANDONED_AFTER_MS = 60000;",
                                    with: "const ABANDONED_AFTER_MS = -1;")
        let later = try open(fixture, terminals: [Int(getpid())], script: impatient)
        let after = EditorTerminalNavigator.sockets(in: fixture.folder)
        XCTAssertEqual(after.count, 1)
        XCTAssertFalse(after.contains(abandoned))
        later.close()
    }

    /// Should a window's socket file go missing, the window opens another.
    func testAWindowWhoseSocketWasRemovedOpensANewOne() throws {
        let fixture = try fixture()
        let session = try terminal()
        let watchful = try variant(fixture, "watchful", replacing: "const RECHECK_MS = 30000;", with: "const RECHECK_MS = 100;")
        let window = try open(fixture, terminals: [Int(session.pid)], script: watchful)
        let first = try XCTUnwrap(EditorTerminalNavigator.sockets(in: fixture.folder).first)
        try FileManager.default.removeItem(atPath: first)

        let deadline = Date().addingTimeInterval(5)
        while EditorTerminalNavigator.sockets(in: fixture.folder).isEmpty, Date() < deadline { usleep(50_000) }
        let second = try XCTUnwrap(EditorTerminalNavigator.sockets(in: fixture.folder).first)
        XCTAssertNotEqual(second, first)
        XCTAssertNotNil(EditorTerminalNavigator.select(try context(session.tty), hostProcessIdentifier: getpid(),
                                                       environment: fixture.environment))
        window.close()
        XCTAssertEqual(EditorTerminalNavigator.sockets(in: fixture.folder), [])
    }

    func testTheExtensionStaysOutOfAFolderOthersCanWriteTo() throws {
        let fixture = try fixture()
        try FileManager.default.createDirectory(at: fixture.folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o777])
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: fixture.folder.path)
        let window = try open(fixture, terminals: [Int(getpid())])
        XCTAssertEqual(window.subscriptions, 0, "it did not start listening")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), [])
    }

    /// The other side of the socket, spoken to directly.
    func testTheExtensionAnswersOnlyTheTwoRequestsItKnows() throws {
        let fixture = try fixture()
        _ = try open(fixture, terminals: [4242, "never"], folders: [fixture.home.path])
        let socket = try XCTUnwrap(EditorTerminalNavigator.sockets(in: fixture.folder).first)

        func raw(_ line: Data) throws -> String {
            let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(descriptor) }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(socket.utf8)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard connected == 0 else { throw POSIXError(.ECONNREFUSED) }
            var timeout = timeval(tv_sec: 4, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var enabled: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
            line.withUnsafeBytes { _ = write(descriptor, $0.baseAddress, $0.count) }
            var received = Data()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while true {
                let count = read(descriptor, &buffer, buffer.count)
                guard count > 0 else { break }
                received.append(contentsOf: buffer[0..<count])
            }
            return String(decoding: received, as: UTF8.self)
        }
        func object(_ text: String) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
        }

        let listing = try object(try raw(Data(#"{"v":1,"op":"list"}"#.utf8 + [0x0A])))
        XCTAssertEqual(Set(listing.keys), ["v", "remote", "workspace", "terminals"], "and nothing else about the window")
        XCTAssertEqual((listing["terminals"] as? [[String: Int]])?.map { $0["pid"] }, [4242],
                       "a terminal that never names its process does not hold up the answer")
        XCTAssertTrue(listing["remote"] is NSNull)

        XCTAssertEqual(try object(try raw(Data(#"{"v":1,"op":"focus","pid":4242}"#.utf8 + [0x0A])))["ok"] as? Bool, true)
        XCTAssertEqual(try object(try raw(Data(#"{"v":1,"op":"focus","pid":9}"#.utf8 + [0x0A])))["ok"] as? Bool, false)
        XCTAssertEqual(fixture.shown, ["show 4242 false"])

        for unknown in [#"{"v":2,"op":"list"}"#, #"{"v":1,"op":"run","command":"id"}"#, #"{"v":1,"op":"focus","pid":"4242"}"#,
                        #"{"v":1,"op":"focus"}"#, #"{"v":1}"#, "[]", "null", "garbage", #""list""#] {
            XCTAssertEqual(try object(try raw(Data(unknown.utf8 + [0x0A])))["error"] as? String, "unsupported", unknown)
        }
        // More than a request could be: the window hangs up without a word.
        XCTAssertEqual(try raw(Data(repeating: 0x61, count: EditorTerminalExtension.maximumRequestBytes + 64)), "")
        let long = Data(repeating: 0x61, count: EditorTerminalExtension.maximumRequestBytes + 8) + [0x0A]
        XCTAssertEqual(try raw(long), "")
        XCTAssertEqual(fixture.shown, ["show 4242 false"], "none of that showed anything")
    }
}

// MARK: - Editors and installing

final class EditorExtensionInstallerTests: XCTestCase {
    private func temporary() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-editors-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    /// An application laid out the way editors built on VS Code are.
    private func application(in root: URL, product: [String: Any]?, tool: String? = "edit",
                             toolScript: String = "#!/bin/sh\nexit 0\n") throws -> URL {
        let app = root.appendingPathComponent("Editor.app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources/app", isDirectory: true)
        try FileManager.default.createDirectory(at: resources.appendingPathComponent("bin"), withIntermediateDirectories: true)
        if let product {
            try JSONSerialization.data(withJSONObject: product).write(to: resources.appendingPathComponent("product.json"))
        }
        if let tool {
            let url = resources.appendingPathComponent("bin/\(tool)")
            try Data(toolScript.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return app
    }

    private let product: [String: Any] = ["nameShort": "Edit", "applicationName": "edit", "dataFolderName": ".edit"]

    func testAnEditorIsReadFromWhatItSaysAboutItself() throws {
        let root = try temporary()
        let home = root.appendingPathComponent("home", isDirectory: true)
        let app = try application(in: root, product: product)
        let editor = try XCTUnwrap(EditorExtensionInstaller.editor(bundleIdentifier: "com.example.edit",
                                                                   applicationURL: app, homeDirectory: home))
        XCTAssertEqual(editor.name, "Edit")
        XCTAssertEqual(editor.id, "com.example.edit")
        XCTAssertTrue(editor.commandLineTool.path.hasSuffix("/Editor.app/Contents/Resources/app/bin/edit"))
        XCTAssertEqual(editor.extensionsDirectory.path, home.path + "/.edit/extensions")

        let found = EditorExtensionInstaller.installedEditors(
            applicationURL: { $0 == "com.todesktop.230313mzl4w4u92" ? app : nil }, homeDirectory: home)
        XCTAssertEqual(found.map(\.bundleIdentifier), ["com.todesktop.230313mzl4w4u92"])
    }

    func testAnApplicationThatIsNotLaidOutAsExpectedIsNotAnEditor() throws {
        func editor(_ product: [String: Any]?, tool: String? = "edit") throws -> EditorExtensionInstaller.Editor? {
            let root = try temporary()
            return EditorExtensionInstaller.editor(bundleIdentifier: "x", applicationURL: try application(in: root, product: product, tool: tool),
                                                   homeDirectory: root)
        }
        XCTAssertNotNil(try editor(product))
        XCTAssertNil(try editor(nil), "no product file")
        XCTAssertNil(try editor(product, tool: nil), "no tool")
        XCTAssertNil(try editor(product, tool: "other"), "the tool it names is not there")
        for (key, bad) in [("applicationName", "../../bin/sh"), ("applicationName", "edit tool"), ("applicationName", ""),
                           ("dataFolderName", "edit"), ("dataFolderName", "."), ("dataFolderName", ".."),
                           ("dataFolderName", ".a/b"), ("dataFolderName", "../.ssh"), ("dataFolderName", ".a..b")] {
            var changed = product
            changed[key] = bad
            XCTAssertNil(try editor(changed), "\(key) = \(bad)")
        }
        var unnamed = product
        unnamed["nameShort"] = "bad\nname"
        XCTAssertEqual(try editor(unnamed)?.name, "Editor", "the application's own name is used instead")

        // A tool that is a link out of the application is not the editor's.
        let root = try temporary()
        let app = try application(in: root, product: product, tool: nil)
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("Contents/Resources/app/bin/edit"),
            withDestinationURL: URL(fileURLWithPath: "/bin/sh"))
        XCTAssertNil(EditorExtensionInstaller.editor(bundleIdentifier: "x", applicationURL: app, homeDirectory: root))
    }

    func testWhetherItIsInstalledIsReadFromTheEditorsFolder() throws {
        let root = try temporary()
        let editor = try XCTUnwrap(EditorExtensionInstaller.editor(
            bundleIdentifier: "x", applicationURL: try application(in: root, product: product), homeDirectory: root))
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled, "no folder yet")

        let extensions = editor.extensionsDirectory
        func add(_ name: String, file: Bool = false) throws {
            let url = extensions.appendingPathComponent(name)
            if file {
                try FileManager.default.createDirectory(at: extensions, withIntermediateDirectories: true)
                try Data().write(to: url)
            } else {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
        try add("someone.else-1.0.0")
        try add("devisland.terminal-jump-extras-1.0.0")
        try add("devisland.terminal-jump-2.0.0", file: true)
        try add("devisland.terminal-jump-latest")
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled)

        try add("devisland.terminal-jump-1.0.0")
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: "1.0.0"))
        try add("devisland.terminal-jump-1.10.0")
        try add("devisland.terminal-jump-1.9.0")
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: "1.10.0"))

        // Removed in the editor, which deletes the folder at its next start.
        try JSONSerialization.data(withJSONObject: ["devisland.terminal-jump-1.10.0": true, "devisland.terminal-jump-1.9.0": true,
                                                    "devisland.terminal-jump-1.0.0": false])
            .write(to: extensions.appendingPathComponent(".obsolete"))
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: "1.0.0"))
        try JSONSerialization.data(withJSONObject: ["devisland.terminal-jump-1.10.0": true, "devisland.terminal-jump-1.9.0": true,
                                                    "devisland.terminal-jump-1.0.0": true])
            .write(to: extensions.appendingPathComponent(".obsolete"))
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled)
    }

    /// Current editors keep a list of what is installed, and remove an
    /// extension from the list long before they remove its folder. This is
    /// what Cursor and Windsurf leave behind after a removal.
    func testTheEditorsOwnListDecidesWhenItKeepsOne() throws {
        let root = try temporary()
        let editor = try XCTUnwrap(EditorExtensionInstaller.editor(
            bundleIdentifier: "x", applicationURL: try application(in: root, product: product), homeDirectory: root))
        let extensions = editor.extensionsDirectory
        try FileManager.default.createDirectory(at: extensions.appendingPathComponent("devisland.terminal-jump-1.0.0"),
                                                withIntermediateDirectories: true)
        func list(_ entries: [[String: Any]]) throws {
            try JSONSerialization.data(withJSONObject: entries).write(to: extensions.appendingPathComponent("extensions.json"))
        }
        func entry(_ id: String, _ version: Any) -> [String: Any] {
            ["identifier": ["id": id], "version": version, "relativeLocation": "\(id)-\(version)"]
        }

        try list([])
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled,
                       "the folder is still there, but the editor no longer lists it")
        try list([entry("someone.else", "3.1.4"), entry("devisland.terminal-jump-extras", "1.0.0")])
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled)

        try list([entry("someone.else", "3.1.4"), entry("devisland.terminal-jump", "1.0.0")])
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: "1.0.0"))
        try list([entry("DevIsland.Terminal-Jump", "1.2.0"), entry("devisland.terminal-jump", "1.10.0")])
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: "1.10.0"))
        try list([entry("devisland.terminal-jump", "newest"), entry("devisland.terminal-jump", 2)])
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled, "a version that is not one")

        // A list that cannot be read is not a list: the folders decide.
        try Data("{".utf8).write(to: extensions.appendingPathComponent("extensions.json"))
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: "1.0.0"))
    }

    func testThePackageIsWrittenToDevIslandsOwnFolderAndNowhereElse() throws {
        let home = try temporary()
        let url = try EditorExtensionInstaller.writePackage(homeDirectory: home)
        XCTAssertEqual(url.path, home.path + "/Library/Application Support/island-app/editor-extension/"
                       + EditorTerminalExtension.vsixFileName)
        XCTAssertEqual(try Data(contentsOf: url), EditorTerminalExtension.vsix)
        let written = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        XCTAssertEqual(try EditorExtensionInstaller.writePackage(homeDirectory: home), url)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, written,
                       "an unchanged package is not written again")
    }

    /// The editor's own tool does the installing. Here a stand-in for it
    /// records what it was asked and behaves as an editor would.
    func testInstallingAndRemovingAreAskedOfTheEditorsOwnTool() async throws {
        let root = try temporary()
        let home = root.appendingPathComponent("home", isDirectory: true)
        let record = root.appendingPathComponent("asked.log")
        let script = """
            #!/bin/sh
            printf '%s\\n' "$*" >> '\(record.path)'
            folder='\(home.path)/.edit/extensions/devisland.terminal-jump-\(EditorTerminalExtension.version)'
            case "$1" in
              --install-extension) [ -f "$2" ] || exit 3; [ "$3" = --force ] || exit 4; mkdir -p "$folder" ;;
              --uninstall-extension) [ "$2" = devisland.terminal-jump ] || exit 5; rm -rf "$folder" ;;
              *) exit 6 ;;
            esac

            """
        let editor = try XCTUnwrap(EditorExtensionInstaller.editor(
            bundleIdentifier: "x", applicationURL: try application(in: root, product: product, toolScript: script),
            homeDirectory: home))

        try await EditorExtensionInstaller.uninstall(from: editor, homeDirectory: home)
        XCTAssertFalse(FileManager.default.fileExists(atPath: record.path), "nothing to remove, nothing asked")

        try await EditorExtensionInstaller.install(in: editor, homeDirectory: home)
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .installed(version: EditorTerminalExtension.version))
        let package = home.path + "/Library/Application Support/island-app/editor-extension/" + EditorTerminalExtension.vsixFileName
        XCTAssertEqual(try String(contentsOf: record, encoding: .utf8), "--install-extension \(package) --force\n")

        try await EditorExtensionInstaller.uninstall(from: editor, homeDirectory: home)
        XCTAssertEqual(EditorExtensionInstaller.state(of: editor), .notInstalled)
        XCTAssertTrue(try String(contentsOf: record, encoding: .utf8).hasSuffix("--uninstall-extension devisland.terminal-jump\n"))
    }

    /// An editor's tool is a script that starts the editor's own program and
    /// waits for it. Giving up on it has to end that program too.
    func testGivingUpOnAToolEndsWhatItStarted() async throws {
        let root = try temporary()
        let child = root.appendingPathComponent("child.pid")
        let tool = root.appendingPathComponent("tool")
        try Data("#!/bin/sh\n/bin/sleep 60 &\necho $! > '\(child.path)'\nwait\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        do {
            try await EditorExtensionInstaller.run(tool, [], timeout: 0.6)
            XCTFail("it never finishes")
        } catch {
            XCTAssertEqual(error as? EditorExtensionInstaller.InstallError, .editorRefused)
        }
        let pid = try XCTUnwrap(pid_t(try String(contentsOf: child, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        let deadline = Date().addingTimeInterval(5)
        while kill(pid, 0) == 0, Date() < deadline { usleep(50_000) }
        XCTAssertNotEqual(kill(pid, 0), 0, "the program the tool started is gone as well")
    }

    func testOnlyAToolThatOnlyItsOwnerCanChangeIsRun() throws {
        let root = try temporary()
        let app = try application(in: root, product: product)
        let tool = app.appendingPathComponent("Contents/Resources/app/bin/edit").path
        XCTAssertNotNil(EditorExtensionInstaller.editor(bundleIdentifier: "x", applicationURL: app, homeDirectory: root))
        try FileManager.default.setAttributes([.posixPermissions: 0o775], ofItemAtPath: tool)
        XCTAssertNil(EditorExtensionInstaller.editor(bundleIdentifier: "x", applicationURL: app, homeDirectory: root),
                     "others could have changed it")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tool)
        XCTAssertNil(EditorExtensionInstaller.editor(bundleIdentifier: "x", applicationURL: app, homeDirectory: root),
                     "not a program")
    }

    func testAnOlderInstalledVersionIsOutdatedAndALongHomeIsNoticed() {
        XCTAssertFalse(EditorExtensionInstaller.isOutdated(EditorTerminalExtension.version))
        XCTAssertTrue(EditorExtensionInstaller.isOutdated("0.9.9"))
        XCTAssertFalse(EditorExtensionInstaller.isOutdated("1.0.10"))
        XCTAssertFalse(EditorExtensionInstaller.isOutdated("2.0.0"))

        XCTAssertTrue(EditorExtensionInstaller.socketPathFits(homeDirectory: URL(fileURLWithPath: "/Users/someone")))
        XCTAssertTrue(EditorExtensionInstaller.socketPathFits(
            homeDirectory: URL(fileURLWithPath: "/" + String(repeating: "a", count: 33))))
        XCTAssertFalse(EditorExtensionInstaller.socketPathFits(
            homeDirectory: URL(fileURLWithPath: "/" + String(repeating: "a", count: 34))),
                       "one byte more than the socket's path can hold")
        XCTAssertTrue(EditorTerminalExtension.source.contains(
            "const MAXIMUM_PATH_BYTES = \(EditorTerminalExtension.maximumSocketPathBytes);"))
    }

    func testAToolThatFailsOrNeverFinishesIsReportedNotWaitedOn() async throws {
        let root = try temporary()
        func tool(_ script: String) throws -> URL {
            let url = root.appendingPathComponent("tool-\(UUID().uuidString)")
            try Data(script.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        func outcome(_ script: String, timeout: TimeInterval = 5) async -> EditorExtensionInstaller.InstallError? {
            do {
                try await EditorExtensionInstaller.run(try tool(script), [], timeout: timeout)
                return nil
            } catch {
                return error as? EditorExtensionInstaller.InstallError
            }
        }
        let succeeded = await outcome("#!/bin/sh\nexit 0\n")
        XCTAssertNil(succeeded)
        let failed = await outcome("#!/bin/sh\nexit 1\n")
        XCTAssertEqual(failed, .editorRefused)
        let started = Date()
        let hung = await outcome("#!/bin/sh\nexec /bin/sleep 30\n", timeout: 0.5)
        XCTAssertEqual(hung, .editorRefused)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        do {
            try await EditorExtensionInstaller.run(root.appendingPathComponent("missing"), [])
            XCTFail("a tool that is not there cannot have run")
        } catch {
            XCTAssertEqual(error as? EditorExtensionInstaller.InstallError, .editorRefused)
        }

        // The tool sees a small fixed environment, not Dev Island's own.
        let seen = root.appendingPathComponent("environment")
        setenv("DEV_ISLAND_TEST_SECRET", "not for the editor", 1)
        defer { unsetenv("DEV_ISLAND_TEST_SECRET") }
        let listed = await outcome("#!/bin/sh\n/usr/bin/env > '\(seen.path)'\n")
        XCTAssertNil(listed)
        let names = Set(try String(contentsOf: seen, encoding: .utf8).split(separator: "\n").compactMap {
            $0.split(separator: "=").first.map(String.init)
        })
        XCTAssertTrue(names.isSubset(of: ["HOME", "PATH", "LANG", "USER", "LOGNAME", "TMPDIR", "PWD", "SHLVL", "_", "OLDPWD"]),
                      "\(names)")
    }
}

// MARK: - Where it hooks into a jump

final class EditorTerminalJumpSeamTests: XCTestCase {
    private func task(bundle: String, tty: String?, tmux: Bool = false) throws -> AgentTask {
        let context = try XCTUnwrap(SessionJumpContext(
            terminalBundleIdentifier: bundle, terminalProgram: nil, tty: tty,
            tmuxEnvironment: tmux ? "/tmp/tmux-501/default,1,0" : nil, tmuxPane: tmux ? "%1" : nil))
        var task = AgentTask(id: "synthetic-session", source: "claude-code", title: "Synthetic", status: .running,
                             createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        task.jumpContext = context
        return task
    }

    func testEveryHostButAKnownTerminalMayBeAnEditor() {
        for editor in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.example.new"] {
            XCTAssertTrue(SourceAppResolver.mayBeEditor(editor), editor)
        }
        for terminal in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "org.alacritty",
                         "net.kovidgoyal.kitty", "com.github.wez.wezterm", "dev.warp.Warp-Stable"] {
            XCTAssertFalse(SourceAppResolver.mayBeEditor(terminal), terminal)
        }
    }

    @MainActor
    func testAnEditorIsAskedForTheTerminalBeforeItComesForwardAndOnlyWhenThereIsOneToAskFor() async throws {
        func order(bundle: String, tty: String?, tmux: Bool = false) async throws -> [String] {
            let recorder = Recorder()
            let host = SourceAppResolver.HostApplication(bundleIdentifier: bundle, processIdentifier: 4242)
            let activated = await SourceAppResolver.activateAppAwaitingHandoff(
                for: try task(bundle: bundle, tty: tty, tmux: tmux),
                cancellation: TaskNavigationCancellation(),
                runningApplications: [host],
                selectPane: { _, _ in recorder.add("pane"); return true },
                selectTab: { _, asked, _ in recorder.add("terminal in \(asked.bundleIdentifier)"); return false },
                activateHost: { activated in recorder.add("activate \(activated.bundleIdentifier)"); return true }
            )
            XCTAssertTrue(activated, "the editor comes forward whatever the answer")
            return recorder.all
        }
        let cursor = "com.todesktop.230313mzl4w4u92"
        let withTerminal = try await order(bundle: cursor, tty: "ttys004")
        XCTAssertEqual(withTerminal, ["terminal in \(cursor)", "activate \(cursor)"])
        let withoutDevice = try await order(bundle: cursor, tty: nil)
        XCTAssertEqual(withoutDevice, ["activate \(cursor)"], "nothing to look for")
        let inTmux = try await order(bundle: cursor, tty: "ttys004", tmux: true)
        XCTAssertEqual(inTmux, ["pane", "activate \(cursor)"], "tmux is asked for its pane instead")
        let alacritty = try await order(bundle: "org.alacritty", tty: "ttys004")
        XCTAssertEqual(alacritty, ["activate org.alacritty"], "a plain terminal has no windows to ask")
    }
}

private final class ByteCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func set(_ count: Int) { lock.withLock { self.count = count } }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    var all: [String] { lock.withLock { entries } }
    func add(_ entry: String) { lock.withLock { entries.append(entry) } }
}
