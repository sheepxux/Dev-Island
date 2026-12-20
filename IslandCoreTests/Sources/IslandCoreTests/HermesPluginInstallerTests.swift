import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class HermesPluginInstallerTests: XCTestCase {
    private var home: URL!
    private var config: URL { home.appendingPathComponent("config.yaml") }
    private var installer: LocalHooksInstaller { LocalHooksInstaller(.hermes) }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-native-install-\(UUID())")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }
    private func write(_ text: String) throws { try Data(text.utf8).write(to: config) }
    private func file(_ name: String) -> URL { HermesPluginInstaller.fileURL(name, configURL: config) }
    private func inode(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    }

    func testConnectPreparesThreeFilesWithoutCreatingConsentOrConfig() throws {
        XCTAssertTrue(try installer.install(configURL: config).runtimeFilesChanged)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        XCTAssertTrue(installer.hasManagedEntries(configURL: config))
        XCTAssertFalse(HermesPluginInstaller.isEnabled(configURL: config))
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("shell-hooks-allowlist.json").path))
        for name in HermesNativePlugin.fileNames {
            let attributes = try FileManager.default.attributesOfItem(atPath: file(name).path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
        XCTAssertFalse(LocalAgentDescriptor.hermes.installsCommandHooks)
    }

    func testNoOpPreparationPreservesLiveRuntimeMarkerIdentityAndUserBytes() throws {
        let original = "# keep\nmodel: 'user-model'\nplugins:\n  enabled: [another-plugin]\n  disabled: []\n"
        try write(original)
        XCTAssertTrue(try installer.install(configURL: config).runtimeFilesChanged)
        let identities = try HermesNativePlugin.fileNames.map { try inode(file($0)) }
        XCTAssertFalse(try installer.install(configURL: config).runtimeFilesChanged)
        XCTAssertEqual(try HermesNativePlugin.fileNames.map { try inode(file($0)) }, identities)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), original)
    }

    func testPrivateFileModeDriftRequiresRepairBeforeRuntimeCanActivate() throws {
        try installer.install(configURL: config)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file("__init__.py").path)
        XCTAssertFalse(installer.isInstalled(configURL: config))
        XCTAssertTrue(try installer.install(configURL: config).runtimeFilesChanged)
        XCTAssertTrue(installer.isInstalled(configURL: config))
    }

    func testConfigOnlyLegacyMigrationPreservesNativeRuntime() throws {
        try installer.install(configURL: config)
        try write("plugins:\n  enabled: [dev-island]\n")
        let identities = try HermesNativePlugin.fileNames.map { try inode(file($0)) }
        try installLegacy()

        XCTAssertFalse(try installer.install(configURL: config).runtimeFilesChanged)
        XCTAssertEqual(try HermesNativePlugin.fileNames.map { try inode(file($0)) }, identities)
        XCTAssertTrue(HermesPluginInstaller.isEnabled(configURL: config))
    }

    func testVendorEnabledAndDisabledListsControlActivationOnlyAfterExactFiles() throws {
        try installer.install(configURL: config)
        for (yaml, enabled) in [
            ("plugins:\n  enabled: [dev-island, other]\n", true),
            ("plugins:\n  enabled: [dev-island]\n  disabled: [dev-island]\n", false),
            ("plugins:\n  enabled: [other]\n", false),
            ("plugins:\n  enabled: false\n", false),
            ("plugins:\n  enabled: [dev-island]\n  enabled: [dev-island]\n", false),
        ] {
            try write(yaml)
            XCTAssertEqual(HermesPluginInstaller.isEnabled(configURL: config), enabled)
        }
        try write("plugins:\n  enabled: [dev-island]\n")
        try FileManager.default.removeItem(at: file("__init__.py"))
        XCTAssertFalse(HermesPluginInstaller.isEnabled(configURL: config))
    }

    func testLegacyMigrationPreservesUnrelatedHooksAndConsentWithoutEnabling() throws {
        let original = "# keep everything else\nmodel: user\nhooks:\n  pre_llm_call:\n    - command: 'user-observer'\n      timeout: 13\nplugins:\n  enabled: [other]\n"
        try write(original)
        let consent = home.appendingPathComponent("shell-hooks-allowlist.json")
        let consentBytes = Data("{\"user-consent\": true}".utf8)
        try consentBytes.write(to: consent)
        try installLegacy()
        XCTAssertTrue(try String(contentsOf: config, encoding: .utf8).contains("/hooks/hermes"))
        try installer.install(configURL: config)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), original)
        XCTAssertEqual(try Data(contentsOf: consent), consentBytes)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        XCTAssertFalse(HermesPluginInstaller.isEnabled(configURL: config))
    }

    func testMigrationWriteFailureRestoresExactOldHookConfiguration() throws {
        try write("model: original\n")
        try installLegacy()
        let original = try Data(contentsOf: config)
        XCTAssertThrowsError(try HermesPluginInstaller.install(configURL: config, port: 7824, beforeWrite: { _, index in
            if index == 2 { throw POSIXError(.EIO) }
        }))
        XCTAssertEqual(try Data(contentsOf: config), original)
        for name in HermesNativePlugin.fileNames { XCTAssertFalse(FileManager.default.fileExists(atPath: file(name).path)) }
    }

    func testConcurrentConfigurationChangeDuringPreparationIsPreserved() throws {
        try write("model: original\n")
        let external = Data("model: external\n".utf8)
        XCTAssertThrowsError(try HermesPluginInstaller.install(configURL: config, port: 7824, beforeWrite: { _, index in
            if index == 1 { try external.write(to: self.config) }
        }))
        XCTAssertEqual(try Data(contentsOf: config), external)
        for name in HermesNativePlugin.fileNames { XCTAssertFalse(FileManager.default.fileExists(atPath: file(name).path)) }
    }

    func testOwnedPartialPackCanBeRepairedButForeignFileOrSymlinkCannotBeAdopted() throws {
        try installer.install(configURL: config)
        try FileManager.default.removeItem(at: file("plugin.yaml"))
        XCTAssertFalse(installer.isInstalled(configURL: config))
        try installer.install(configURL: config)
        XCTAssertTrue(installer.isInstalled(configURL: config))
        let original = try Data(contentsOf: file("__init__.py"))
        try Data("foreign python code".utf8).write(to: file("plugin.yaml"))
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertThrowsError(try installer.uninstall(configURL: config))
        XCTAssertEqual(try Data(contentsOf: file("__init__.py")), original)
        try FileManager.default.removeItem(at: file("plugin.yaml"))
        try FileManager.default.createSymbolicLink(at: file("plugin.yaml"), withDestinationURL: file("__init__.py"))
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertThrowsError(try installer.uninstall(configURL: config))
    }

    func testSameNamedForeignConfigIsNotClaimedWithoutOwnedFiles() throws {
        let original = "plugins:\n  enabled: [dev-island, other]\n"
        try write(original)
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertThrowsError(try installer.uninstall(configURL: config))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("plugin.yaml").path))
    }

    func testPluginDirectorySymlinkIsRefusedWithoutTouchingTarget() throws {
        let plugins = home.appendingPathComponent("plugins")
        let external = home.appendingPathComponent("external")
        try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: plugins.appendingPathComponent("dev-island"), withDestinationURL: external)
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: external.path), [])
    }

    func testDisconnectRemovesOnlyNativeIDAndFilesWithMarkerFirst() throws {
        try installer.install(configURL: config)
        try write("# keep\nplugins:\n  enabled: [other, dev-island, 'after'] # retained\n  disabled:\n    - blocked\n    - dev-island # owner note\n  future: keep\nmodel: user\n")
        let extra = HermesPluginInstaller.directoryURL(configURL: config).appendingPathComponent("notes.txt")
        try Data("user file".utf8).write(to: extra)
        var paths: [String] = []
        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.hermes], configURLsBySource: ["hermes": config],
            beforeWrite: { _, url, _ in paths.append(url.lastPathComponent) }
        )
        XCTAssertEqual(paths.first, HermesPluginInstaller.activeFile)
        XCTAssertEqual(result.removedSources, ["hermes"])
        let updated = try String(contentsOf: config, encoding: .utf8)
        XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(updated.utf8)))
        XCTAssertTrue(updated.contains("enabled: ['other', 'after'] # retained"))
        XCTAssertTrue(updated.contains("    - blocked\n    # owner note\n"))
        XCTAssertTrue(updated.contains("  future: keep\nmodel: user\n"))
        XCTAssertEqual(try String(contentsOf: extra, encoding: .utf8), "user file")
        for name in HermesNativePlugin.fileNames { XCTAssertFalse(FileManager.default.fileExists(atPath: file(name).path)) }
    }

    /// Hermes's Python writes the bytecode of `__init__.py` beside it. That
    /// cache must not turn a disconnected plugin into one that can never be
    /// connected again, nor stop Disconnect All for the other agents.
    func testTheCachePythonLeavesBehindDoesNotBlockReconnectOrDisconnectAll() throws {
        let directory = HermesPluginInstaller.directoryURL(configURL: config)
        let cache = directory.appendingPathComponent("__pycache__")
        func pythonLoadsThePlugin() throws {
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try Data([0xCB, 0x0D, 0x0D, 0x0A]).write(to: cache.appendingPathComponent("__init__.cpython-312.pyc"))
        }
        try installer.install(configURL: config)
        try pythonLoadsThePlugin()
        try installer.uninstall(configURL: config)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "nothing of ours is left")
        XCTAssertFalse(installer.hasManagedEntries(configURL: config))

        // Left by a release that did not clean up, or by a Hermes still running.
        try pythonLoadsThePlugin()
        let claude = home.appendingPathComponent("claude.json")
        try LocalHooksInstaller(.claudeCode).install(configURL: claude)
        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.hermes, .claudeCode], configURLsBySource: ["hermes": config, "claude-code": claude])
        XCTAssertEqual(result.removedSources, ["claude-code"])
        try installer.install(configURL: config)
        XCTAssertTrue(installer.isInstalled(configURL: config))
    }

    /// A config kept in a dotfiles folder and linked into place belongs to an
    /// agent Dev Island never connected. It must not stop Disconnect All.
    func testALinkedConfigOfAnAgentNeverConnectedDoesNotStopDisconnectAll() throws {
        let dotfiles = home.appendingPathComponent("dotfiles")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let hermesText = "model: user\nplugins:\n  enabled: [other]\n"
        try Data(hermesText.utf8).write(to: dotfiles.appendingPathComponent("config.yaml"))
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: dotfiles.appendingPathComponent("config.yaml"))
        let openClawText = "{\"hooks\":{}}\n"
        try Data(openClawText.utf8).write(to: dotfiles.appendingPathComponent("openclaw.json"))
        let openClaw = home.appendingPathComponent("openclaw/openclaw.json")
        try FileManager.default.createDirectory(at: openClaw.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: openClaw, withDestinationURL: dotfiles.appendingPathComponent("openclaw.json"))
        let claude = home.appendingPathComponent("claude.json")
        try LocalHooksInstaller(.claudeCode).install(configURL: claude)

        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.hermes, .openClaw, .claudeCode],
            configURLsBySource: ["hermes": config, "openclaw": openClaw, "claude-code": claude])
        XCTAssertEqual(result.removedSources, ["claude-code"])
        XCTAssertEqual(try String(contentsOf: dotfiles.appendingPathComponent("config.yaml"), encoding: .utf8), hermesText)
        XCTAssertEqual(try String(contentsOf: dotfiles.appendingPathComponent("openclaw.json"), encoding: .utf8), openClawText)
    }

    func testOnlyTheRecognisedCacheIsTreatedAsLeftover() throws {
        let directory = HermesPluginInstaller.directoryURL(configURL: config)
        let cache = directory.appendingPathComponent("__pycache__")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let foreign = cache.appendingPathComponent("other.cpython-312.pyc")
        try Data("not ours".utf8).write(to: foreign)
        XCTAssertThrowsError(try installer.install(configURL: config))
        XCTAssertEqual(try Data(contentsOf: foreign), Data("not ours".utf8))
        try FileManager.default.removeItem(at: foreign)

        // The user's own file beside the cache: disconnect removes neither.
        try installer.install(configURL: config)
        let compiled = cache.appendingPathComponent("__init__.cpython-313.pyc")
        try Data([1, 2, 3]).write(to: compiled)
        let notes = directory.appendingPathComponent("notes.txt")
        try Data("user file".utf8).write(to: notes)
        try installer.uninstall(configURL: config)
        XCTAssertEqual(try Data(contentsOf: notes), Data("user file".utf8))
        XCTAssertEqual(try Data(contentsOf: compiled), Data([1, 2, 3]))
    }

    func testDisconnectAllRollsBackConfigAndNativeFilesOnLaterAgentFailure() throws {
        try installer.install(configURL: config)
        try write("plugins:\n  enabled:\n    - dev-island\n    - other\n")
        let claude = home.appendingPathComponent("claude.json")
        try LocalHooksInstaller(.claudeCode).install(configURL: claude)
        let before = try Data(contentsOf: config)
        let marker = try Data(contentsOf: file(HermesPluginInstaller.activeFile))
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.hermes, .claudeCode], configURLsBySource: ["hermes": config, "claude-code": claude],
            beforeWrite: { source, _, _ in if source == "claude-code" { throw POSIXError(.EIO) } }
        ))
        XCTAssertEqual(try Data(contentsOf: config), before)
        XCTAssertEqual(try Data(contentsOf: file(HermesPluginInstaller.activeFile)), marker)
        XCTAssertTrue(installer.isInstalled(configURL: config))
    }

    func testDisconnectRollbackNeverOverwritesExternallyRecreatedActiveMarker() throws {
        try installer.install(configURL: config)
        try write("plugins:\n  enabled: [dev-island]\n")
        let external = Data("external replacement".utf8)
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.hermes], configURLsBySource: ["hermes": config],
            beforeWrite: { _, _, index in
                if index == 1 {
                    try external.write(to: self.file(HermesPluginInstaller.activeFile))
                    throw POSIXError(.EIO)
                }
            }
        ))
        XCTAssertEqual(try Data(contentsOf: file(HermesPluginInstaller.activeFile)), external)
    }

    func testEmptyBlockListsRemainValidAndUnsupportedScalarShapesStayUnchanged() throws {
        let input = Data("plugins:\n  enabled:\n    - dev-island # keep\n  disabled: [dev-island]\nextra: untouched\n".utf8)
        let removed = try HermesPluginConfigEditor.removingPluginID(from: input)
        XCTAssertEqual(String(decoding: removed, as: UTF8.self), "plugins:\n  enabled:\n      [] # keep\n  disabled: []\nextra: untouched\n")
        for invalid in ["plugins: {enabled: false}\n", "plugins:\n  enabled: &alias [dev-island]\n", "plugins:\n  enabled: [dev-island]\n  enabled: [other]\n"] {
            try write(invalid)
            XCTAssertThrowsError(try installer.install(configURL: config))
            XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), invalid)
        }
    }

    func testOfficialIndentlessPluginListsDisconnectWithoutChangingOtherSettings() throws {
        try installer.install(configURL: config)
        // yaml.safe_dump's default block sequence indentation, as used by
        // the official Hermes plugin enable command.
        try write("plugins:\n  enabled:\n  - dev-island # keep note\n  disabled:\n  - dev-island\nmodel: user\n")
        XCTAssertTrue(installer.isInstalled(configURL: config))
        try installer.uninstall(configURL: config)
        let removed = try Data(contentsOf: config)
        XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(removed))
        XCTAssertEqual(String(decoding: removed, as: UTF8.self),
                       "plugins:\n  enabled:\n    [] # keep note\n  disabled:\n    []\nmodel: user\n")
        for name in HermesNativePlugin.fileNames {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file(name).path))
        }
    }

    private func installLegacy() throws {
        let descriptor = LocalAgentDescriptor.hermes
        try YamlHookConfigEditor.install(at: config, definitions: descriptor.hookEvents.map {
            YamlHookDefinition(event: $0, command: LocalAgentDescriptor.hermesHookCommand(event: $0, port: 7824), timeout: 5)
        }, marker: "/hooks/hermes")
    }
}
