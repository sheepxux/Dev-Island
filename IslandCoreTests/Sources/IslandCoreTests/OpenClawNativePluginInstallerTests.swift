import Foundation
import XCTest
@testable import IslandCore

final class OpenClawNativePluginInstallerTests: XCTestCase {
    private var directory: URL!
    private var configURL: URL!
    private var packDirectory: URL!
    private let installer = LocalHooksInstaller(.openClaw)
    private var pack: ManagedHookPack { OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort) }

    override func setUpWithError() throws {
        let root = ProcessInfo.processInfo.environment["DEV_ISLAND_TEST_TMPDIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        directory = root.appendingPathComponent("openclaw-native-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        configURL = directory.appendingPathComponent("openclaw.json")
        packDirectory = installer.managedHookPackDirectoryURL(configURL: configURL)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testInitialInstallRequiresExplicitConversationAccessAndWritesNothing() throws {
        XCTAssertThrowsError(try installer.install(configURL: configURL)) {
            XCTAssertEqual($0 as? LocalHooksInstaller.OpenClawAccessError, .conversationAccessApprovalRequired)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))
        XCTAssertEqual(try pluginConfig()["entries"] as? NSDictionary, [
            "dev-island": ["enabled": true, "hooks": ["allowConversationAccess": true]],
        ])
    }

    func testOwnedLegacyPackCannotSilentlyAcquireConversationAccess() throws {
        try writeLegacyPack()
        try writeConfig(["hooks": ["internal": ["entries": ["dev-island": ["enabled": true]]]], "gateway": ["port": 18789]])
        let before = try snapshot()
        XCTAssertThrowsError(try installer.install(configURL: configURL, port: 18_888)) {
            XCTAssertEqual($0 as? LocalHooksInstaller.OpenClawAccessError, .conversationAccessApprovalRequired)
        }
        XCTAssertEqual(try snapshot(), before)
        XCTAssertTrue(installer.requiresUpdate(configURL: configURL))
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        XCTAssertTrue(installer.isInstalled(configURL: configURL))
        XCTAssertEqual(try readConfig()["gateway"] as? NSDictionary, ["port": 18789])
    }

    func testMissingFalseAndNonBooleanGrantsAreNeverRestoredByOrdinaryMaintenance() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let grants: [Any?] = [nil, false, 1, "true"]
        for grant in grants {
            var root = try readConfig()
            var plugins = try pluginConfig()
            var access: [String: Any] = ["userOption": "preserved"]
            access["allowConversationAccess"] = grant
            plugins["entries"] = ["dev-island": ["enabled": true, "hooks": access]]
            root["plugins"] = plugins
            try writeConfig(root)
            let before = try snapshot()
            XCTAssertFalse(installer.isInstalled(configURL: configURL))
            XCTAssertThrowsError(try installer.install(configURL: configURL, port: 18_888)) {
                XCTAssertEqual($0 as? LocalHooksInstaller.OpenClawAccessError, .conversationAccessApprovalRequired)
            }
            XCTAssertEqual(try snapshot(), before)
        }
    }

    func testGrantedNativePackCanRepairMissingFilesAndChangePortWithoutNewOptIn() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        for ownershipFile in ["index.js", "openclaw.plugin.json"] {
            for file in pack.files where file.name != ownershipFile {
                try FileManager.default.removeItem(at: packDirectory.appendingPathComponent(file.name))
            }
            try installer.install(configURL: configURL, port: 18_888)
            for file in OpenClawHookPack.render(port: 18_888).files {
                XCTAssertEqual(try Data(contentsOf: packDirectory.appendingPathComponent(file.name)), file.data)
            }
            try installer.install(configURL: configURL)
            XCTAssertTrue(installer.isInstalled(configURL: configURL))
        }
    }

    func testLegacyOwnershipDoesNotAdoptForeignNativeEntryOrEquivalentLoadPath() throws {
        try writeLegacyPack()
        let pluginVariants: [[String: Any]] = [
            ["entries": ["dev-island": ["enabled": true, "hooks": ["allowConversationAccess": true]]]],
            ["load": ["paths": [packDirectory.path]]],
            ["load": ["paths": [packDirectory.appendingPathComponent("index.js").path]]],
            ["load": ["paths": [packDirectory.appendingPathComponent("foreign-entry.js").path]]],
            ["load": ["paths": ["hooks/dev-island/../dev-island"]]],
        ]
        for plugins in pluginVariants {
            try writeConfig(["plugins": plugins])
            let before = try snapshot()
            XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)) {
                guard case StandalonePluginFileEditor.EditError.occupied = $0 else { return XCTFail("Unexpected \($0)") }
            }
            XCTAssertEqual(try snapshot(), before)
        }
    }

    func testLegacyOnlyUninstallPreservesForeignNativeConfiguration() throws {
        try writeLegacyPack()
        let plugins: [String: Any] = [
            "entries": ["dev-island": ["enabled": true, "hooks": ["allowConversationAccess": true], "config": ["user": "value"]]],
            "load": ["paths": [packDirectory.path]],
        ]
        try writeConfig([
            "hooks": ["internal": ["entries": ["dev-island": ["enabled": true, "env": ["USER": "value"]]]]],
            "plugins": plugins,
        ])
        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try pluginConfig() as NSDictionary, plugins as NSDictionary)
        XCTAssertEqual(try readConfig()["hooks"] as? NSDictionary, ["internal": ["entries": ["dev-island": ["env": ["USER": "value"]]]]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
    }

    func testNativeMixedOwnershipAndAlternateEntryDiscoveryFailBeforeAnyWrite() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        for name in ["index.js", "openclaw.plugin.json", "observer.mjs", "approvals-protocol.mjs", "approvals.mjs", "package.json", "index.ts", "index.mjs", "index.cjs"] {
            let url = packDirectory.appendingPathComponent(name)
            let previous = try? Data(contentsOf: url)
            try Data("foreign plugin content".utf8).write(to: url)
            let before = try snapshot(extraNames: [name])
            XCTAssertFalse(installer.isInstalled(configURL: configURL))
            XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true), name)
            XCTAssertEqual(try snapshot(extraNames: [name]), before, name)
            if let previous { try previous.write(to: url) } else { try FileManager.default.removeItem(at: url) }
        }
    }

    func testGlobalPluginPolicyIsNeverWidenedEvenWithOptIn() throws {
        let blockedPolicies: [[String: Any]] = [
            ["enabled": false], ["allow": ["other-plugin"]], ["deny": ["dev-island"]],
        ]
        for plugins in blockedPolicies {
            try writeConfig(["plugins": plugins])
            let before = try snapshot()
            XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)) {
                XCTAssertEqual($0 as? LocalHooksInstaller.OpenClawAccessError, .nativePluginPolicyBlocked)
            }
            XCTAssertEqual(try snapshot(), before)
        }
        let malformedPolicies: [[String: Any]] = [
            ["enabled": "true"], ["allow": "dev-island"], ["deny": [true]], ["load": ["paths": true]],
        ]
        for plugins in malformedPolicies {
            try writeConfig(["plugins": plugins])
            let before = try snapshot()
            XCTAssertThrowsError(try installer.install(configURL: configURL, allowOpenClawConversationAccess: true))
            XCTAssertEqual(try snapshot(), before)
        }
    }

    func testOptInPreservesGlobalPolicyAndUninstallRemovesOnlyNamedManagedFields() throws {
        try writeConfig(["plugins": ["enabled": true, "allow": [], "deny": ["other-blocked"],
                                     "load": ["paths": ["/other/plugin"], "watch": false],
                                     "entries": ["other-plugin": ["enabled": true]]]])
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        var root = try readConfig()
        var plugins = try pluginConfig()
        plugins["entries"] = [
            "other-plugin": ["enabled": true],
            "dev-island": ["enabled": true, "hooks": ["allowConversationAccess": true, "userHookOption": false],
                           "config": ["user": "preserved"]],
        ]
        plugins["load"] = ["paths": ["/other/plugin", packDirectory.path, packDirectory.path + "/"], "watch": false]
        root["plugins"] = plugins
        try writeConfig(root)
        let userFile = packDirectory.appendingPathComponent("notes.txt")
        try Data("user notes".utf8).write(to: userFile)
        try installer.uninstall(configURL: configURL)
        XCTAssertEqual(try pluginConfig() as NSDictionary, [
            "enabled": true, "allow": [], "deny": ["other-blocked"],
            "load": ["paths": ["/other/plugin", packDirectory.path + "/"], "watch": false],
            "entries": ["other-plugin": ["enabled": true],
                        "dev-island": ["hooks": ["userHookOption": false], "config": ["user": "preserved"]]],
        ])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: packDirectory.path), ["notes.txt"])
        XCTAssertEqual(try String(contentsOf: userFile, encoding: .utf8), "user notes")
    }

    func testNativeFilesAndConfigRollbackAfterEveryPossibleWriteFailure() throws {
        enum Failure: Error { case injected }
        for failedIndex in 0...pack.files.count {
            let before = try snapshot()
            XCTAssertThrowsError(try installer.installManagedHookPack(
                configURL: configURL, port: 18_888, allowOpenClawConversationAccess: true,
                beforeWrite: { _, index in if index == failedIndex { throw Failure.injected } }
            ))
            XCTAssertEqual(try snapshot(), before, "failed at \(failedIndex)")
        }
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        for failedIndex in 0...pack.files.count {
            var root = try readConfig()
            root["hooks"] = ["internal": ["entries": ["dev-island": ["enabled": false]]]]
            try writeConfig(root)
            let before = try snapshot()
            XCTAssertThrowsError(try installer.installManagedHookPack(
                configURL: configURL, port: 18_888,
                beforeWrite: { _, index in if index == failedIndex { throw Failure.injected } }
            ))
            XCTAssertEqual(try snapshot(), before, "failed at \(failedIndex)")
        }
    }

    func testConcurrentConfigAndDiscoveryChangesPreserveExternalBytesAndRollbackPack() throws {
        let externalConfig = Data(#"{"user":"concurrent"}"#.utf8)
        XCTAssertThrowsError(try installer.installManagedHookPack(
            configURL: configURL, port: 18_888, allowOpenClawConversationAccess: true,
            beforeWrite: { url, index in if index == self.pack.files.count { try externalConfig.write(to: url) } }
        ))
        XCTAssertEqual(try Data(contentsOf: configURL), externalConfig)
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        let package = packDirectory.appendingPathComponent("package.json")
        let externalPackage = Data(#"{"main":"foreign.js"}"#.utf8)
        XCTAssertThrowsError(try installer.installManagedHookPack(
            configURL: configURL, port: 18_888, allowOpenClawConversationAccess: true,
            beforeWrite: { _, index in if index == self.pack.files.count { try externalPackage.write(to: package) } }
        ))
        XCTAssertEqual(try Data(contentsOf: package), externalPackage)
        XCTAssertEqual(try Data(contentsOf: configURL), externalConfig)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: packDirectory.path), ["package.json"])
    }

    func testConcurrentGrantRevocationRollsBackFilesWhenConfigInitiallyNeededNoEdit() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        let originals = try snapshot()
        var root = try readConfig()
        var plugins = try pluginConfig()
        plugins["entries"] = ["dev-island": ["enabled": true, "hooks": ["allowConversationAccess": false]]]
        root["plugins"] = plugins
        let revoked = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        XCTAssertThrowsError(try installer.installManagedHookPack(
            configURL: configURL, port: 18_888,
            beforeWrite: { url, index in if index == self.pack.files.count { try revoked.write(to: url) } }
        ))
        XCTAssertEqual(try Data(contentsOf: configURL), revoked)
        for file in pack.files {
            let url = packDirectory.appendingPathComponent(file.name)
            XCTAssertEqual(try Data(contentsOf: url), originals[url.path])
        }
    }

    func testNativeOrphansCanBeRemovedWithoutAConfigurationFile() throws {
        try installer.install(configURL: configURL, allowOpenClawConversationAccess: true)
        try FileManager.default.removeItem(at: configURL)
        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(
            descriptors: [.openClaw], configURLsBySource: ["openclaw": configURL]
        )
        XCTAssertEqual(result.removedSources, ["openclaw"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: packDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))
    }

    private func writeLegacyPack() throws {
        try FileManager.default.createDirectory(at: packDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for file in pack.files.prefix(2) { try file.data.write(to: packDirectory.appendingPathComponent(file.name)) }
    }

    private func readConfig() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any])
    }

    private func pluginConfig() throws -> [String: Any] {
        try XCTUnwrap(readConfig()["plugins"] as? [String: Any])
    }

    private func writeConfig(_ root: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]).write(to: configURL)
    }

    private func snapshot(extraNames: [String] = []) throws -> [String: Data] {
        var files = [configURL!] + (pack.files.map(\.name) + extraNames).map { packDirectory.appendingPathComponent($0) }
        files = Array(Set(files))
        return try files.reduce(into: [:]) { result, url in
            if FileManager.default.fileExists(atPath: url.path) { result[url.path] = try Data(contentsOf: url) }
        }
    }
}
