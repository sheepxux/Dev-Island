import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class OpenClawPluginStorageMigrationTests: XCTestCase {
    func testPreparationIsReadOnlyAndPreservesTheCompleteLocalInstallation() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let before = try fixture.snapshot()
        _ = try fixture.prepare()
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(fixture.status, .local)
    }

    func testExternalProfileAndParentAliasHaveDisplayStateWithoutRelocationBinding() throws {
        for usesAlias in [false, true] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let profile = fixture.config.deletingLastPathComponent().resolvingSymlinksInPath()
            var config = fixture.config
            if usesAlias {
                let alias = fixture.root.appendingPathComponent("profile-alias", isDirectory: true)
                try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: profile)
                config = alias.appendingPathComponent("openclaw.json")
            }
            let before = try fixture.snapshot()
            let inspector: ManagedPluginVolumeInspector = { url in
                XCTAssertEqual(url.path, profile.path, "Disk inspection uses the canonical profile, never its alias")
                return .init(identifier: "external-profile", mountURL: fixture.root,
                             enforcesOwnership: true, isLocal: true, isExternal: true)
            }
            XCTAssertEqual(OpenClawPluginStorageMigration.inspect(configURL: config, volumeInspector: inspector),
                           .profileOnExternalDisk)
            let location = try OpenClawPluginStorageLocation.resolve(configURL: config, volumeInspector: inspector)
            XCTAssertEqual(location.placement, .local)
            XCTAssertFalse(location.isExternal)
            XCTAssertNil(location.binding)
            XCTAssertEqual(location.runtimeRootURL.path, profile.appendingPathComponent("hooks/dev-island/runtime").path)
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testUnknownInternalRemoteOrMismatchedProfileVolumeDoesNotClaimExternalStorage() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let before = try fixture.snapshot()
        for scenario in 0..<4 {
            let inspector: ManagedPluginVolumeInspector = { _ in
                if scenario == 0 { throw POSIXError(.ENOENT) }
                return .init(identifier: "profile-volume",
                             mountURL: scenario == 3 ? fixture.volume : fixture.root,
                             enforcesOwnership: true, isLocal: scenario != 1, isExternal: scenario != 2)
            }
            XCTAssertEqual(OpenClawPluginStorageMigration.inspect(configURL: fixture.config, volumeInspector: inspector),
                           .local)
        }
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testManagedExternalBindingRetainsPriorityOverProfileDiskDisplay() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        _ = try fixture.move()
        let before = try fixture.snapshot()
        let inspector: ManagedPluginVolumeInspector = { url in
            XCTAssertNotEqual(url.path, fixture.config.deletingLastPathComponent().path,
                              "An existing external binding does not use the profile-only display classification")
            return try fixture.inspector(url)
        }
        XCTAssertEqual(OpenClawPluginStorageMigration.inspect(configURL: fixture.config, volumeInspector: inspector), .external)
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testUnavailableNonlocalInternalAndNoownersVolumesRejectWithoutWrites() throws {
        for failure in 0..<4 {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            if failure == 0 { fixture.probe.unavailable = true }
            if failure == 1 { fixture.probe.local = false }
            if failure == 2 { fixture.probe.external = false }
            if failure == 3 { fixture.probe.ownership = false }
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try fixture.prepare())
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testPreparedPlanBindsTheVolumeIdentifierAndOwnershipState() throws {
        for failure in 0..<3 {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let plan = try fixture.prepare()
            if failure == 0 { fixture.probe.identifier = "replacement-volume" }
            if failure == 1 { fixture.probe.ownership = false }
            if failure == 2 { fixture.probe.unavailable = true }
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(plan))
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testIdenticalByteConfigOrAnySourceReplacementInvalidatesPreparedPlan() throws {
        for name in ["openclaw.json"] + OpenClawPluginStorageLocation.fileNames {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let plan = try fixture.prepare()
            let file = name == "openclaw.json" ? fixture.config : fixture.local.appendingPathComponent(name)
            try fixture.replace(Data(contentsOf: file), at: file)
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(plan), name)
            XCTAssertEqual(try fixture.snapshot(), before, name)
        }
    }

    func testUnexpectedSourceAndLinkedManagedFileCannotBeClaimedByMigration() throws {
        for linked in [false, true] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            if linked {
                let source = fixture.local.appendingPathComponent("handler.js")
                let outside = fixture.root.appendingPathComponent("foreign-handler.js")
                try FileManager.default.moveItem(at: source, to: outside)
                try FileManager.default.createSymbolicLink(at: source, withDestinationURL: outside)
            } else { try fixture.write(Data("user content".utf8), to: fixture.local.appendingPathComponent("notes.txt")) }
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try fixture.prepare())
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testUserControlledAncestorLinkIsRejectedByTheSharedDirectoryLayer() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let redirect = fixture.root.appendingPathComponent("redirect")
        try FileManager.default.createSymbolicLink(at: redirect, withDestinationURL: fixture.volume)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try ManagedPluginDirectory(redirect.appendingPathComponent("storage")))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testMoveKeepsSevenRealExternalFilesAndLeavesTheActiveRuntimeUntouched() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let runtime = fixture.local.appendingPathComponent("runtime", isDirectory: true)
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0); defer { Darwin.close(fd) }
        let socketURL = runtime.appendingPathComponent("approvals.sock")
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(socketURL.path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw XCTSkip("Fixture UDS path too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        XCTAssertEqual(withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }, 0)
        XCTAssertEqual(chmod(socketURL.path, 0o600), 0)
        let socketIdentity = try fixture.identity(socketURL)
        let runtimeIdentity = try fixture.identity(runtime)
        let location = try fixture.move()
        XCTAssertEqual(location.placement, .external)
        XCTAssertEqual(fixture.status, .external)
        XCTAssertEqual(try fixture.identity(runtime), runtimeIdentity)
        XCTAssertEqual(try fixture.identity(socketURL), socketIdentity)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.local.path), ["runtime"])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: location.payload.url.path)),
                       Set(OpenClawPluginStorageLocation.fileNames))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: location.scannerParent.url.path), ["dev-island"])
        XCTAssertEqual(location.runtimeRootURL.path, runtime.path)
        var info = stat(); XCTAssertEqual(lstat(location.payload.url.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFDIR, "The Hook scanner requires a real directory, never a leaf symlink")
        for file in OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            XCTAssertEqual(try Data(contentsOf: location.payload.url.appendingPathComponent(file.name)), file.data)
        }
        let refs = try OpenClawPluginPathEditor.references(Data(contentsOf: fixture.config))
        XCTAssertEqual(refs.native, [location.payload.physicalPath])
        XCTAssertEqual(refs.scanners, [location.scannerParent.physicalPath])
    }

    func testMovePreservesDisabledPolicyAndDoesNotGrantConversationAccess() throws {
        for referenced in [false, true] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            var original = try fixture.readConfig()
            original["plugins"] = ["enabled": false, "allow": ["another"], "deny": ["dev-island"],
                "entries": ["dev-island": ["enabled": false, "hooks": ["allowConversationAccess": false]]],
                "load": ["paths": referenced ? [fixture.local.path] : [String]()]]
            original["hooks"] = ["internal": ["enabled": false, "entries": ["dev-island": ["enabled": false]]]]
            try fixture.writeConfig(original)
            let moved = try fixture.move()
            var after = try fixture.readConfig()
            var beforePlugins = try XCTUnwrap(original["plugins"] as? [String: Any])
            var afterPlugins = try XCTUnwrap(after["plugins"] as? [String: Any])
            beforePlugins.removeValue(forKey: "load"); afterPlugins.removeValue(forKey: "load")
            XCTAssertEqual(afterPlugins as NSDictionary, beforePlugins as NSDictionary)
            var hooks = try XCTUnwrap(after["hooks"] as? [String: Any])
            var internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
            internalHooks.removeValue(forKey: "load"); hooks["internal"] = internalHooks; after["hooks"] = hooks
            XCTAssertEqual(after["hooks"] as? NSDictionary, original["hooks"] as? NSDictionary)
            XCTAssertEqual(try OpenClawPluginPathEditor.references(Data(contentsOf: fixture.config)).native,
                           referenced ? [moved.payload.physicalPath] : [])
        }
    }

    func testAConsumedPlanCannotPerformTheMoveTwice() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let plan = try fixture.prepare()
        XCTAssertEqual(try OpenClawPluginStorageMigration.commit(plan), .moved)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(plan))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testFailureAfterRetirementRequiresExplicitRecoveryAndOnlyFinishesTheAuthorizedMove() throws {
        for phase in OpenClawPluginStorageMigration.Phase.allCases where phase != .staged {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let plan = try fixture.prepare()
            var hit = false
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(plan, beforePhase: { current in
                guard current == phase else { return }; hit = true; throw POSIXError(.EIO)
            }), phase.rawValue)
            XCTAssertTrue(hit, phase.rawValue)
            let beforeRecovery = try fixture.snapshot()
            let recovery = try OpenClawPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector)
            XCTAssertEqual(try fixture.snapshot(), beforeRecovery)
            XCTAssertEqual(try OpenClawPluginStorageMigration.commit(recovery), .moved, phase.rawValue)
            XCTAssertEqual(fixture.status, .external)
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.local.appendingPathComponent("HOOK.md")))
        }
    }

    func testStagedFailureRetainsExactLocalSourceAndConfiguration() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let watched = Set([fixture.config] + OpenClawPluginStorageLocation.fileNames.map { fixture.local.appendingPathComponent($0) })
        let before = try Dictionary(uniqueKeysWithValues: watched.map { ($0, try ManagedConfigFile.snapshotIfExists(at: $0)?.readFingerprint) })
        var hit = false
        XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(fixture.prepare(), beforePhase: { phase in
            guard phase == .staged else { return }; hit = true; throw POSIXError(.EIO)
        }))
        XCTAssertTrue(hit)
        for file in watched { XCTAssertEqual(try ManagedConfigFile.snapshotIfExists(at: file)?.readFingerprint, before[file]!) }
        XCTAssertEqual(fixture.status, .local)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
    }

    func testVolumeLossAtEachDurablePhaseCanRecoverWithoutASecondImplicitMove() throws {
        for phase in OpenClawPluginStorageMigration.Phase.allCases {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            var hit = false
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(fixture.prepare(), beforePhase: { current in
                guard current == phase else { return }; hit = true; fixture.probe.unavailable = true
            }))
            XCTAssertTrue(hit)
            let unavailable = try fixture.snapshot()
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector))
            XCTAssertEqual(try fixture.snapshot(), unavailable)
            fixture.probe.unavailable = false
            let plan = try OpenClawPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector)
            XCTAssertEqual(try OpenClawPluginStorageMigration.commit(plan), phase == .staged ? .restoredLocal : .moved)
            XCTAssertEqual(fixture.status, phase == .staged ? .local : .external)
        }
    }

    func testForeignConfigurationAfterSourceRetirementBlocksRecoveryWithoutOverwritingIt() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        var hit = false
        let changed = Data(#"{"user":{"setting":"keep"}}"#.utf8)
        XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(fixture.prepare(), beforePhase: { phase in
            guard phase == .sourceRetired else { return }; hit = true
            try fixture.replace(changed, at: fixture.config)
        }))
        XCTAssertTrue(hit)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try OpenClawPluginStorageMigration.prepareRecovery(configURL: fixture.config,
            destination: fixture.destination, volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(try Data(contentsOf: fixture.config), changed)
    }

    func testReviewedPriorSevenFilePackMovesToCurrentWithoutChangingConsent() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        for file in OpenClawReviewedHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            try fixture.write(file.data, to: fixture.local.appendingPathComponent(file.name))
        }
        let before = try fixture.readConfig()["plugins"] as? NSDictionary
        let moved = try fixture.move()
        let after = try XCTUnwrap(try fixture.readConfig()["plugins"] as? [String: Any])
        var original = try XCTUnwrap(before as? [String: Any]); original["load"] = after["load"]
        XCTAssertEqual(after as NSDictionary, original as NSDictionary)
        for file in OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            XCTAssertEqual(try Data(contentsOf: moved.payload.url.appendingPathComponent(file.name)), file.data)
        }
    }

    func testHistoricalThreePointZeroMatcherRejectsEverySingleFileByteChangeAndShapeChange() throws {
        let original = try historicalFiles()
        XCTAssertTrue(OpenClawReviewedLocalStoragePayload.matches(original))
        for name in original.keys {
            var changed = original
            var bytes = try XCTUnwrap(changed[name]); bytes[0] ^= 1; changed[name] = bytes
            XCTAssertFalse(OpenClawReviewedLocalStoragePayload.matches(changed), name)
            changed = original; changed.removeValue(forKey: name)
            XCTAssertFalse(OpenClawReviewedLocalStoragePayload.matches(changed), name)
        }
        var extra = original; extra["foreign.js"] = Data("foreign".utf8)
        XCTAssertFalse(OpenClawReviewedLocalStoragePayload.matches(extra))
    }

    func testHistoricalThreePointZeroMigrationArchivesExactOldFilesAndPreservesDisabledConsent() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let historical = try historicalFiles()
        for (name, bytes) in historical { try fixture.write(bytes, to: fixture.local.appendingPathComponent(name)) }
        var config = try fixture.readConfig()
        var plugins = try XCTUnwrap(config["plugins"] as? [String: Any])
        plugins["enabled"] = false
        plugins["entries"] = ["dev-island": ["enabled": false, "hooks": ["allowConversationAccess": false]]]
        config["plugins"] = plugins; try fixture.writeConfig(config)
        let moved = try fixture.move()
        let base = try XCTUnwrap(moved.base).url
        for (name, bytes) in historical {
            XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent("archive/" + name)), bytes)
        }
        for file in OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            XCTAssertEqual(try Data(contentsOf: moved.payload.url.appendingPathComponent(file.name)), file.data)
        }
        let result = try XCTUnwrap(try fixture.readConfig()["plugins"] as? [String: Any])
        plugins["load"] = result["load"]
        XCTAssertEqual(result as NSDictionary, plugins as NSDictionary)
    }

    func testHistoricalThreePointZeroPackIsNeverAcceptedAsAnExternalLoadedInstallation() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let moved = try fixture.move()
        for (name, bytes) in try historicalFiles() {
            try fixture.replace(bytes, at: moved.payload.url.appendingPathComponent(name))
        }
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try OpenClawPluginStorageLocation.resolve(configURL: fixture.config, volumeInspector: fixture.inspector))
        XCTAssertThrowsError(try OpenClawStorageAdmission.capture(configURL: fixture.config, volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testRecoveryRejectsRewrittenPathsEvenWithSelfConsistentReplacementControlFiles() throws {
        for redirectedKey in ["originalNativePlugin", "nativePlugin", "scannerParent"] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let foreign = fixture.root.appendingPathComponent("foreign-source", isDirectory: true)
            try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            for file in OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files {
                try fixture.write(file.data, to: foreign.appendingPathComponent(file.name))
            }
            let plan = try fixture.prepare()
            var hit = false
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(plan, beforePhase: { phase in
                guard phase == .sourceRetirementStarted else { return }; hit = true; throw POSIXError(.EIO)
            }))
            XCTAssertTrue(hit)
            let base = plan.pluginURL.deletingLastPathComponent().deletingLastPathComponent()
            let record = base.appendingPathComponent("location.json"), control = base.appendingPathComponent("transaction.json")
            var journal = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: control)) as? [String: Any])
            var binding = try XCTUnwrap(journal["binding"] as? [String: Any])
            var paths = try XCTUnwrap(binding["paths"] as? [String: Any])
            paths[redirectedKey] = foreign.path; binding["paths"] = paths
            if redirectedKey == "originalNativePlugin" {
                journal["source"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ManagedPluginDirectory(foreign).identity))
            }
            try fixture.replace(JSONSerialization.data(withJSONObject: binding, options: [.sortedKeys]), at: record)
            journal["binding"] = binding
            let fingerprint = try XCTUnwrap(ManagedConfigFile.snapshotIfExists(at: record)).readFingerprint
            journal["recordFingerprint"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fingerprint))
            try fixture.replace(JSONSerialization.data(withJSONObject: journal, options: [.sortedKeys]), at: control)
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector), redirectedKey)
            XCTAssertEqual(try fixture.snapshot(), before, "Recovery must not consume a self-consistent foreign authority")
        }
    }

    func testForeignJournalReplacementAtACommitBoundaryIsNotAdoptedOrDeleted() throws {
        for phase in OpenClawPluginStorageMigration.Phase.allCases {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let plan = try fixture.prepare()
            let control = plan.pluginURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("transaction.json")
            var hit = false, replacement: String?
            var afterReplacement: [String: String]?
            XCTAssertThrowsError(try OpenClawPluginStorageMigration.commit(plan, beforePhase: { current in
                guard current == phase else { return }; hit = true
                let old = try fixture.identity(control)
                try fixture.replace(Data(contentsOf: control), at: control)
                replacement = try fixture.identity(control)
                XCTAssertNotEqual(old, replacement)
                afterReplacement = try fixture.snapshot()
            }), phase.rawValue)
            XCTAssertTrue(hit, phase.rawValue)
            XCTAssertEqual(try fixture.identity(control), replacement, phase.rawValue)
            XCTAssertEqual(try fixture.snapshot(), afterReplacement, "No further writes may borrow the replacement journal")
        }
    }

    func testUnavailableExternalStorageDoesNotFallBackToAnInternalInstallation() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        _ = try fixture.move()
        fixture.probe.unavailable = true
        let before = try fixture.snapshot()
        XCTAssertEqual(fixture.status, .unavailable)
        XCTAssertThrowsError(try OpenClawPluginStorageLocation.resolve(configURL: fixture.config, volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.local.appendingPathComponent("index.js")))
    }

    func testMalformedOrForeignProfileExternalReferenceCannotFallBackToValidLocalSources() throws {
        for path in ["/external/DevIsland-OpenClaw-wrong-profile/hooks", "/external/DevIsland-OpenClaw-malformed"] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            var root = try fixture.readConfig()
            var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
            var internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
            internalHooks["load"] = ["extraDirs": [path]]; hooks["internal"] = internalHooks; root["hooks"] = hooks
            try fixture.writeConfig(root)
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try OpenClawPluginStorageLocation.resolve(configURL: fixture.config, volumeInspector: fixture.inspector))
            XCTAssertThrowsError(try OpenClawStorageAdmission.capture(configURL: fixture.config, volumeInspector: fixture.inspector))
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testReappearingDefaultHookCannotShadowAnOtherwiseValidExternalInstallation() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let location = try fixture.move()
        let receipt = try OpenClawStorageAdmission.capture(configURL: fixture.config, volumeInspector: fixture.inspector)
        let manifest = try Data(contentsOf: location.payload.url.appendingPathComponent("HOOK.md"))
        try fixture.write(manifest, to: fixture.local.appendingPathComponent("HOOK.md"))
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try receipt.validate())
        XCTAssertFalse(receipt.isCurrent)
        XCTAssertThrowsError(try OpenClawStorageAdmission.capture(configURL: fixture.config, volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testAdmissionRevokesOnSourceConfigGenerationAndVolumeChanges() throws {
        for changed in ["HOOK.md", "handler.js", "openclaw.plugin.json", "index.js", "observer.mjs", "approvals-protocol.mjs", "approvals.mjs", "config", "binding", "control", "volume", "noowners"] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let location = try fixture.move()
            let admission = try OpenClawStorageAdmission.capture(configURL: fixture.config, volumeInspector: fixture.inspector)
            try admission.validate()
            if changed == "volume" { fixture.probe.identifier = "new-volume" }
            else if changed == "noowners" { fixture.probe.ownership = false }
            else {
                let file = changed == "config" ? fixture.config : changed == "binding"
                    ? try XCTUnwrap(location.base).url.appendingPathComponent("location.json") : changed == "control"
                    ? try XCTUnwrap(location.base).url.appendingPathComponent("transaction.json")
                    : location.payload.url.appendingPathComponent(changed)
                try fixture.replace(Data(contentsOf: file), at: file)
            }
            XCTAssertThrowsError(try admission.validate(), changed)
        }
    }

    func testNoOpExternalUpdatePreservesEveryFileAndControlIdentity() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        _ = try fixture.move()
        let before = try fixture.snapshot()
        try LocalHooksInstaller(.openClaw).installManagedHookPack(configURL: fixture.config,
            port: LocalHooksInstaller.defaultPort, allowOpenClawConversationAccess: true, volumeInspector: fixture.inspector)
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testExternalUpdateReplacesReviewedSourcesAndRequiresANewLoadedGeneration() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let old = try fixture.move()
        for file in OpenClawReviewedHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            try fixture.replace(file.data, at: old.payload.url.appendingPathComponent(file.name))
        }
        let before = try fixture.readConfig()
        try LocalHooksInstaller(.openClaw).installManagedHookPack(configURL: fixture.config,
            port: LocalHooksInstaller.defaultPort, allowOpenClawConversationAccess: true, volumeInspector: fixture.inspector)
        let updated = try OpenClawPluginStorageLocation.resolve(configURL: fixture.config, volumeInspector: fixture.inspector)
        XCTAssertNotEqual(updated.generation, old.generation)
        XCTAssertEqual(try fixture.readConfig() as NSDictionary, before as NSDictionary)
        for file in OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files {
            XCTAssertEqual(try Data(contentsOf: updated.payload.url.appendingPathComponent(file.name)), file.data)
        }
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.local.appendingPathComponent("index.js")))
    }

    func testExternalUninstallPreservesPreexistingScannerReferenceAndLocalRuntime() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let scanner = try fixture.prepare().pluginURL.deletingLastPathComponent().path
        var original = try fixture.readConfig()
        var hooks = try XCTUnwrap(original["hooks"] as? [String: Any])
        var internalHooks = try XCTUnwrap(hooks["internal"] as? [String: Any])
        internalHooks["load"] = ["extraDirs": ["/user-before", scanner, "/user-after"]]
        hooks["internal"] = internalHooks; original["hooks"] = hooks
        try fixture.writeConfig(original)
        let runtime = fixture.local.appendingPathComponent("runtime", isDirectory: true)
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let sentinel = runtime.appendingPathComponent("listener-owned")
        try fixture.write(Data("leave this to its owning listener".utf8), to: sentinel)
        let before = try ManagedConfigFile.snapshotIfExists(at: sentinel)?.readFingerprint
        let moved = try fixture.move()
        let base = try XCTUnwrap(moved.base).url
        _ = try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.openClaw],
            configURLsBySource: ["openclaw": fixture.config], openClawVolumeInspector: fixture.inspector)
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: base))
        let refs = try OpenClawPluginPathEditor.references(Data(contentsOf: fixture.config))
        XCTAssertEqual(refs.native, [])
        XCTAssertEqual(refs.scanners, ["/user-before", scanner, "/user-after"])
        XCTAssertEqual(try ManagedConfigFile.snapshotIfExists(at: sentinel)?.readFingerprint, before)
    }

    func testUninstallRejectsAReplacedJournalBeforeAnySourceOrConfigWrite() throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let location = try fixture.move()
        let control = try XCTUnwrap(location.base).url.appendingPathComponent("transaction.json")
        var calls = 0, replacement: [String: String]?
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.openClaw],
            configURLsBySource: ["openclaw": fixture.config], openClawVolumeInspector: fixture.inspector,
            beforeWrite: { _, _, index in
                calls += 1; guard index == 0 else { return }
                try fixture.replace(Data(contentsOf: control), at: control)
                replacement = try fixture.snapshot()
            }))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try fixture.snapshot(), replacement)
    }

    func testRecoveryFinishesUninstallAfterLossDuringConfigOrPayloadRollback() throws {
        for restoringConfiguration in [true, false] {
            let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
            let location = try fixture.move()
            let base = try XCTUnwrap(location.base).url
            let failed = restoringConfiguration ? location.payload.url.appendingPathComponent("HOOK.md") : fixture.config
            let restored = restoringConfiguration ? fixture.config : location.payload.url.appendingPathComponent("observer.mjs")
            let restorationKey = restoringConfiguration ? "configuration" : "observer.mjs"
            var calls: [URL] = []
            XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.openClaw],
                configURLsBySource: ["openclaw": fixture.config], openClawVolumeInspector: fixture.inspector,
                afterRollbackWrite: { url in
                    calls.append(url); XCTAssertEqual(url.path, restored.path)
                    throw POSIXError(.EIO)
                }, beforeWrite: { _, url, _ in if url.path == failed.path { throw POSIXError(.EIO) } }))
            XCTAssertEqual(calls.map(\.path), [restored.path])
            let journal = try JSONDecoder().decode(OpenClawPluginStorageMigration.Journal.self,
                from: Data(contentsOf: base.appendingPathComponent("transaction.json")))
            XCTAssertTrue(journal.removing); XCTAssertFalse(journal.completed)
            let recorded = try XCTUnwrap(journal.removalIntent?.restorations[restorationKey])
            let committed = try XCTUnwrap(ManagedConfigFile.snapshotIfExists(at: restored))
            XCTAssertTrue(recorded.staged.matchesRenamed(committed.readFingerprint),
                "Durable recovery must recognize the already committed replacement inode")
            let recovery = try OpenClawPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector)
            XCTAssertEqual(try OpenClawPluginStorageMigration.commit(recovery), .removed)
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: base))
            let references = try OpenClawPluginPathEditor.references(Data(contentsOf: fixture.config))
            XCTAssertEqual(references.native, []); XCTAssertEqual(references.scanners, [])
        }
    }

    private func historicalFiles() throws -> [String: Data] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/openclaw-3.0.0", isDirectory: true)
        return try Dictionary(uniqueKeysWithValues: OpenClawPluginStorageLocation.fileNames.map {
            ($0, try Data(contentsOf: root.appendingPathComponent($0)))
        })
    }
}

/// Real isolated files plus an injected live-volume inspector; no vendor process
/// or real user configuration is read by these fixtures.
final class OpenClawStorageTestFixture: @unchecked Sendable {
    let root: URL
    let home: URL
    let config: URL
    let local: URL
    let volume: URL
    let destination: URL
    let probe: OpenClawTestVolumeProbe
    var inspector: ManagedPluginVolumeInspector { { [probe] in try probe.inspect($0) } }
    var status: OpenClawPluginStorageMigration.Status {
        OpenClawPluginStorageMigration.inspect(configURL: config, volumeInspector: inspector)
    }

    init() throws {
        let parent = ProcessInfo.processInfo.environment["DEV_ISLAND_APPROVAL_TEST_HOME_BASE"]
            ?? "/Volumes/T7 Shield/MacMini/CodexFiles"
        guard FileManager.default.fileExists(atPath: parent) else { throw XCTSkip("A mounted fixture volume is required") }
        root = URL(fileURLWithPath: parent, isDirectory: true).appendingPathComponent("oc-" + UUID().uuidString.prefix(8), isDirectory: true)
        home = root.appendingPathComponent("h", isDirectory: true)
        config = home.appendingPathComponent(".openclaw/openclaw.json")
        local = home.appendingPathComponent(".openclaw/hooks/dev-island", isDirectory: true)
        volume = root.appendingPathComponent("volume", isDirectory: true)
        destination = volume.appendingPathComponent("storage", isDirectory: true)
        probe = OpenClawTestVolumeProbe(mount: volume)
        for directory in [config.deletingLastPathComponent(), destination] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        try LocalHooksInstaller(.openClaw).install(configURL: config, allowOpenClawConversationAccess: true)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    func prepare() throws -> OpenClawPluginStorageMigration.Plan {
        try OpenClawPluginStorageMigration.prepare(configURL: config, destination: destination, volumeInspector: inspector)
    }
    func move() throws -> OpenClawPluginStorageLocation {
        XCTAssertEqual(try OpenClawPluginStorageMigration.commit(prepare()), .moved)
        return try OpenClawPluginStorageLocation.resolve(configURL: config, volumeInspector: inspector)
    }
    func write(_ data: Data, to file: URL) throws {
        try data.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    func replace(_ data: Data, at file: URL) throws {
        let sibling = file.deletingLastPathComponent().appendingPathComponent("replacement-\(UUID())")
        try write(data, to: sibling)
        guard Darwin.rename(sibling.path, file.path) == 0 else { throw POSIXError(.EIO) }
    }
    func readConfig() throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any]) }
    func writeConfig(_ value: [String: Any]) throws { try write(JSONSerialization.data(withJSONObject: value), to: config) }
    func identity(_ file: URL) throws -> String {
        var info = stat(); guard lstat(file.path, &info) == 0 else { throw POSIXError(.ENOENT) }
        return "\(info.st_dev):\(info.st_ino):\(info.st_mode)"
    }
    func snapshot() throws -> [String: String] {
        var result: [String: String] = [:]
        func visit(_ url: URL) throws {
            var info = stat(); guard lstat(url.path, &info) == 0 else { throw POSIXError(.ENOENT) }
            let relative = String(url.path.dropFirst(root.path.count))
            var value = "\(info.st_dev):\(info.st_ino):\(info.st_mode):\(info.st_uid):\(info.st_nlink):\(info.st_size)"
                + ":\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                result[relative] = value
                for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) { try visit(child) }
            case S_IFLNK:
                value += ":" + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
                result[relative] = value
            case S_IFREG: result[relative] = value + ":" + (try Data(contentsOf: url)).base64EncodedString()
            default: result[relative] = value
            }
        }
        try visit(root); return result
    }
}

final class OpenClawTestVolumeProbe: @unchecked Sendable {
    let mount: URL
    private let lock = NSLock()
    private struct State {
        var identifier = "openclaw-test-volume", ownership = true, local = true, external = true, unavailable = false
    }
    private var state = State()
    init(mount: URL) { self.mount = mount }
    var identifier: String { get { access { $0.identifier } } set { access { $0.identifier = newValue } } }
    var ownership: Bool { get { access { $0.ownership } } set { access { $0.ownership = newValue } } }
    var local: Bool { get { access { $0.local } } set { access { $0.local = newValue } } }
    var external: Bool { get { access { $0.external } } set { access { $0.external = newValue } } }
    var unavailable: Bool { get { access { $0.unavailable } } set { access { $0.unavailable = newValue } } }
    func inspect(_ url: URL) throws -> ManagedPluginStorageVolume {
        try access {
            if $0.unavailable { throw POSIXError(.ENOENT) }
            return .init(identifier: $0.identifier, mountURL: mount, enforcesOwnership: $0.ownership,
                         isLocal: $0.local, isExternal: $0.external, fileSystemID: [17, 24])
        }
    }
    private func access<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try body(&state)
    }
}
