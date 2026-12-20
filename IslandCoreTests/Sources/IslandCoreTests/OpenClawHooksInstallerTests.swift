import Darwin
import Foundation
import Network
import XCTest
@testable import IslandCore

final class OpenClawHooksInstallerTests: XCTestCase {
    private enum InjectedFailure: Error { case stop }

    private var tempDir: URL!
    private var configURL: URL!
    private var packDirectory: URL!
    private var manifestURL: URL!
    private var handlerURL: URL!

    private var installer: LocalHooksInstaller { LocalHooksInstaller(.openClaw) }

    override func setUpWithError() throws {
        let temporaryRoot = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        tempDir = temporaryRoot
            .appendingPathComponent("island-openclaw-hooks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        configURL = tempDir.appendingPathComponent("openclaw.json")
        packDirectory = tempDir
            .appendingPathComponent("hooks", isDirectory: true)
            .appendingPathComponent("dev-island", isDirectory: true)
        manifestURL = packDirectory.appendingPathComponent("HOOK.md")
        handlerURL = packDirectory.appendingPathComponent("handler.js")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Rendering

    func testRendererIsExactAndPinsReviewedUpstreamContract() throws {
        let pack = OpenClawHookPack.render(port: 17_824)
        XCTAssertEqual(pack.directoryName, "dev-island")
        XCTAssertEqual(pack.files.map(\.name), ["HOOK.md", "handler.js", "openclaw.plugin.json", "index.js", "observer.mjs", "approvals-protocol.mjs", "approvals.mjs"])
        for file in pack.files {
            XCTAssertTrue(String(decoding: file.data, as: UTF8.self).contains(OpenClawHookPack.managedMarker), file.name)
        }
        let manifest = String(decoding: pack.files[0].data, as: UTF8.self)
        let handler = String(decoding: pack.files[1].data, as: UTF8.self)
        let plugin = try XCTUnwrap(JSONSerialization.jsonObject(with: pack.files[2].data) as? [String: Any])
        let entry = String(decoding: pack.files[3].data, as: UTF8.self)
        let runtime = String(decoding: pack.files[4].data, as: UTF8.self)
        XCTAssertTrue(manifest.hasPrefix("---\nname: dev-island\n"))
        XCTAssertTrue(manifest.contains(#""events": ["command:new", "command:reset"]"#))
        XCTAssertTrue(manifest.contains(#""os": ["darwin"]"#))
        XCTAssertTrue(manifest.contains("http://127.0.0.1:17824/hooks/openclaw"))
        XCTAssertFalse(manifest.contains("hooks.internal.enabled"))
        XCTAssertEqual(plugin["id"] as? String, "dev-island")
        XCTAssertEqual(plugin["activation"] as? NSDictionary, ["onStartup": true])
        XCTAssertNotNil(plugin["configSchema"])
        XCTAssertTrue(handler.hasPrefix("// \(OpenClawHookPack.managedMarker) v2\n"))
        for source in [handler, entry, runtime] {
            XCTAssertTrue(source.contains("OpenClaw \(OpenClawHookPack.pinnedVersion) (\(OpenClawHookPack.pinnedCommit))"))
            XCTAssertFalse(source.contains(localHookTestAuthorization.headerValue))
        }
        XCTAssertTrue(handler.contains(#"import { observer } from "./observer.mjs""#))
        XCTAssertTrue(entry.contains(#"import * as observerModule from "./observer.mjs""#))
        XCTAssertTrue(entry.contains(#"api.on("before_agent_run", (_payload, context)"#))
        XCTAssertTrue(entry.contains("registerAgentEventSubscription"))
        XCTAssertTrue(runtime.contains(#"const endpoint = "http://127.0.0.1:17824/hooks/openclaw""#))
        XCTAssertTrue(runtime.contains(#"import { open } from "node:fs/promises""#))
        XCTAssertTrue(runtime.contains(LocalHookAuthorizationStore.relativeHeaderFilePath))
        XCTAssertTrue(runtime.contains(#""\#(LocalHooksInstaller.requestHeaderName)": "\#(LocalHooksInstaller.requestHeaderValue)""#))
        XCTAssertTrue(runtime.contains(#""X-Dev-Island-Authorization": credential"#))
        XCTAssertEqual(runtime.components(separatedBy: "schema_version: 2").count - 1, 1)
        XCTAssertEqual(OpenClawHookPack.events, ["command:new", "command:reset"])
    }

    func testRendererIsPrivacyMinimalFireAndForgetAndNeverTouchesTheTurn() throws {
        let runtime = String(decoding: OpenClawHookPack.render(port: 7_824).files[4].data, as: UTF8.self)
        XCTAssertTrue(runtime.contains("return fetch(endpoint"))
        XCTAssertFalse(runtime.contains("await fetch("))
        XCTAssertTrue(runtime.contains("new AbortController()"))
        XCTAssertTrue(runtime.contains("setTimeout(() => controller.abort(), 1000)"))
        XCTAssertTrue(runtime.contains(".finally(() => { clearTimeout(timeout); requests.delete(controller) })"))
        XCTAssertTrue(runtime.contains(#"redirect: "error""#))
        for forbidden in [
            "event.messages", "X-Dev-Island-Terminal", "X-Dev-Island-TTY", "X-Dev-Island-Tmux",
            "context.content", "context.from", "context.to", "context.senderId",
            "context.senderName", "context.metadata", "context.cfg", "context.bootstrapFiles",
            "context.previousSessionEntry.summary", "context.error", "context.transcript",
        ] {
            if forbidden.hasPrefix("context.") || forbidden.hasPrefix("event.") {
                // Check the forbidden member itself. `context.toolName` is
                // categorical metadata, not access to the recipient `to`.
                let member = NSRegularExpression.escapedPattern(for: forbidden) + #"(?![\p{L}\p{N}_$])"#
                XCTAssertNil(runtime.range(of: member, options: .regularExpression), forbidden)
            } else {
                XCTAssertFalse(runtime.contains(forbidden), forbidden)
            }
        }
        XCTAssertTrue(runtime.contains(#"rest.startsWith("cron:") || rest.startsWith("hook:") || rest.startsWith("subagent:")"#))
        XCTAssertTrue(runtime.contains(#"!lower.includes(":subagent:") && !lower.includes(":heartbeat")"#))
        XCTAssertFalse(runtime.contains("require("))
        XCTAssertFalse(runtime.contains("hooks enable"))
    }

    // MARK: - Install / uninstall

    func testRuntimeUpgradeGateRejectsMissingOldAndUnknownInstallationsWithoutExecutingThem() throws {
        func check() throws {
            try LocalHooksInstaller.requireOpenClawRuntime(homeDirectory: tempDir, systemBinDirectories: [])
        }
        XCTAssertThrowsError(try check()) {
            XCTAssertEqual($0 as? LocalHooksInstaller.OpenClawAccessError, .runtimeUpdateRequired)
        }
        let package = tempDir.appendingPathComponent("runtime")
        let bin = tempDir.appendingPathComponent(".local/npm/bin")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let entry = package.appendingPathComponent("openclaw.mjs")
        try Data("throw new Error('must never execute during installation preflight');".utf8).write(to: entry)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: entry.path)
        try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("openclaw"), withDestinationURL: entry)
        for version in ["2026.6.6", "2026.9.9", "2026.9.8"] {
            let data = try JSONSerialization.data(withJSONObject: [
                "name": "openclaw", "version": version, "bin": ["openclaw": "openclaw.mjs"],
            ])
            try data.write(to: package.appendingPathComponent("package.json"))
            if version == "2026.9.8" {
                XCTAssertNoThrow(try check())
            } else {
                XCTAssertThrowsError(try check()) {
                    XCTAssertEqual($0 as? LocalHooksInstaller.OpenClawAccessError, .runtimeUpdateRequired)
                }
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))
    }

    func testInstallWritesOwnedPackAndNamedConfigEntriesIdempotently() throws {
        let original = Data(#"""
        {
          "gateway": {"port": 18789, "bind": "loopback"},
          "channels": {"telegram": {"enabled": true, "botToken": "REDACT-ME"}},
          "agents": {"defaults": {"model": "anthropic/claude"}},
          "paths": {"workspace": "/Users/dev/openclaw/workspace"}
        }
        """#.utf8)
        try original.write(to: configURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: configURL.path)
        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))

        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)

        let pack = OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort)
        XCTAssertEqual(try Data(contentsOf: manifestURL), pack.files[0].data)
        XCTAssertEqual(try Data(contentsOf: handlerURL), pack.files[1].data)
        XCTAssertEqual(try permissions(at: manifestURL), 0o600)
        XCTAssertEqual(try permissions(at: handlerURL), 0o600)
        XCTAssertEqual(try permissions(at: packDirectory), 0o700)
        XCTAssertEqual(try permissions(at: configURL), 0o644, "an existing config keeps its mode")
        XCTAssertTrue(installer.isInstalled(configURL: configURL))
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL))
        XCTAssertFalse(installer.requiresUpdate(configURL: configURL))

        var root = try readRoot(configURL)
        XCTAssertEqual(root.keys.sorted(), ["agents", "channels", "gateway", "hooks", "paths", "plugins"])
        XCTAssertEqual((root["channels"] as? [String: Any])?["telegram"] as? NSDictionary, ["enabled": true, "botToken": "REDACT-ME"])
        XCTAssertEqual((root["paths"] as? [String: Any])?["workspace"] as? String, "/Users/dev/openclaw/workspace")
        XCTAssertEqual(root["hooks"] as? NSDictionary, ["internal": ["entries": ["dev-island": ["enabled": true]]]])
        XCTAssertFalse(String(decoding: try Data(contentsOf: configURL), as: UTF8.self).contains("\\/"))

        let installed = try Data(contentsOf: configURL)
        try installer.install(configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: configURL), installed, "a current install rewrites nothing")
        XCTAssertEqual(try Data(contentsOf: handlerURL), pack.files[1].data)

        try installer.install(configURL: configURL, port: 18_888)
        XCTAssertEqual(try Data(contentsOf: handlerURL), OpenClawHookPack.render(port: 18_888).files[1].data)
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))
        try installer.install(configURL: configURL)
        XCTAssertFalse(installer.requiresUpdate(configURL: configURL))

        try installer.uninstall(configURL: configURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: handlerURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        root = try readRoot(configURL)
        XCTAssertNil(root["hooks"], "empty hooks/internal/entries containers are dropped")
        XCTAssertEqual(root.keys.sorted(), ["agents", "channels", "gateway", "paths"])
        XCTAssertEqual((root["channels"] as? [String: Any])?["telegram"] as? NSDictionary, ["enabled": true, "botToken": "REDACT-ME"])
        XCTAssertEqual(try permissions(at: configURL), 0o644)

        try installer.uninstall(configURL: configURL)
    }

    func testInstallIntoMissingConfigCreatesOnlyNamedHookAndPluginEntries() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)

        XCTAssertTrue(installer.isInstalled(configURL: configURL))
        XCTAssertEqual(try permissions(at: configURL), 0o600)
        let root = try readRoot(configURL)
        XCTAssertEqual(root["hooks"] as? NSDictionary, ["internal": ["entries": ["dev-island": ["enabled": true]]]])
        XCTAssertEqual(root["plugins"] as? NSDictionary, [
            "entries": ["dev-island": ["enabled": true, "hooks": ["allowConversationAccess": true]]],
            "load": ["paths": [packDirectory.path]],
        ])

        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try readRoot(configURL) as NSDictionary, [:])
    }

    func testInstallPreservesOtherHookEntriesAndNeverEnablesEveryHook() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let original = Data(#"""
        {
          "hooks": {
            "internal": {
              "entries": {
                "session-memory": {"enabled": true, "messages": 25},
                "dev-island": {"enabled": false, "env": {"DEV_ISLAND_NOTE": "user value"}}
              },
              "load": {"extraDirs": []}
            },
            "gmail": {"account": "REDACT-ME"}
          }
        }
        """#.utf8)
        try original.write(to: configURL)
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL), "a disabled entry is still ours to remove")
        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))

        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)

        var root = try readRoot(configURL)
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        var internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
        var entries = try XCTUnwrap(internalHooks["entries"] as? [String: Any])
        XCTAssertNil(internalHooks["enabled"], "hooks.internal.enabled would load every discovered hook")
        XCTAssertEqual(entries["session-memory"] as? NSDictionary, ["enabled": true, "messages": 25])
        XCTAssertEqual(entries["dev-island"] as? NSDictionary, ["enabled": true, "env": ["DEV_ISLAND_NOTE": "user value"]])
        XCTAssertEqual(internalHooks["load"] as? NSDictionary, ["extraDirs": []])
        XCTAssertEqual(hooks["gmail"] as? NSDictionary, ["account": "REDACT-ME"])
        XCTAssertTrue(installer.isInstalled(configURL: configURL))

        try installer.uninstall(configURL: configURL)

        root = try readRoot(configURL)
        hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
        entries = try XCTUnwrap(internalHooks["entries"] as? [String: Any])
        XCTAssertEqual(entries["dev-island"] as? NSDictionary, ["env": ["DEV_ISLAND_NOTE": "user value"]])
        XCTAssertEqual(entries["session-memory"] as? NSDictionary, ["enabled": true, "messages": 25])
        XCTAssertEqual(internalHooks["load"] as? NSDictionary, ["extraDirs": []])
        XCTAssertEqual(hooks["gmail"] as? NSDictionary, ["account": "REDACT-ME"])
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
    }

    func testNonStrictJSONFailsClosedBeforeAnyFileIsWritten() throws {
        let json5 = Data(#"""
        // OpenClaw accepts comments, Dev Island must not rewrite them away
        {
          gateway: { port: 18789, },
          "channels": {"telegram": {"enabled": true,},},
        }
        """#.utf8)
        try json5.write(to: configURL)

        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)) { error in
            guard case HookPackConfigEditor.EditError.notStrictJSON = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(error.localizedDescription.contains("not strict JSON"))
        }
        XCTAssertEqual(try Data(contentsOf: configURL), json5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("hooks").path))
        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))

        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: configURL), json5)

        for incompatible in [
            #"{"hooks": "disabled"}"#,
            #"{"hooks": {"internal": [1, 2]}}"#,
            #"{"hooks": {"internal": {"entries": "dev-island"}}}"#,
            #"{"hooks": {"internal": {"entries": {"dev-island": true}}}}"#,
            #"["not", "an", "object"]"#,
        ] {
            let data = Data(incompatible.utf8)
            try data.write(to: configURL)
            XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true), incompatible)
            XCTAssertEqual(try Data(contentsOf: configURL), data, incompatible)
            XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("hooks").path), incompatible)
        }
    }

    func testMalformedConfigNamingTheHookStaysManagedAndFailsClosed() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let malformed = Data(#"{"hooks": {"internal": {"entries": {"dev-island": {"enabled": true,}}}}"#.utf8)
        try malformed.write(to: configURL)

        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL))
        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        XCTAssertThrowsError(try installer.uninstall(configURL: configURL))
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        XCTAssertEqual(try Data(contentsOf: configURL), malformed)
    }

    func testNamedThirdPartyHookConfigAndDifferentHandlerAreNeverAdoptedOrRemoved() throws {
        let original = Data(#"{"hooks":{"internal":{"entries":{"dev-island":{"enabled":true,"env":{"KEY":"user"}}}}}}"#.utf8)
        try original.write(to: configURL)
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        try installer.uninstall(configURL: configURL)
        XCTAssertTrue(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.openClaw], configURLsBySource: ["openclaw": configURL]
        ).wasNoOp)
        XCTAssertEqual(try Data(contentsOf: configURL), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))

        try Data("{}".utf8).write(to: configURL)
        try FileManager.default.createDirectory(at: packDirectory, withIntermediateDirectories: true)
        let foreign = packDirectory.appendingPathComponent("handler.ts")
        let userCode = Data("export default async function handler() {}".utf8)
        try userCode.write(to: foreign)
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: foreign), userCode)
        XCTAssertEqual(try Data(contentsOf: configURL), Data("{}".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestURL.path))
    }

    func testMixedOwnershipStopsSingleAndBulkUninstallBeforeChangingAnyBytes() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let original = try Data(contentsOf: configURL)
        let manifest = try Data(contentsOf: manifestURL)
        let foreign = Data("export default async function handler() {}".utf8)
        try foreign.write(to: handlerURL)
        XCTAssertThrowsError(try installer.uninstall(configURL: configURL))
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.openClaw], configURLsBySource: ["openclaw": configURL]
        ))
        XCTAssertEqual(try Data(contentsOf: configURL), original)
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifest)
        XCTAssertEqual(try Data(contentsOf: handlerURL), foreign)
    }

    func testDisabledInternalHooksAreNotSilentlyReenabled() throws {
        let original = Data(#"{"hooks":{"internal":{"enabled":false}}}"#.utf8)
        try original.write(to: configURL)
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        XCTAssertEqual(try Data(contentsOf: configURL), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        try FileManager.default.removeItem(at: configURL)
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        try Data(#"{"hooks":{"internal":{"enabled":false,"entries":{"dev-island":{"enabled":true}}}}}"#.utf8).write(to: configURL)
        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))
    }

    func testStrictJSONRejectsTrailingCommasAndDuplicateKeysWithoutRewriting() throws {
        for text in [
            #"{"gateway":{"port":18789,}}"#,
            #"{"array":[1,]}"#,
            #"{"gateway":{},"gateway":{"port":18789}}"#,
            #"{"gateway":{},"gate\u0077ay":{"port":18789}}"#,
        ] {
            let data = Data(text.utf8)
            try data.write(to: configURL)
            XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true), text)
            XCTAssertEqual(try Data(contentsOf: configURL), data)
            XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        }
    }

    func testInstallRollsBackCreatedAndUpdatedFilesAfterConfigFailure() throws {
        for existing in [false, true] {
            if existing {
                try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
                try Data(#"{"hooks":{"internal":{"entries":{"dev-island":{"enabled":false}}}}}"#.utf8).write(to: configURL)
            }
            let previousConfig = try? Data(contentsOf: configURL)
            let previousManifest = try? Data(contentsOf: manifestURL)
            let previousHandler = try? Data(contentsOf: handlerURL)
            XCTAssertThrowsError(try installer.installManagedHookPack(
                configURL: configURL, port: 18_888, allowOpenClawConversationAccess: true,
                beforeWrite: { _, index in if index == OpenClawHookPack.render(port: 18_888).files.count { throw InjectedFailure.stop } }
            ))
            XCTAssertEqual(try? Data(contentsOf: configURL), previousConfig)
            XCTAssertEqual(try? Data(contentsOf: manifestURL), previousManifest)
            XCTAssertEqual(try? Data(contentsOf: handlerURL), previousHandler)
        }
    }

    func testInstallRollbackPreservesConcurrentUserChanges() throws {
        let external = Data("// externally replaced file".utf8)
        XCTAssertThrowsError(try installer.installManagedHookPack(
            configURL: configURL, port: 18_888, allowOpenClawConversationAccess: true,
            beforeWrite: { url, index in
                if index == 1 {
                    try external.write(to: self.manifestURL)
                    throw InjectedFailure.stop
                }
            }
        )) { error in
            guard case HookPackConfigEditor.EditError.installRollbackRequired(let names) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(names, ["HOOK.md"])
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), external)
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))
    }

    func testForeignFileAtAnyPackPathFailsClosedWithoutWritingTheOtherFile() throws {
        try FileManager.default.createDirectory(at: packDirectory, withIntermediateDirectories: true)
        let foreignHandler = Data("export default async function handler(event) { /* user hook */ }\n".utf8)
        try foreignHandler.write(to: handlerURL)
        try Data(#"{"gateway": {"port": 18789}}"#.utf8).write(to: configURL)
        let configOriginal = try Data(contentsOf: configURL)

        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)) { error in
            guard case StandalonePluginFileEditor.EditError.occupied = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: handlerURL), foreignHandler)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestURL.path), "no owned file before ownership of every path is settled")
        XCTAssertEqual(try Data(contentsOf: configURL), configOriginal)
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))

        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try Data(contentsOf: handlerURL), foreignHandler)
        XCTAssertTrue(FileManager.default.fileExists(atPath: packDirectory.path))

        try FileManager.default.removeItem(at: handlerURL)
        let foreignManifest = Data("---\nname: dev-island\n---\n# A user's own hook\n".utf8)
        try foreignManifest.write(to: manifestURL)
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        XCTAssertEqual(try Data(contentsOf: manifestURL), foreignManifest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: handlerURL.path))
        XCTAssertEqual(try Data(contentsOf: configURL), configOriginal)
    }

    func testDanglingPackDirectoryLinkFailsClosedAndLinkedPackFileIsNeverFollowed() throws {
        // A dangling directory link is not a dotfiles layout the framework
        // resolves; nothing is written, not even the config key.
        try FileManager.default.createDirectory(
            at: packDirectory.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: packDirectory.path,
            withDestinationPath: tempDir.appendingPathComponent("missing-target").path
        )

        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
        try FileManager.default.removeItem(at: packDirectory)

        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let target = tempDir.appendingPathComponent("target.js")
        try Data(contentsOf: handlerURL).write(to: target)
        try FileManager.default.removeItem(at: handlerURL)
        try FileManager.default.createSymbolicLink(atPath: handlerURL.path, withDestinationPath: target.path)

        XCTAssertFalse(installer.isInstalled(configURL: configURL))
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        XCTAssertThrowsError(try installer.uninstall(configURL: configURL))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: handlerURL.path), target.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testUninstallLeavesUserFilesInsideThePackDirectory() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let note = packDirectory.appendingPathComponent("NOTES.txt")
        try Data("user notes\n".utf8).write(to: note)

        try installer.uninstall(configURL: configURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: handlerURL.path))
        XCTAssertEqual(try Data(contentsOf: note), Data("user notes\n".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: packDirectory.path))
    }

    /// The approval bridge creates `runtime/` inside the pack directory when
    /// the gateway starts, and removes only its socket when it stops.
    func testTheBridgeRuntimeDirectoryDoesNotBlockReconnect() throws {
        let runtime = packDirectory.appendingPathComponent("runtime", isDirectory: true)
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        try installer.uninstall(configURL: configURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path), "the emptied directories go too")

        // A gateway that is still running keeps its socket there.
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data().write(to: runtime.appendingPathComponent("approvals.sock"))
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))
        try installer.uninstall(configURL: configURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: runtime.appendingPathComponent("approvals.sock").path))

        // A link named runtime is not the bridge's directory.
        try FileManager.default.removeItem(at: runtime)
        try FileManager.default.createSymbolicLink(at: runtime, withDestinationURL: tempDir)
        XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestURL.path))
    }

    func testStaleOrPartialInstallsAreRecognisedAsManaged() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)

        try FileManager.default.removeItem(at: handlerURL)
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))

        try Data(#"{"gateway": {"port": 18789}}"#.utf8).write(to: configURL)
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL), "owned pack files without the key")
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))

        var older = Data("// \(OpenClawHookPack.managedMarker) v0\nexport default async function handler() {}\n".utf8)
        try older.write(to: handlerURL)
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL))
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))

        older = Data(#"{"hooks": {"internal": {"entries": {"dev-island": {"enabled": 1}}}}}"#.utf8)
        try older.write(to: configURL)
        XCTAssertFalse(HookPackConfigEditor.isInstalled(at: configURL, hookName: "dev-island"), "only a JSON boolean counts")
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL))

        try installer.uninstall(configURL: configURL)
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
        XCTAssertEqual(try readRoot(configURL) as NSDictionary, [:])
    }

    // MARK: - Disconnect All

    func testDisconnectAllRemovesPackFilesKeyAndDirectoryBesideOtherConfigs() throws {
        let claudeURL = tempDir.appendingPathComponent("claude.json")
        let urls = ["claude-code": claudeURL, "openclaw": configURL!]
        try Data(#"{"gateway": {"port": 18789}}"#.utf8).write(to: configURL)
        try LocalHooksInstaller(.claudeCode).install(configURL: claudeURL)
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))

        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.claudeCode, .openClaw],
            configURLsBySource: urls
        )

        XCTAssertEqual(result.removedSources, ["claude-code", "openclaw"])
        XCTAssertFalse(LocalHooksInstaller(.claudeCode).hasManagedEntries(configURL: claudeURL))
        XCTAssertFalse(installer.hasManagedEntries(configURL: configURL))
        XCTAssertFalse(StandalonePluginFileEditor.pathEntryExists(at: manifestURL))
        XCTAssertFalse(StandalonePluginFileEditor.pathEntryExists(at: handlerURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        XCTAssertEqual(try readRoot(configURL) as NSDictionary, ["gateway": ["port": 18789]])

        XCTAssertTrue(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.claudeCode, .openClaw],
            configURLsBySource: urls
        ).wasNoOp)
    }

    func testDisconnectAllRemovesOrphanedPackFilesWhenTheKeyIsAlreadyGone() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        try Data(#"{"gateway": {"port": 18789}}"#.utf8).write(to: configURL)

        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.openClaw],
            configURLsBySource: ["openclaw": configURL]
        )

        XCTAssertEqual(result.removedSources, ["openclaw"])
        XCTAssertFalse(StandalonePluginFileEditor.pathEntryExists(at: handlerURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        XCTAssertEqual(try readRoot(configURL) as NSDictionary, ["gateway": ["port": 18789]])
    }

    func testDisconnectAllRollsBackPackFilesAndConfigsAfterALaterWriteFailure() throws {
        let codexURL = tempDir.appendingPathComponent("codex.json")
        let urls = ["openclaw": configURL!, "codex": codexURL]
        try Data(#"{"gateway": {"port": 18789}}"#.utf8).write(to: configURL)
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        try LocalHooksInstaller(.codex).install(configURL: codexURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: manifestURL.path)
        let configOriginal = try Data(contentsOf: configURL)
        let codexOriginal = try Data(contentsOf: codexURL)
        let manifestOriginal = try Data(contentsOf: manifestURL)
        let handlerOriginal = try Data(contentsOf: handlerURL)

        // Changes are ordered config edits first (openclaw.json, codex.json),
        // then all pack files; failing the last write proves every
        // earlier write, including the deleted manifest, is restored.
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.openClaw, .codex],
            configURLsBySource: urls,
            beforeWrite: { _, _, index in
                if index == OpenClawHookPack.render(port: 7_824).files.count + 1 { throw InjectedFailure.stop }
            }
        )) { error in
            XCTAssertEqual(
                error as? LocalAgentHookMaintenanceError,
                .writeFailed(source: "openclaw", rollbackConflicts: [])
            )
        }

        XCTAssertEqual(try Data(contentsOf: configURL), configOriginal)
        XCTAssertEqual(try Data(contentsOf: codexURL), codexOriginal)
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifestOriginal)
        XCTAssertEqual(try Data(contentsOf: handlerURL), handlerOriginal)
        XCTAssertEqual(try permissions(at: manifestURL), 0o640)
        XCTAssertTrue(installer.hasManagedEntries(configURL: configURL))
    }

    func testUnsafePackFileStopsDisconnectAllBeforeAnyWrite() throws {
        let claudeURL = tempDir.appendingPathComponent("claude.json")
        let urls = ["claude-code": claudeURL, "openclaw": configURL!]
        try LocalHooksInstaller(.claudeCode).install(configURL: claudeURL)
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let claudeOriginal = try Data(contentsOf: claudeURL)
        let configOriginal = try Data(contentsOf: configURL)
        let target = tempDir.appendingPathComponent("handler-target.js")
        try Data(contentsOf: handlerURL).write(to: target)
        try FileManager.default.removeItem(at: handlerURL)
        try FileManager.default.createSymbolicLink(atPath: handlerURL.path, withDestinationPath: target.path)

        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.claudeCode, .openClaw],
            configURLsBySource: urls
        )) { error in
            XCTAssertEqual(
                error as? LocalAgentHookMaintenanceError,
                .couldNotPrepare(source: "openclaw")
            )
        }

        XCTAssertEqual(try Data(contentsOf: claudeURL), claudeOriginal)
        XCTAssertEqual(try Data(contentsOf: configURL), configOriginal)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testNonStrictConfigStopsDisconnectAllBeforeAnyWrite() throws {
        let claudeURL = tempDir.appendingPathComponent("claude.json")
        let urls = ["claude-code": claudeURL, "openclaw": configURL!]
        try LocalHooksInstaller(.claudeCode).install(configURL: claudeURL)
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let claudeOriginal = try Data(contentsOf: claudeURL)
        let json5 = Data(#"{"hooks": {"internal": {"entries": {"dev-island": {"enabled": true},}}}} // note"#.utf8)
        try json5.write(to: configURL)

        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.claudeCode, .openClaw],
            configURLsBySource: urls
        )) { error in
            XCTAssertEqual(
                error as? LocalAgentHookMaintenanceError,
                .couldNotPrepare(source: "openclaw")
            )
        }

        XCTAssertEqual(try Data(contentsOf: claudeURL), claudeOriginal)
        XCTAssertEqual(try Data(contentsOf: configURL), json5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: handlerURL.path))
    }

    // MARK: - Real handler → loopback receiver

    func testManagedHandlerPostsExactlyTheAllowlistedEnvelope() throws {
        let node = try requireNode()
        let receiver = try RawLoopbackReceiver()
        try receiver.start()
        defer { receiver.stop() }
        let home = try isolatedHome(withAuthorization: true)
        try installer.install(configURL: configURL, port: Int(receiver.port), allowOpenClawConversationAccess: true)
        let key = "agent:main:telegram:group:-100123"

        let cases: [(event: [String: Any], expected: [String: Any])] = [
            (
                hookEvent("command", "new", key: key, context: [
                    "sessionEntry": ["sessionId": "transcript-2", "summary": "REDACT-ME"],
                    "previousSessionEntry": ["sessionId": "transcript-1", "summary": "REDACT-ME"],
                    "commandSource": "telegram", "senderId": "REDACT-ME",
                    "workspaceDir": "/tmp/openclaw-workspace", "cfg": ["token": "REDACT-ME"],
                ]),
                ["schema_version": 2, "event": "command:new", "session_key": key,
                 "session_id": "transcript-1", "event_sequence": 1]
            ),
            (
                hookEvent("command", "reset", key: key, context: [
                    "sessionId": "transcript-3", "content": "REDACT-ME", "from": "REDACT-ME",
                ]),
                ["schema_version": 2, "event": "command:reset", "session_key": key,
                 "session_id": "transcript-3", "event_sequence": 1]
            ),
        ]

        for (index, testCase) in cases.enumerated() {
            XCTAssertEqual(try runHandler(node: node, home: home, event: testCase.event), 0)
            let request = try XCTUnwrap(waitForRequest(receiver, count: index + 1), "request \(index) never arrived")
            var body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
            XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(body.removeValue(forKey: "observer_id") as? String)))
            let loaded = try XCTUnwrap(body.removeValue(forKey: "loaded_storage") as? [String: Any])
            XCTAssertEqual(Set(loaded.keys), Set(["protocolVersion", "buildIdentifier", "profileKey", "generation"]))
            XCTAssertEqual(loaded["protocolVersion"] as? Int, 2)
            XCTAssertEqual(loaded["buildIdentifier"] as? String, OpenClawHookPack.buildIdentifier(port: Int(receiver.port)))
            XCTAssertEqual(loaded["profileKey"] as? String,
                           OpenClawPluginStorageLocation.profileKey(for: home.appendingPathComponent(".openclaw")))
            XCTAssertTrue(loaded["generation"] is NSNull)
            XCTAssertEqual(body as NSDictionary, testCase.expected as NSDictionary)
            XCTAssertEqual(request.headers["content-type"], "application/json")
            XCTAssertEqual(request.headers["x-dev-island-hook"], "v1")
            XCTAssertEqual(request.headers["x-dev-island-authorization"], localHookTestAuthorization.headerValue)
            XCTAssertTrue(request.headers.keys.filter { $0.hasPrefix("x-dev-island-terminal") || $0.hasPrefix("x-dev-island-tmux") || $0 == "x-dev-island-tty" }.isEmpty)
            XCTAssertFalse(String(decoding: request.raw, as: UTF8.self).contains("REDACT-ME"))
        }

        // Background runs and sentinel events never leave the Gateway process.
        XCTAssertEqual(try runHandler(node: node, home: home, event: hookEvent(
            "agent", "bootstrap", key: "agent:main:cron:daily:run:1",
            context: ["workspaceDir": "/tmp/openclaw-workspace", "sessionId": "cron-1", "agentId": "main"]
        )), 0)
        XCTAssertEqual(try runHandler(node: node, home: home, event: hookEvent(
            "agent", "bootstrap", key: "agent:main:main:subagent:abc",
            context: ["workspaceDir": "/tmp/openclaw-workspace", "sessionId": "sub-1", "agentId": "main"]
        )), 0)
        XCTAssertEqual(try runHandler(node: node, home: home, event: hookEvent(
            "gateway", "startup", key: "gateway:startup", context: [:]
        )), 0)
        XCTAssertEqual(try runHandler(node: node, home: home, event: hookEvent(
            "session", "compact:after", key: key, context: ["summaryLength": 12]
        )), 0)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(receiver.requests.count, cases.count)

        // Without a credential file the handler posts nothing and still
        // returns normally; a stopped Dev Island never fails a turn.
        let bareHome = try isolatedHome(withAuthorization: false)
        XCTAssertEqual(try runHandler(node: node, home: bareHome, event: cases[0].event), 0)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(receiver.requests.count, cases.count)
    }

    func testManagedHandlerRejectsMalformedAndUnsafeCredentialFiles() throws {
        let node = try requireNode()
        let receiver = try RawLoopbackReceiver()
        try receiver.start()
        defer { receiver.stop() }
        try installer.install(configURL: configURL, port: Int(receiver.port), allowOpenClawConversationAccess: true)
        let home = try isolatedHome(withAuthorization: true)
        let header = home.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
        let event = hookEvent("command", "reset", key: "agent:main:main", context: [:])
        for content in [Data(), Data("bad credential".utf8),
                        localHookTestAuthorization.headerFileData + Data("Injected: secret".utf8),
                        Data(repeating: 65, count: LocalHookAuthorizationStore.maximumHeaderFileBytes + 1)] {
            try content.write(to: header)
            XCTAssertEqual(try runHandler(node: node, home: home, event: event), 0)
        }
        try FileManager.default.removeItem(at: header)
        let target = home.appendingPathComponent("target-header")
        try localHookTestAuthorization.headerFileData.write(to: target)
        try FileManager.default.createSymbolicLink(atPath: header.path, withDestinationPath: target.path)
        XCTAssertEqual(try runHandler(node: node, home: home, event: event), 0)
        try FileManager.default.removeItem(at: header)
        XCTAssertEqual(header.path.withCString { mkfifo($0, 0o600) }, 0)
        XCTAssertEqual(try runHandler(node: node, home: home, event: event), 0)
        XCTAssertTrue(receiver.requests.isEmpty)
    }

    func testManagedHandlerKeepsBackToBackSessionEventsInOrder() throws {
        let node = try requireNode()
        let receiver = try RawLoopbackReceiver()
        try receiver.start()
        defer { receiver.stop() }
        try installer.install(configURL: configURL, port: Int(receiver.port), allowOpenClawConversationAccess: true)
        let home = try isolatedHome(withAuthorization: true)
        let key = "agent:main:main"
        let names = ["new", "reset", "new", "reset"]
        let events = names.map { hookEvent("command", $0, key: key, context: [:]) }
        let script = """
        const handler = (await import(process.env.DEV_ISLAND_TEST_HANDLER)).default
        const events = JSON.parse(process.env.DEV_ISLAND_TEST_EVENT).events
        for (const event of events) await handler(event)
        await new Promise((resolve) => setTimeout(resolve, 600))
        """
        XCTAssertEqual(try runHandler(node: node, home: home, event: ["events": events], script: script), 0)
        _ = waitForRequest(receiver, count: events.count)
        XCTAssertEqual(try receiver.requests.map {
            (try JSONSerialization.jsonObject(with: $0.body) as? [String: Any])?["event"] as? String
        }, names.map { "command:" + $0 })
    }

    func testManagedHandlerReturnsDuringOfflineAndAbortsAStalledListener() throws {
        let node = try requireNode()
        let port = try availableLoopbackPort()
        try installer.install(configURL: configURL, port: port, allowOpenClawConversationAccess: true)
        let home = try isolatedHome(withAuthorization: true)
        let event = hookEvent("command", "reset", key: "agent:main:main", context: [:])
        let offline = """
        const handler = (await import(process.env.DEV_ISLAND_TEST_HANDLER)).default
        const started = performance.now()
        await handler(JSON.parse(process.env.DEV_ISLAND_TEST_EVENT))
        if (performance.now() - started > 100) throw new Error("hook blocked the turn")
        await new Promise((resolve) => setTimeout(resolve, 1200))
        """
        XCTAssertEqual(try runHandler(node: node, home: home, event: event, script: offline), 0)

        let stalled = """
        const { createServer } = await import("node:http")
        let received = false
        let aborted = false
        const server = createServer((request, response) => {
          received = true
          response.on("close", () => { aborted = true })
          request.resume()
        })
        await new Promise((resolve) => server.listen(\(port), "127.0.0.1", resolve))
        const handler = (await import(process.env.DEV_ISLAND_TEST_HANDLER)).default
        const started = performance.now()
        await handler(JSON.parse(process.env.DEV_ISLAND_TEST_EVENT))
        if (performance.now() - started > 100) throw new Error("hook blocked the turn")
        await new Promise((resolve) => setTimeout(resolve, 1600))
        server.closeAllConnections()
        await new Promise((resolve) => server.close(resolve))
        if (!received || !aborted) throw new Error("stalled request was not aborted")
        """
        XCTAssertEqual(try runHandler(node: node, home: home, event: event, script: stalled), 0)
    }

    func testManagedHandlerNeverFollowsListenerRedirects() throws {
        let node = try requireNode()
        let port = try availableLoopbackPort()
        try installer.install(configURL: configURL, port: port, allowOpenClawConversationAccess: true)
        let home = try isolatedHome(withAuthorization: true)
        let script = """
        const { createServer } = await import("node:http")
        let redirected = false
        let received = 0
        const target = createServer((request, response) => { redirected = true; response.end() })
        await new Promise((resolve) => target.listen(0, "127.0.0.1", resolve))
        const source = createServer((request, response) => {
          received++
          response.writeHead(307, { Location: `http://127.0.0.1:${target.address().port}/leak` })
          response.end()
        })
        await new Promise((resolve) => source.listen(\(port), "127.0.0.1", resolve))
        const handler = (await import(process.env.DEV_ISLAND_TEST_HANDLER)).default
        await handler(JSON.parse(process.env.DEV_ISLAND_TEST_EVENT))
        await new Promise((resolve) => setTimeout(resolve, 500))
        source.closeAllConnections(); target.closeAllConnections()
        await Promise.all([new Promise(r => source.close(r)), new Promise(r => target.close(r))])
        if (received !== 1) throw new Error("the configured listener did not receive the attempted request")
        if (redirected) throw new Error("credential left the configured listener")
        """
        XCTAssertEqual(try runHandler(node: node, home: home,
            event: hookEvent("command", "reset", key: "agent:main:main", context: [:]), script: script), 0)
    }

    func testDiagnosticsWaitForEventAndNeverPromoteAModifiedPack() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let urls = ["openclaw": configURL!]
        XCTAssertEqual(LocalAgentHookDiagnostics.snapshot(
            descriptors: [.openClaw], configURLsBySource: urls
        ).agents.first?.state, .configured)
        XCTAssertEqual(LocalAgentHookDiagnostics.snapshot(
            descriptors: [.openClaw], configURLsBySource: urls, verifiedActivatedSources: ["openclaw"]
        ).agents.first?.state, .configured)
        XCTAssertEqual(LocalAgentHookDiagnostics.snapshot(
            descriptors: [.openClaw], configURLsBySource: urls,
            hasReceivedCurrentOpenClawPluginActivity: true
        ).agents.first?.state, .connected)
        try Data("// \(OpenClawHookPack.managedMarker) old".utf8).write(to: handlerURL)
        XCTAssertEqual(LocalAgentHookDiagnostics.snapshot(
            descriptors: [.openClaw], configURLsBySource: urls, verifiedActivatedSources: ["openclaw"],
            hasReceivedCurrentOpenClawPluginActivity: true
        ).agents.first?.state, .updateRequired)
    }

    func testManagedHandlerReachesTheRegistryRouteAsNormalizedLifecycle() async throws {
        let node = try requireNode()
        let probe = EventProbe()
        let port = try availableLoopbackPort()
        let server = makeLocalHookServer(port: port)
        await server.start(
            agents: [.openClaw],
            onActionRequest: { _ in
                XCTFail("OpenClaw Preview has no synchronous action Hooks")
                return nil
            },
            onEvent: { source, event in
                Task { await probe.record(source: source, event: event) }
            }
        )

        do {
            let deadline = Date().addingTimeInterval(3)
            while await server.statusSnapshot() != .listening && Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let status = await server.statusSnapshot()
            XCTAssertEqual(status, .listening)

            let home = try isolatedHome(withAuthorization: true)
            try installer.install(configURL: configURL, port: port, allowOpenClawConversationAccess: true)
            let key = "agent:main:feishu:chat:oc_private"
            XCTAssertEqual(try runHandler(node: node, home: home, event: hookEvent(
                "command", "reset", key: key,
                context: ["from": "REDACT-ME", "content": "REDACT-ME", "channelId": "feishu", "senderId": "REDACT-ME"]
            )), 0)

            while await probe.count == 0 && Date() < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let first = await probe.first
            let delivered = try XCTUnwrap(first)
            XCTAssertEqual(delivered.source, "openclaw")
            XCTAssertEqual(delivered.event.sessionId, key)
            XCTAssertEqual(delivered.event.action, .ignored)
            XCTAssertEqual(delivered.event.runObservation?.kind, .reset)
            XCTAssertNil(delivered.event.jumpContext, "the Gateway is a launchd daemon, not a terminal")
            XCTAssertNil(delivered.event.cwd)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    // MARK: - Helpers

    private func permissions(at url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.posixPermissions] as? Int)
    }

    private func readRoot(_ url: URL) throws -> [String: Any] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(json as? [String: Any])
    }

    private func hookEvent(
        _ type: String,
        _ action: String,
        key: String,
        context: [String: Any]
    ) -> [String: Any] {
        [
            "type": type,
            "action": action,
            "sessionKey": key,
            "context": context,
            "timestamp": "2026-09-24T10:00:00.000Z",
            "messages": [],
        ]
    }

    /// The Gateway's own Node first (PATH may carry a newer major), then the
    /// first `node` on PATH; without either the handler tests are skipped.
    private func requireNode() throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let gatewayNode = home.appendingPathComponent(".local/node-v22.22.1-darwin-arm64/bin/node")
        if FileManager.default.isExecutableFile(atPath: gatewayNode.path) { return gatewayNode }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in path.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(directory)).appendingPathComponent("node")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        throw XCTSkip("Node is neither at ~/.local/node-v22.22.1-darwin-arm64/bin/node nor on PATH; the OpenClaw handler test needs a Node runtime")
    }

    private func isolatedHome(withAuthorization: Bool) throws -> URL {
        let home = tempDir.appendingPathComponent("home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: home,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        guard withAuthorization else { return home }
        let file = home.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try localHookTestAuthorization.headerFileData.write(to: file, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return home
    }

    /// Runs the installed `handler.js` exactly as the Gateway would: a native
    /// `import()` in Node, one awaited call, no bundler and no package.json.
    private func runHandler(node: URL, home: URL, event: [String: Any], script customScript: String? = nil) throws -> Int32 {
        // The runtime captures a complete supported installation at module
        // evaluation. Preserve the installed dynamic-port bytes in a private
        // isolated HOME; arbitrary temporary module roots are not eligible.
        let root = home.appendingPathComponent(".openclaw/hooks/dev-island", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        for name in OpenClawPluginStorageLocation.fileNames {
            let file = root.appendingPathComponent(name)
            try Data(contentsOf: packDirectory.appendingPathComponent(name)).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        let script = customScript ?? """
        const handler = (await import(process.env.DEV_ISLAND_TEST_HANDLER)).default
        await handler(JSON.parse(process.env.DEV_ISLAND_TEST_EVENT))
        await new Promise((resolve) => setTimeout(resolve, 400))
        process.exit(0)
        """
        let process = Process()
        process.executableURL = node
        process.arguments = ["--input-type=module", "-e", script]
        process.environment = [
            "HOME": home.path,
            "PATH": "/usr/bin:/bin",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
            "DEV_ISLAND_TEST_HANDLER": root.appendingPathComponent("handler.js").absoluteString,
            "DEV_ISLAND_TEST_EVENT": String(
                decoding: try JSONSerialization.data(withJSONObject: event),
                as: UTF8.self
            ),
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        let watchdog = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()
        let errorOutput = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertTrue(errorOutput.isEmpty, "handler wrote to stderr: \(errorOutput)")
        return process.terminationStatus
    }

    private func waitForRequest(_ receiver: RawLoopbackReceiver, count: Int) -> RawLoopbackReceiver.Request? {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let requests = receiver.requests
            if requests.count >= count { return requests[count - 1] }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return nil
    }

    private func availableLoopbackPort() throws -> Int {
        let fileDescriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard fileDescriptor >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(fileDescriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fileDescriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fileDescriptor, $0, &length)
            }
        }
        guard nameResult == 0 else { throw POSIXError(.EIO) }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}

private actor EventProbe {
    private var events: [(source: String, event: LocalAgentEvent)] = []

    var count: Int { events.count }
    var first: (source: String, event: LocalAgentEvent)? { events.first }

    func record(source: String, event: LocalAgentEvent) {
        events.append((source, event))
    }
}

/// A minimal raw HTTP/1.1 receiver on an ephemeral `127.0.0.1` port. The
/// handler test needs the request bytes themselves, not a decoded event, to
/// prove the envelope is exactly the allowlist and nothing else.
private final class RawLoopbackReceiver: @unchecked Sendable {
    struct Request: Sendable {
        let headers: [String: String]
        let body: Data
        let raw: Data
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev-island.openclaw.receiver")
    private let lock = NSLock()
    private var stored: [Request] = []
    private var connections: [NWConnection] = []
    private(set) var port: UInt16 = 0

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() throws {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.port = self?.listener.port?.rawValue ?? 0
                ready.signal()
            case .failed, .cancelled:
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, port != 0 else {
            throw POSIXError(.EADDRNOTAVAIL)
        }
    }

    func stop() {
        listener.cancel()
        lock.lock()
        let open = connections
        lock.unlock()
        open.forEach { $0.cancel() }
    }

    var requests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let content { buffer.append(content) }
            if let request = Self.parse(buffer) {
                self.lock.lock()
                self.stored.append(request)
                self.lock.unlock()
                let response = Data(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".utf8
                )
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.read(connection, buffer: buffer)
        }
    }

    private static func parse(_ buffer: Data) -> Request? {
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buffer[buffer.startIndex..<separator.lowerBound], as: UTF8.self)
        var headers: [String: String] = [:]
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        let body = buffer[separator.upperBound...]
        guard body.count >= length else { return nil }
        return Request(headers: headers, body: Data(body.prefix(length)), raw: buffer)
    }
}
