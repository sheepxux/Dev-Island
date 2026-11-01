import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class HermesPluginStorageMigrationTests: XCTestCase {
    func testSystemTemporaryDirectoryAliasesSupportMigrationAndInspection() throws {
        for temporaryRoot in [FileManager.default.temporaryDirectory, URL(fileURLWithPath: "/tmp", isDirectory: true)] {
            let fixture = try Fixture(temporaryRoot: temporaryRoot)
            defer { fixture.remove() }
            let before = try fixture.snapshot()
            let plan = try fixture.prepare()
            XCTAssertEqual(try fixture.snapshot(), before)
            XCTAssertEqual(try HermesPluginStorageMigration.commit(plan), .moved)
            XCTAssertEqual(HermesPluginStorageMigration.inspect(configURL: fixture.config,
                volumeInspector: fixture.inspector), .external)
            XCTAssertTrue(HermesPluginInstaller.isInstalled(configURL: fixture.config,
                volumeInspector: fixture.inspector))
            XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
                configURL: fixture.config, volumeInspector: fixture.inspector))
            try fixture.assertCurrentPayload(at: try fixture.linkTarget())
        }
    }

    func testUserControlledAncestorSymlinkIsNotAcceptedAsASystemTemporaryAlias() throws {
        let fixture = try Fixture(temporaryRoot: FileManager.default.temporaryDirectory)
        defer { fixture.remove() }
        let selected = fixture.destination.appendingPathComponent("selected")
        try FileManager.default.createDirectory(at: selected, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let redirect = fixture.volume.appendingPathComponent("user-controlled-parent")
        try FileManager.default.createSymbolicLink(at: redirect, withDestinationURL: fixture.destination)
        let throughLink = redirect.appendingPathComponent("selected")
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try HermesPluginStorageDirectory(throughLink, privateDirectory: true)) { error in
            XCTAssertEqual(error as? HermesPluginStorageError, .unsafeLocation)
        }
        XCTAssertThrowsError(try HermesPluginStorageMigration.prepare(configURL: fixture.config,
            destination: throughLink, volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(HermesPluginStorageMigration.inspect(configURL: fixture.config,
            volumeInspector: fixture.inspector), .local)
    }

    /// macOS renumbers devices when it restarts or remounts a volume. A
    /// binding recorded before that must still resolve, or every external
    /// installation reads as an ownership conflict until it is moved again.
    func testBindingRecordedBeforeARestartStillResolvesAfterDevicesAreRenumbered() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let base = try fixture.linkTarget().deletingLastPathComponent()
        let recordURL = base.appendingPathComponent(HermesPluginStorageLocation.recordName)
        let journalURL = base.appendingPathComponent(HermesPluginStorageLocation.journalName)

        func renumbered(_ object: [String: Any]) -> [String: Any] {
            var object = object
            for key in ["base", "payload", "link"] {
                if var identity = object[key] as? [String: Any], let device = identity["device"] as? Int {
                    identity["device"] = device + 2
                    object[key] = identity
                }
            }
            if var volume = object["volume"] as? [String: Any] {
                volume["fileSystemID"] = [33, 44]
                object["volume"] = volume
            }
            return object
        }

        let record = renumbered(try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any]))
        try fixture.write(JSONSerialization.data(withJSONObject: record), to: recordURL)
        let recordSnapshot = try XCTUnwrap(ManagedConfigFile.snapshotIfExists(at: recordURL))
        var journal = renumbered(try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: journalURL)) as? [String: Any]))
        journal["binding"] = record
        journal["recordFingerprint"] = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(recordSnapshot.readFingerprint))
        try fixture.write(JSONSerialization.data(withJSONObject: journal), to: journalURL)

        XCTAssertEqual(HermesPluginStorageMigration.inspect(configURL: fixture.config,
            volumeInspector: fixture.inspector), .external)
        XCTAssertTrue(HermesPluginInstaller.isInstalled(configURL: fixture.config,
            volumeInspector: fixture.inspector))
        XCTAssertNoThrow(try HermesPluginInstaller.install(configURL: fixture.config,
            port: LocalHooksInstaller.defaultPort, volumeInspector: fixture.inspector))
    }

    /// The volume UUID, not the reassigned device number, names the drive.
    func testStorageIdentitiesIgnoreDeviceNumbersButNotVolumeOrInode() {
        let volume = HermesPluginStorageVolume(identifier: "drive", mountURL: URL(fileURLWithPath: "/Volumes/Drive"),
            enforcesOwnership: true, isLocal: true, fileSystemID: [16_777_240, 26])
        XCTAssertEqual(volume, HermesPluginStorageVolume(identifier: "drive",
            mountURL: URL(fileURLWithPath: "/Volumes/Drive"), enforcesOwnership: true, isLocal: true,
            fileSystemID: [16_777_242, 26]))
        XCTAssertNotEqual(volume, HermesPluginStorageVolume(identifier: "other",
            mountURL: URL(fileURLWithPath: "/Volumes/Drive"), enforcesOwnership: true, isLocal: true,
            fileSystemID: [16_777_240, 26]))

        var info = stat()
        info.st_dev = 16_777_232
        info.st_ino = 57_767_224
        let recorded = HermesPluginStorageIdentity(info)
        info.st_dev = 16_777_234
        XCTAssertEqual(HermesPluginStorageIdentity(info), recorded)
        info.st_ino += 1
        XCTAssertNotEqual(HermesPluginStorageIdentity(info), recorded)
    }

    func testPreparingAnEligibleMoveDoesNotCreateFilesOrRetireTheCurrentMarker() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try fixture.snapshot()
        _ = try fixture.prepare()
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testOwnershipIgnoringOrNonlocalDestinationIsRejectedWithoutWrites() throws {
        for ownership in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            fixture.probe.enforcesOwnership = ownership
            fixture.probe.isLocal = !ownership
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try fixture.prepare())
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testUnavailableVolumeNeverCreatesTheRequestedDestinationOrAnInternalFallback() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        fixture.probe.unavailable = true
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try fixture.prepare())
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
    }

    func testReplacingTheMountedVolumeBetweenPrepareAndCommitRejectsThePlanWithoutWrites() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plan = try fixture.prepare()
        fixture.probe.identifier = "replacement-volume"
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testLosingOwnershipEnforcementOrTheVolumeAfterPrepareRejectsCommitWithoutWrites() throws {
        for missing in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let plan = try fixture.prepare()
            fixture.probe.unavailable = missing
            fixture.probe.enforcesOwnership = missing
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan))
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testConfigurationEditAfterPreparationIsPreservedAndNoPayloadIsMoved() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plan = try fixture.prepare()
        let external = Data("# user changed this\nplugins: {enabled: [other], disabled: [dev-island]}\n".utf8)
        try fixture.write(external, to: fixture.config)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan))
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(try Data(contentsOf: fixture.config), external)
    }

    func testIdenticalByteSourceOrMarkerReplacementAfterPreparationInvalidatesThePlan() throws {
        for name in ["__init__.py", HermesNativePlugin.activationFileName] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let plan = try fixture.prepare()
            let file = fixture.leaf.appendingPathComponent(name)
            try fixture.replace(Data(contentsOf: file), at: file)
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan))
            XCTAssertEqual(try fixture.snapshot(), before, name)
        }
    }

    func testMigrationPreservesEveryConfigurationByteAndEnabledOrDisabledState() throws {
        for configuration in [
            "# keep comments\nmodel: 'user-model'\nplugins:\n  enabled: [other, dev-island]\n  disabled: []\n",
            "# explicitly disabled\nplugins:\n  enabled: [dev-island]\n  disabled: [dev-island, other]\n",
            "# not enabled\nplugins:\n  enabled: [other]\n  disabled: []\n",
        ] {
            let fixture = try Fixture(configuration: configuration)
            defer { fixture.remove() }
            let configBefore = try Data(contentsOf: fixture.config)
            let enabledBefore = HermesPluginInstaller.isEnabled(configURL: fixture.config)
            let markerBefore = try fixture.identity(fixture.leaf.appendingPathComponent(HermesNativePlugin.activationFileName))
            try fixture.move()
            let target = try fixture.linkTarget()
            let targetPath = try fixture.physicalPath(target)
            let destinationPath = try fixture.physicalPath(fixture.destination)
            XCTAssertTrue(targetPath.hasPrefix(destinationPath + "/") || targetPath == destinationPath)
            XCTAssertEqual(try Data(contentsOf: fixture.config), configBefore)
            XCTAssertEqual(HermesPluginInstaller.isEnabled(configURL: fixture.config,
                volumeInspector: fixture.inspector), enabledBefore)
            XCTAssertNotEqual(try fixture.identity(target.appendingPathComponent(HermesNativePlugin.activationFileName)), markerBefore)
            try fixture.assertCurrentPayload(at: target)
        }
    }

    func testMigrationDoesNotCreateConfigurationWhenTheProfileHasNone() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.config)
        try fixture.move()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.config.path))
        XCTAssertFalse(HermesPluginInstaller.isEnabled(configURL: fixture.config,
            volumeInspector: fixture.inspector))
        try fixture.assertCurrentPayload(at: fixture.linkTarget())
    }

    func testReviewedV2InstallationMigratesAsACompleteSetWithoutChangingConsent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for (name, bytes) in HermesNativePluginReviewedObserverV2.render(port: LocalHooksInstaller.defaultPort) {
            try fixture.write(bytes, to: fixture.leaf.appendingPathComponent(name))
        }
        let configuration = try Data(contentsOf: fixture.config)
        XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: fixture.config))
        XCTAssertFalse(HermesPluginInstaller.isInstalled(configURL: fixture.config))
        try fixture.move()
        XCTAssertEqual(try Data(contentsOf: fixture.config), configuration)
        try fixture.assertCurrentPayload(at: fixture.linkTarget())
        XCTAssertTrue(HermesPluginInstaller.isEnabled(configURL: fixture.config, volumeInspector: fixture.inspector))
    }

    func testUnrecognizedSourceEntryIsNotDeletedOrMoved() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(Data("user-owned notes".utf8), to: fixture.leaf.appendingPathComponent("notes.txt"))
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try fixture.prepare())
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testRecognizedPythonCacheIsArchivedWithoutBecomingActivePayload() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cache = fixture.leaf.appendingPathComponent("__pycache__")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let cachedBytes = Data("derived-cache-fixture-not-executable".utf8)
        try fixture.write(cachedBytes, to: cache.appendingPathComponent("__init__.cpython-314.pyc"))
        let plan = try fixture.prepare()
        XCTAssertEqual(try HermesPluginStorageMigration.commit(plan), .moved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.pluginURL.appendingPathComponent("__pycache__").path))
        let archive = plan.pluginURL.deletingLastPathComponent().appendingPathComponent("archive")
        let archivedFiles = try FileManager.default.contentsOfDirectory(at: archive, includingPropertiesForKeys: nil)
        let archivedBytes = try archivedFiles.map { try Data(contentsOf: $0) }
        XCTAssertEqual(archivedBytes.filter { $0 == cachedBytes }.count, 1)
        try fixture.assertCurrentPayload(at: plan.pluginURL)
    }

    func testUnrelatedOrLinkedPythonCacheCannotBeClaimed() throws {
        for linked in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let cache = fixture.leaf.appendingPathComponent("__pycache__")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            if linked {
                try FileManager.default.createSymbolicLink(at: cache.appendingPathComponent("__init__.cpython-314.pyc"),
                    withDestinationURL: fixture.config)
            } else {
                try fixture.write(Data("foreign module".utf8), to: cache.appendingPathComponent("other.cpython-314.pyc"))
            }
            let before = try fixture.snapshot()
            XCTAssertThrowsError(try fixture.prepare())
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testEmptyPythonCacheDirectoryDoesNotTurnAnEligibleMoveIntoARecoveryFailure() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.leaf.appendingPathComponent("__pycache__"),
            withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let plan = try fixture.prepare()
        XCTAssertEqual(try HermesPluginStorageMigration.commit(plan), .moved)
        try fixture.assertCurrentPayload(at: plan.pluginURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.pluginURL.appendingPathComponent("__pycache__").path))
    }

    func testFailureAfterEveryCommitPhaseRestoresSourceBytesWithoutRevivingRetiredMarker() throws {
        let phases: [HermesPluginStorageMigration.Phase] = [.staged, .markerRetired, .sourceRenamed, .linkCommitted, .cleanupStarted]
        for phase in phases {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let config = try Data(contentsOf: fixture.config)
            let marker = fixture.leaf.appendingPathComponent(HermesNativePlugin.activationFileName)
            let markerBefore = try fixture.identity(marker)
            let plan = try fixture.prepare()
            XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan, beforePhase: { reached in
                if reached == phase { throw POSIXError(.EIO) }
            }), phase.rawValue)
            XCTAssertEqual(try Data(contentsOf: fixture.config), config, phase.rawValue)
            try fixture.assertCurrentPayload(at: fixture.leaf)
            XCTAssertThrowsError(try fixture.linkTarget(), "Rollback must restore the original real directory")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [], phase.rawValue)
            if phase == .staged { XCTAssertEqual(try fixture.identity(marker), markerBefore) }
            else { XCTAssertNotEqual(try fixture.identity(marker), markerBefore, "Retired marker identity must not be resurrected") }
        }
    }

    func testVolumeLossAtEveryCommitPhaseLeavesARecoverableTransaction() throws {
        let phases: [HermesPluginStorageMigration.Phase] = [.staged, .markerRetired, .sourceRenamed, .linkCommitted, .cleanupStarted]
        for phase in phases {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let config = try Data(contentsOf: fixture.config)
            let plan = try fixture.prepare()
            XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan, beforePhase: { reached in
                if reached == phase {
                    fixture.probe.unavailable = true
                    throw POSIXError(.EIO)
                }
            })) { error in
                XCTAssertEqual(error as? HermesPluginStorageError, .recoveryRequired, phase.rawValue)
            }
            let unavailableState = try fixture.snapshot()
            XCTAssertThrowsError(try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector))
            XCTAssertEqual(try fixture.snapshot(), unavailableState)
            fixture.probe.unavailable = false
            let beforePreparation = try fixture.snapshot()
            let recovery = try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector)
            XCTAssertEqual(try fixture.snapshot(), beforePreparation, "Recovery preparation is read-only")
            XCTAssertEqual(try HermesPluginStorageMigration.commit(recovery), .recovered)
            XCTAssertEqual(try Data(contentsOf: fixture.config), config)
            try fixture.assertCurrentPayload(at: fixture.leaf)
            XCTAssertThrowsError(try fixture.linkTarget())
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
        }
    }

    func testForeignConfigurationEditDuringCommitIsPreservedAndRecoveryDoesNotOverwriteIt() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let external = Data("# vendor edited meanwhile\nplugins: {enabled: [other], disabled: [dev-island]}\n".utf8)
        let plan = try fixture.prepare()
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan, beforePhase: { phase in
            if phase == .linkCommitted { try fixture.write(external, to: fixture.config) }
        })) { XCTAssertEqual($0 as? HermesPluginStorageError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: fixture.config), external)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
            destination: fixture.destination, volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testForeignTargetEditSurvivesFailedRollback() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let external = Data("user-edited target source".utf8)
        let plan = try fixture.prepare()
        let file = plan.pluginURL.appendingPathComponent("__init__.py")
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan, beforePhase: { phase in
            if phase == .linkCommitted {
                try fixture.write(external, to: file)
                throw POSIXError(.EIO)
            }
        })) { XCTAssertEqual($0 as? HermesPluginStorageError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: file), external)
    }

    func testIdenticalByteForeignTargetReplacementAtCleanupCannotBeCommittedOrDeletedByRollback() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plan = try fixture.prepare()
        let file = plan.pluginURL.appendingPathComponent("__init__.py")
        var replacementIdentity: String?
        let expected = try XCTUnwrap(HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort)["__init__.py"])
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan, beforePhase: { phase in
            if phase == .cleanupStarted {
                try fixture.replace(expected, at: file)
                replacementIdentity = try fixture.identity(file)
            }
        }))
        let identity = try XCTUnwrap(replacementIdentity)
        XCTAssertEqual(try fixture.identity(file), identity, "Rollback must preserve a foreign inode, even with identical bytes")
        XCTAssertEqual(try Data(contentsOf: file), expected)
    }

    func testConsumedMigrationPlanCannotBeReplayed() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plan = try fixture.prepare()
        XCTAssertEqual(try HermesPluginStorageMigration.commit(plan), .moved)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testStagedMigrationRejectsAnIdenticalByteForeignJournalWithoutRetiringSourceOrAdoptingRecovery() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let original = try fixture.snapshot()
        let sourceKey = String(fixture.leaf.path.dropFirst(fixture.root.path.count))
        let configKey = String(fixture.config.path.dropFirst(fixture.root.path.count))
        let sourceBefore = original.filter { $0.key == configKey || $0.key == sourceKey || $0.key.hasPrefix(sourceKey + "/") }
        let plan = try fixture.prepare()
        let journalURL = plan.pluginURL.deletingLastPathComponent().appendingPathComponent(HermesPluginStorageLocation.journalName)
        var phases: [HermesPluginStorageMigration.Phase] = []
        var replacementSnapshot: [String: String]?
        var replacementIdentity: String?
        XCTAssertThrowsError(try HermesPluginStorageMigration.commit(plan, beforePhase: { phase in
            phases.append(phase)
            guard phase == .staged else { return }
            let data = try Data(contentsOf: journalURL)
            let priorIdentity = try fixture.identity(journalURL)
            try fixture.replace(data, at: journalURL)
            replacementIdentity = try fixture.identity(journalURL)
            XCTAssertNotEqual(replacementIdentity, priorIdentity)
            replacementSnapshot = try fixture.snapshot()
            // Return normally: the production control guard, not a thrown
            // test error, must reject the subsequent marker retirement.
        })) { error in
            XCTAssertEqual(error as? HermesPluginStorageError, .recoveryRequired)
        }
        XCTAssertEqual(phases, [.staged])
        let after = try fixture.snapshot()
        XCTAssertEqual(after, try XCTUnwrap(replacementSnapshot),
            "Automatic rollback must not adopt or mutate the replacement journal")
        XCTAssertEqual(after.filter { $0.key == configKey || $0.key == sourceKey || $0.key.hasPrefix(sourceKey + "/") }, sourceBefore)
        XCTAssertEqual(try fixture.identity(journalURL), try XCTUnwrap(replacementIdentity))
    }

    func testForeignLeafLinkCannotBeAdoptedEvenWhenItsTargetContainsCurrentPayload() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let foreign = fixture.volume.appendingPathComponent("unbound-plugin")
        try FileManager.default.moveItem(at: fixture.leaf, to: foreign)
        try FileManager.default.createSymbolicLink(at: fixture.leaf, withDestinationURL: foreign)
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try fixture.prepare())
        XCTAssertFalse(HermesPluginInstaller.isInstalled(configURL: fixture.config,
            volumeInspector: fixture.inspector))
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: fixture.config,
            volumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testActivationAllowsOnlyTheBoundManagedLeafAndStillRejectsOtherLinkedPlugins() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let vendor = fixture.profile.appendingPathComponent("hermes-agent")
        XCTAssertTrue(HermesPluginActivation.hasUnambiguousPlugin(profile: fixture.profile,
            source: vendor, volumeInspector: fixture.inspector))
        for isDirectory in [true, false] {
            // Activation passes a realpath-derived profile; directory listings
            // spell the linked leaf with a trailing slash.
            let canonical = URL(fileURLWithPath: fixture.profile.path, isDirectory: isDirectory)
            XCTAssertTrue(HermesPluginActivation.hasUnambiguousPlugin(profile: canonical,
                source: vendor, volumeInspector: fixture.inspector), "isDirectory: \(isDirectory)")
        }
        let other = fixture.leaf.deletingLastPathComponent().appendingPathComponent("other")
        try FileManager.default.createSymbolicLink(at: other, withDestinationURL: fixture.linkTarget())
        XCTAssertFalse(HermesPluginActivation.hasUnambiguousPlugin(profile: fixture.profile,
            source: vendor, volumeInspector: fixture.inspector))
        try FileManager.default.removeItem(at: other)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        try fixture.write(Data("name: dev-island\n".utf8), to: other.appendingPathComponent("plugin.yaml"))
        XCTAssertFalse(HermesPluginActivation.hasUnambiguousPlugin(profile: fixture.profile,
            source: vendor, volumeInspector: fixture.inspector))
    }

    func testExternalPayloadDoesNotPermitASymlinkForAnyManagedFile() throws {
        for name in HermesNativePlugin.fileNames {
            let fixture = try Fixture()
            defer { fixture.remove() }
            try fixture.move()
            let target = try fixture.linkTarget()
            let managed = target.appendingPathComponent(name)
            let foreign = fixture.volume.appendingPathComponent("foreign-\(name)")
            try FileManager.default.moveItem(at: managed, to: foreign)
            try FileManager.default.createSymbolicLink(at: managed, withDestinationURL: foreign)
            let before = try fixture.snapshot()
            XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
                configURL: fixture.config, volumeInspector: fixture.inspector), name)
            XCTAssertThrowsError(try HermesPluginInstaller.install(configURL: fixture.config,
                port: LocalHooksInstaller.defaultPort, volumeInspector: fixture.inspector))
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testNoOpExternalUpdateKeepsTheLiveMarkerAndDiscoveryLinkIdentities() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let identities = try HermesNativePlugin.fileNames.map { try fixture.identity(target.appendingPathComponent($0)) }
        let link = try fixture.identity(fixture.leaf)
        let config = try Data(contentsOf: fixture.config)
        XCTAssertFalse(try HermesPluginInstaller.install(configURL: fixture.config,
            port: LocalHooksInstaller.defaultPort, volumeInspector: fixture.inspector))
        XCTAssertEqual(try HermesNativePlugin.fileNames.map { try fixture.identity(target.appendingPathComponent($0)) }, identities)
        XCTAssertEqual(try fixture.identity(fixture.leaf), link)
        XCTAssertEqual(try Data(contentsOf: fixture.config), config)
    }

    func testExternalSourceRepairWritesTheBoundTargetAndRetiresTheOldMarker() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let link = try fixture.identity(fixture.leaf)
        let config = try Data(contentsOf: fixture.config)
        let previous = HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort)
        for (name, data) in previous { try fixture.write(data, to: target.appendingPathComponent(name)) }
        let marker = try fixture.identity(target.appendingPathComponent(HermesNativePlugin.activationFileName))
        XCTAssertTrue(try HermesPluginInstaller.install(configURL: fixture.config,
            port: LocalHooksInstaller.defaultPort, volumeInspector: fixture.inspector))
        try fixture.assertCurrentPayload(at: target)
        XCTAssertNotEqual(try fixture.identity(target.appendingPathComponent(HermesNativePlugin.activationFileName)), marker)
        XCTAssertEqual(try fixture.identity(fixture.leaf), link)
        XCTAssertEqual(try Data(contentsOf: fixture.config), config)
    }

    func testExternalUninstallRetiresMarkerFirstAndRemovesOnlyOwnedLocationFiles() throws {
        let fixture = try Fixture(configuration: "# keep\nplugins:\n  enabled: [other, dev-island]\n  disabled: [blocked]\nmodel: user\n")
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let cache = target.appendingPathComponent("__pycache__")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        // A valid cache may exceed the source-file cap; removal supports the
        // same 512 KiB cache bound as migration and explicit recovery.
        try fixture.write(Data(repeating: 0x50, count: 300 * 1_024),
            to: cache.appendingPathComponent("__init__.cpython-313.pyc"))
        let unrelated = fixture.destination.appendingPathComponent("user-notes.txt")
        let notes = Data("unrelated destination file".utf8)
        try fixture.write(notes, to: unrelated)
        var operations: [String] = []
        let result = try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
            beforeWrite: { _, file, _ in operations.append(file.lastPathComponent) })
        XCTAssertEqual(result.removedSources, ["hermes"])
        XCTAssertEqual(operations.first, HermesNativePlugin.activationFileName)
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.leaf))
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.deletingLastPathComponent()))
        XCTAssertEqual(try Data(contentsOf: unrelated), notes)
        let remaining = try String(contentsOf: fixture.config, encoding: .utf8)
        XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(remaining.utf8)))
        XCTAssertTrue(remaining.contains("# keep\n"))
        XCTAssertTrue(remaining.contains("other"))
        XCTAssertTrue(remaining.contains("disabled: [blocked]\nmodel: user\n"))
    }

    func testExternalUninstallFailureRestoresOwnedPayloadAndConfigButNotRetiredMarkerIdentity() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let config = try Data(contentsOf: fixture.config)
        let link = try fixture.identity(fixture.leaf)
        let marker = target.appendingPathComponent(HermesNativePlugin.activationFileName)
        let beforeMarker = try fixture.identity(marker)
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
            beforeWrite: { _, _, index in if index == 1 { throw POSIXError(.EIO) } }))
        XCTAssertEqual(try Data(contentsOf: fixture.config), config)
        XCTAssertEqual(try fixture.identity(fixture.leaf), link)
        XCTAssertNotEqual(try fixture.identity(marker), beforeMarker)
        try fixture.assertCurrentPayload(at: target)
        XCTAssertTrue(HermesPluginInstaller.isInstalled(configURL: fixture.config, volumeInspector: fixture.inspector))
    }

    func testExternalUninstallRollbackPreservesAConcurrentForeignMarker() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let marker = try fixture.linkTarget().appendingPathComponent(HermesNativePlugin.activationFileName)
        let external = Data("external marker replacement".utf8)
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
            beforeWrite: { _, _, index in
                if index == 1 {
                    try fixture.write(external, to: marker)
                    throw POSIXError(.EIO)
                }
            }))
        XCTAssertEqual(try Data(contentsOf: marker), external)
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: fixture.config, volumeInspector: fixture.inspector))
    }

    func testMissingExternalVolumePreventsUninstallBeforeAnyWrite() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        fixture.probe.unavailable = true
        let before = try fixture.snapshot()
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector))
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testUninstallCanFinishAfterVolumeLossDuringMetadataCleanupWithoutRestoringConsent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        // Fail at the semantic boundary after code cleanup, not an implementation call count.
        fixture.probe.unavailableWhenMissing = target
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector))
        let configAfterRemoval = try Data(contentsOf: fixture.config)
        XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(configAfterRemoval))
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target))
        fixture.probe.unavailableWhenMissing = nil
        let recovery = try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
            destination: fixture.destination, volumeInspector: fixture.inspector)
        XCTAssertEqual(try HermesPluginStorageMigration.commit(recovery), .removed)
        XCTAssertEqual(try Data(contentsOf: fixture.config), configAfterRemoval)
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.leaf))
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.deletingLastPathComponent()))
    }

    func testUninstallIntentSurvivesVolumeLossBeforeAnyFileAndAfterPartialRemoval() throws {
        for beforeAnyFile in [true, false] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            try fixture.move()
            let target = try fixture.linkTarget()
            let journalURL = target.deletingLastPathComponent().appendingPathComponent(HermesPluginStorageLocation.journalName)
            let sourcePath = try fixture.physicalPath(target.appendingPathComponent("__init__.py"))
            let configuration = try Data(contentsOf: fixture.config)
            var interrupted = false
            XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
                configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
                beforeWrite: { _, url, index in
                    if beforeAnyFile { guard index == 0 else { return } }
                    else { guard try fixture.physicalPath(url) == sourcePath else { return } }
                    let journal = try JSONDecoder().decode(HermesPluginStorageMigration.Journal.self,
                        from: Data(contentsOf: journalURL))
                    XCTAssertTrue(journal.removing, "Removal authority must be durable before the first file change")
                    XCTAssertFalse(journal.completed)
                    XCTAssertNotNil(journal.removalIntent)
                    interrupted = true
                    fixture.probe.unavailable = true
                    throw POSIXError(.EIO)
                })) { error in
                    XCTAssertTrue((error as? LocalAgentHookMaintenanceError)?.requiresManualReview == true)
                }
            XCTAssertTrue(interrupted)
            if beforeAnyFile { XCTAssertEqual(try Data(contentsOf: fixture.config), configuration) }
            else { XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(contentsOf: fixture.config))) }
            let unavailable = try fixture.snapshot()
            XCTAssertThrowsError(try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector))
            XCTAssertEqual(try fixture.snapshot(), unavailable)
            fixture.probe.unavailable = false
            let beforeRecovery = try fixture.snapshot()
            let recovery = try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector)
            XCTAssertEqual(try fixture.snapshot(), beforeRecovery)
            XCTAssertEqual(try HermesPluginStorageMigration.commit(recovery), .removed)
            XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(contentsOf: fixture.config)))
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.leaf))
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.deletingLastPathComponent()))
        }
    }

    func testUninstallInterruptionAfterAllFilesKeepsIntentAndRecoveryFinishesRemoval() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let journalURL = target.deletingLastPathComponent().appendingPathComponent(HermesPluginStorageLocation.journalName)
        var reachedMetadata = false
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
            afterFileWrites: {
                reachedMetadata = true
                XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(contentsOf: fixture.config)))
                for name in HermesNativePlugin.fileNames {
                    XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.appendingPathComponent(name)))
                }
                let journal = try JSONDecoder().decode(HermesPluginStorageMigration.Journal.self,
                    from: Data(contentsOf: journalURL))
                XCTAssertTrue(journal.removing)
                XCTAssertNotNil(journal.removalIntent)
                throw POSIXError(.EIO)
            })) { error in
                XCTAssertTrue((error as? LocalAgentHookMaintenanceError)?.requiresManualReview == true)
            }
        XCTAssertTrue(reachedMetadata)
        let configurationAfterRemoval = try Data(contentsOf: fixture.config)
        let recovery = try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
            destination: fixture.destination, volumeInspector: fixture.inspector)
        XCTAssertEqual(try HermesPluginStorageMigration.commit(recovery), .removed)
        XCTAssertEqual(try Data(contentsOf: fixture.config), configurationAfterRemoval)
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.leaf))
        XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.deletingLastPathComponent()))
    }

    func testCrossAgentUninstallFailureRestoresFilesAndCancelsOnlyItsOwnRemovalIntent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let openClawURL = fixture.home.appendingPathComponent("openclaw.json")
        let openClaw = LocalHooksInstaller(.openClaw)
        try openClaw.install(configURL: openClawURL, allowOpenClawConversationAccess: true)
        let packFiles = openClaw.managedHookPackFileURLs(configURL: openClawURL)
        let first = try XCTUnwrap(packFiles.first)
        let last = try XCTUnwrap(packFiles.last)
        let journalURL = target.deletingLastPathComponent().appendingPathComponent(HermesPluginStorageLocation.journalName)
        let tracked = [fixture.config, openClawURL, journalURL] + packFiles
        let original = try Dictionary(uniqueKeysWithValues: tracked.map { ($0, try Data(contentsOf: $0)) })
        var interrupted = false
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes, .openClaw],
            configURLsBySource: ["hermes": fixture.config, "openclaw": openClawURL],
            hermesVolumeInspector: fixture.inspector,
            beforeWrite: { _, url, _ in
                guard url == last else { return }
                interrupted = true
                XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: first))
                XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(contentsOf: fixture.config)))
                throw POSIXError(.EIO)
            })) { error in
                XCTAssertEqual(error as? LocalAgentHookMaintenanceError,
                    .writeFailed(source: "openclaw", rollbackConflicts: []))
            }
        XCTAssertTrue(interrupted)
        for url in tracked { XCTAssertEqual(try Data(contentsOf: url), original[url], url.lastPathComponent) }
        try fixture.assertCurrentPayload(at: target)
        XCTAssertTrue(HermesPluginInstaller.isInstalled(configURL: fixture.config, volumeInspector: fixture.inspector))
        XCTAssertTrue(openClaw.isInstalled(configURL: openClawURL))
        let journal = try JSONDecoder().decode(HermesPluginStorageMigration.Journal.self,
            from: Data(contentsOf: journalURL))
        XCTAssertTrue(journal.completed)
        XCTAssertFalse(journal.removing)
        XCTAssertNil(journal.removalIntent)
    }

    func testUninstallRollbackCannotCancelAnIdenticalByteForeignJournalReplacement() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let journalURL = try fixture.linkTarget().deletingLastPathComponent()
            .appendingPathComponent(HermesPluginStorageLocation.journalName)
        var replacedIdentity: String?
        var replacedData: Data?
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
            beforeWrite: { _, _, index in
                guard index == 1 else { return }
                let data = try Data(contentsOf: journalURL)
                let oldIdentity = try fixture.identity(journalURL)
                try fixture.replace(data, at: journalURL)
                replacedIdentity = try fixture.identity(journalURL)
                replacedData = data
                XCTAssertNotEqual(replacedIdentity, oldIdentity)
                throw POSIXError(.EIO)
            })) { error in
                XCTAssertTrue((error as? LocalAgentHookMaintenanceError)?.requiresManualReview == true)
            }
        XCTAssertNotNil(replacedIdentity)
        XCTAssertEqual(try fixture.identity(journalURL), replacedIdentity)
        XCTAssertEqual(try Data(contentsOf: journalURL), replacedData)
        let journal = try JSONDecoder().decode(HermesPluginStorageMigration.Journal.self,
            from: Data(contentsOf: journalURL))
        XCTAssertTrue(journal.removing)
        XCTAssertFalse(journal.completed)
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: fixture.config, volumeInspector: fixture.inspector))
    }

    func testUninstallRejectsAnIdenticalByteForeignJournalBeforeRetiringAnyFile() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let target = try fixture.linkTarget()
        let journalURL = target.deletingLastPathComponent().appendingPathComponent(HermesPluginStorageLocation.journalName)
        let watched = Set(([fixture.config, fixture.leaf, target]
            + HermesNativePlugin.fileNames.map { target.appendingPathComponent($0) })
            .map { String($0.path.dropFirst(fixture.root.path.count)) })
        let ownedBefore = try fixture.snapshot().filter { watched.contains($0.key) }
        var callbacks = 0
        var replacementSnapshot: [String: String]?
        var replacementIdentity: String?
        XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
            configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
            beforeWrite: { _, _, index in
                callbacks += 1
                guard index == 0 else { return }
                let data = try Data(contentsOf: journalURL)
                let priorIdentity = try fixture.identity(journalURL)
                try fixture.replace(data, at: journalURL)
                replacementIdentity = try fixture.identity(journalURL)
                XCTAssertNotEqual(replacementIdentity, priorIdentity)
                replacementSnapshot = try fixture.snapshot()
                // The callback does not throw; validatePending must stop the
                // first marker removal and every later configuration write.
            })) { error in
                XCTAssertTrue((error as? LocalAgentHookMaintenanceError)?.requiresManualReview == true)
            }
        XCTAssertEqual(callbacks, 1)
        let after = try fixture.snapshot()
        XCTAssertEqual(after, try XCTUnwrap(replacementSnapshot))
        XCTAssertEqual(after.filter { watched.contains($0.key) }, ownedBefore,
            "Marker, configuration, payload and discovery link must receive zero writes")
        XCTAssertEqual(try fixture.identity(journalURL), try XCTUnwrap(replacementIdentity))
    }

    func testRecoveryFinishesRemovalAfterProcessLossDuringConfigurationOrPayloadRollback() throws {
        for restoreConfiguration in [true, false] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            try fixture.move()
            let target = try fixture.linkTarget()
            let failBefore = try fixture.physicalPath(target.appendingPathComponent(restoreConfiguration ? "plugin.yaml" : "__init__.py"))
            let restoredURL = restoreConfiguration ? fixture.config : target.appendingPathComponent("plugin.yaml")
            let restoredPath = try fixture.physicalPath(restoredURL)
            let restorationKey = restoreConfiguration ? "configuration" : "plugin.yaml"
            let original = try Data(contentsOf: restoredURL)
            let originalIdentity = try fixture.identity(restoredURL)
            let journalURL = target.deletingLastPathComponent().appendingPathComponent(HermesPluginStorageLocation.journalName)
            var restored: [URL] = []
            XCTAssertThrowsError(try LocalAgentHookMaintenance.removeAllManagedHooks(descriptors: [.hermes],
                configURLsBySource: ["hermes": fixture.config], hermesVolumeInspector: fixture.inspector,
                afterRollbackWrite: { url in
                    restored.append(url)
                    XCTAssertEqual(try fixture.physicalPath(url), restoredPath)
                    XCTAssertEqual(try Data(contentsOf: url), original)
                    XCTAssertNotEqual(try fixture.identity(url), originalIdentity)
                    // Simulate process loss after the first replacement has
                    // committed, before later restores or intent cancellation.
                    throw POSIXError(.EIO)
                },
                beforeWrite: { _, url, _ in
                    if try fixture.physicalPath(url) == failBefore { throw POSIXError(.EIO) }
                })) { error in
                    XCTAssertTrue((error as? LocalAgentHookMaintenanceError)?.requiresManualReview == true)
                }
            XCTAssertEqual(try restored.map { try fixture.physicalPath($0) }, [restoredPath])
            let journal = try JSONDecoder().decode(HermesPluginStorageMigration.Journal.self,
                from: Data(contentsOf: journalURL))
            XCTAssertTrue(journal.removing)
            XCTAssertFalse(journal.completed)
            let intent = try XCTUnwrap(journal.removalIntent)
            XCTAssertEqual(Set(intent.restorations.keys), [restorationKey])
            let durableRestoration = try XCTUnwrap(intent.restorations[restorationKey])
            let current = try XCTUnwrap(ManagedConfigFile.snapshotIfExists(at: restoredURL))
            XCTAssertTrue(durableRestoration.staged.matchesRenamed(current.readFingerprint),
                "The committed replacement inode must be recoverable from the durable journal alone")
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.appendingPathComponent(HermesNativePlugin.activationFileName)))
            let beforePreparation = try fixture.snapshot()
            let recovery = try HermesPluginStorageMigration.prepareRecovery(configURL: fixture.config,
                destination: fixture.destination, volumeInspector: fixture.inspector)
            XCTAssertEqual(try fixture.snapshot(), beforePreparation)
            XCTAssertEqual(try HermesPluginStorageMigration.commit(recovery), .removed)
            XCTAssertFalse(try HermesPluginConfigEditor.containsPluginID(Data(contentsOf: fixture.config)))
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: fixture.leaf))
            XCTAssertFalse(ManagedConfigFile.pathEntryExists(at: target.deletingLastPathComponent()))
        }
    }

    func testReplacingTheManagedLinkWithAnIdenticalTargetInvalidatesTheRuntimeFingerprint() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        let before = try XCTUnwrap(HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: fixture.config, volumeInspector: fixture.inspector))
        let target = try fixture.linkTarget()
        let replacement = fixture.profile.appendingPathComponent("replacement-link")
        try FileManager.default.createSymbolicLink(at: replacement, withDestinationURL: target)
        XCTAssertEqual(Darwin.rename(replacement.path, fixture.leaf.path), 0)
        let after = HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: fixture.config, volumeInspector: fixture.inspector)
        XCTAssertNotEqual(after, before, "Approval/recovery evidence must bind the discovery link as well as identical payload bytes")
    }

    func testUnavailableOrReplacedExternalVolumeWithdrawsCompatibilityWithoutWriting() throws {
        for missing in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            try fixture.move()
            XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
                configURL: fixture.config, volumeInspector: fixture.inspector))
            fixture.probe.unavailable = missing
            if !missing { fixture.probe.identifier = "replacement-volume" }
            let before = try fixture.snapshot()
            XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
                configURL: fixture.config, volumeInspector: fixture.inspector))
            XCTAssertThrowsError(try HermesPluginInstaller.install(configURL: fixture.config,
                port: LocalHooksInstaller.defaultPort, volumeInspector: fixture.inspector))
            XCTAssertEqual(try fixture.snapshot(), before)
        }
    }

    func testLosingOwnershipEnforcementWithdrawsAnOtherwiseUnchangedExternalInstallation() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        try fixture.prepareRuntime()
        let runtime = fixture.runtimeProbe()
        XCTAssertNotNil(runtime.approvalRuntime())
        let before = try fixture.snapshot()
        XCTAssertNotNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: fixture.config, volumeInspector: fixture.inspector))
        fixture.probe.enforcesOwnership = false
        XCTAssertNil(HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: fixture.config, volumeInspector: fixture.inspector))
        XCTAssertNil(runtime.approvalRuntime())
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testLegalSourceMarkerOrConfigurationReplacementKeepsNewRuntimeButRevokesOldApproval() async throws {
        for changedFile in ["__init__.py", HermesNativePlugin.activationFileName, "config.yaml"] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            try fixture.move()
            try fixture.prepareRuntime()
            let probe = fixture.runtimeProbe()
            let service = HermesNativeApprovalService(discover: { probe.approvalRuntime() }, compatible: { _ in true })
            let runtime = try XCTUnwrap(probe.approvalRuntime())
            let discovery = StorageApprovalRPC(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending()])
            let pending = try await service.pending(on: discovery, candidates: runtime.candidates, permit: HermesApprovalPermit())
            let oldRequest = try XCTUnwrap(pending.first)
            let target = try fixture.linkTarget()
            let file = changedFile == "config.yaml" ? fixture.config : target.appendingPathComponent(changedFile)
            try fixture.replace(Data(contentsOf: file), at: file)
            let newRuntime = try XCTUnwrap(probe.approvalRuntime(), "Replacement is still a complete legal installation")
            let newIdentity = try XCTUnwrap(newRuntime.candidates.first)
            let freshRequest = try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(), identity: newIdentity)
            XCTAssertEqual(oldRequest.id, freshRequest.id, "Native request tombstone identity must remain stable")
            XCTAssertNotEqual(oldRequest.revision, freshRequest.revision, changedFile)
            let decision = StorageApprovalRPC(responses: [])
            let result = await service.respond(to: oldRequest, choice: .once, on: decision, permit: HermesApprovalPermit())
            XCTAssertEqual(String(describing: result), "unavailable", changedFile)
            let methods = await decision.methods
            XCTAssertTrue(methods.isEmpty, "A stale request must fail before any RPC: \(changedFile)")
        }
    }

    func testFingerprintReplacementAfterApprovalPreflightCannotSendTheDecision() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        try fixture.prepareRuntime()
        let probe = fixture.runtimeProbe()
        let service = HermesNativeApprovalService(discover: { probe.approvalRuntime() }, compatible: { _ in true })
        let identity = try XCTUnwrap(probe.approvalRuntime()?.candidates.first)
        let request = try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(), identity: identity)
        let file = try fixture.linkTarget().appendingPathComponent(HermesNativePlugin.activationFileName)
        let replacement = try Data(contentsOf: file)
        let rpc = StorageApprovalRPC(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending()], afterResponse: { index in
            if index == 1 { try fixture.replace(replacement, at: file) }
        })
        let result = await service.respond(to: request, choice: .deny, on: rpc, permit: HermesApprovalPermit())
        XCTAssertEqual(String(describing: result), "unavailable")
        XCTAssertNotNil(probe.approvalRuntime(), "The new installation remains valid; only old authority expired")
        let methods = await rpc.methods
        XCTAssertEqual(methods, ["session.active_list", "approval.pending"])
    }

    func testRuntimeRecoveryDoesNotCommitRowsAcrossALegalFingerprintReplacement() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.move()
        try fixture.prepareRuntime()
        let file = try fixture.linkTarget().appendingPathComponent("__init__.py")
        let replacement = try Data(contentsOf: file)
        let probe = fixture.runtimeProbe(beforeResponse: { try fixture.replace(replacement, at: file) })
        let stale = await probe.sample()
        XCTAssertNil(stale)
        let fresh = await fixture.runtimeProbe().sample()
        XCTAssertEqual(fresh?.recoverySessions, [.init(sessionId: "stored-fixture", status: .waiting)])
    }

    private final class VolumeProbe: @unchecked Sendable {
        let mount: URL
        private let lock = NSLock()
        private struct State {
            var identifier = "test-volume"
            var enforcesOwnership = true
            var isLocal = true
            var unavailable = false
            var unavailableWhenMissing: URL?
        }
        private var state = State()
        var identifier: String {
            get { access { $0.identifier } }
            set { access { $0.identifier = newValue } }
        }
        var enforcesOwnership: Bool {
            get { access { $0.enforcesOwnership } }
            set { access { $0.enforcesOwnership = newValue } }
        }
        var isLocal: Bool {
            get { access { $0.isLocal } }
            set { access { $0.isLocal = newValue } }
        }
        var unavailable: Bool {
            get { access { $0.unavailable } }
            set { access { $0.unavailable = newValue } }
        }
        var unavailableWhenMissing: URL? {
            get { access { $0.unavailableWhenMissing } }
            set { access { $0.unavailableWhenMissing = newValue } }
        }

        init(mount: URL) { self.mount = mount }

        func inspect(_ url: URL) throws -> HermesPluginStorageVolume {
            try access {
                if $0.unavailable { throw POSIXError(.ENOENT) }
                if let expected = $0.unavailableWhenMissing, !ManagedConfigFile.pathEntryExists(at: expected) {
                    throw POSIXError(.ENOENT)
                }
                return HermesPluginStorageVolume(identifier: $0.identifier, mountURL: mount,
                    enforcesOwnership: $0.enforcesOwnership, isLocal: $0.isLocal)
            }
        }

        private func access<T>(_ body: (inout State) throws -> T) rethrows -> T {
            lock.lock()
            defer { lock.unlock() }
            return try body(&state)
        }
    }

    private final class Fixture: @unchecked Sendable {
        let root: URL
        let home: URL
        let profile: URL
        let config: URL
        let volume: URL
        let destination: URL
        let leaf: URL
        let probe: VolumeProbe
        var inspector: HermesPluginStorageVolumeInspector { { [probe] in try probe.inspect($0) } }

        init(configuration: String = "# preserve\nplugins: {enabled: [dev-island], disabled: []}\n",
             temporaryRoot: URL = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()) throws {
            root = temporaryRoot.appendingPathComponent("hermes-external-storage-\(UUID())")
            home = root.appendingPathComponent("isolated-home")
            profile = home.appendingPathComponent(".hermes")
            config = profile.appendingPathComponent("config.yaml")
            volume = root.appendingPathComponent("external-volume")
            destination = volume.appendingPathComponent("plugin storage")
            leaf = profile.appendingPathComponent("plugins/dev-island")
            probe = VolumeProbe(mount: volume)
            for directory in [profile, destination] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            try HermesPluginInstaller.install(configURL: config, port: LocalHooksInstaller.defaultPort)
            try write(Data(configuration.utf8), to: config)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func prepare() throws -> HermesPluginStorageMigration.Plan {
            try HermesPluginStorageMigration.prepare(configURL: config, destination: destination,
                volumeInspector: inspector)
        }

        func move() throws {
            _ = try HermesPluginStorageMigration.commit(prepare())
        }

        func prepareRuntime() throws {
            let runtime = profile.appendingPathComponent("runtime")
            try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let ledger: [[String: Any]] = [["pid": 77, "create_time": 100.0, "host": "127.0.0.1",
                "port": 3333, "purpose": "serve", "registered_at": 2, "profile": "default"]]
            let leases: [String: Any] = ["entries": [["lease_id": "lease-fixture", "session_id": "stored-fixture",
                "surface": "desktop", "pid": 77, "process_start_time": 100.0, "track_liveness": true,
                "metadata": ["live_session_id": "runtime-fixture"]]]]
            try write(JSONSerialization.data(withJSONObject: ledger), to: profile.appendingPathComponent("spawn-ledger.json"))
            try write(JSONSerialization.data(withJSONObject: leases), to: runtime.appendingPathComponent("active_sessions.json"))
        }

        func runtimeProbe(beforeResponse: @escaping @Sendable () throws -> Void = {}) -> HermesDesktopRuntimeProbe {
            HermesDesktopRuntimeProbe(homeDirectory: home,
                inspectProcess: { _ in .init(uid: geteuid(), startedAt: 100, isHermesDesktopBackend: true) },
                fetchRuntime: { _ in
                    try beforeResponse()
                    return [.init(id: "runtime-fixture", sessionKey: "stored-fixture", status: .waiting)]
                }, hookReconciliationCompatible: { _ in true }, volumeInspector: inspector)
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

        func linkTarget() throws -> URL {
            let path = try FileManager.default.destinationOfSymbolicLink(atPath: leaf.path)
            return path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : leaf.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
        }

        func identity(_ file: URL) throws -> String {
            var info = stat()
            guard lstat(file.path, &info) == 0 else { throw POSIXError(.ENOENT) }
            return "\(info.st_dev):\(info.st_ino):\(info.st_mode)"
        }

        func physicalPath(_ file: URL) throws -> String {
            guard let path = Darwin.realpath(file.path, nil) else { throw POSIXError(.ENOENT) }
            defer { free(path) }
            return String(cString: path)
        }

        func assertCurrentPayload(at target: URL, file: StaticString = #filePath, line: UInt = #line) throws {
            for (name, bytes) in HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort) {
                let url = target.appendingPathComponent(name)
                XCTAssertEqual(try Data(contentsOf: url), bytes, name, file: file, line: line)
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600, name, file: file, line: line)
            }
        }

        /// Capture entries without following links; reads/atime are not mutations.
        func snapshot() throws -> [String: String] {
            var result: [String: String] = [:]
            func visit(_ url: URL) throws {
                var info = stat()
                guard lstat(url.path, &info) == 0 else { throw POSIXError(.ENOENT) }
                let relative = String(url.path.dropFirst(root.path.count))
                var value = "\(info.st_dev):\(info.st_ino):\(info.st_mode):\(info.st_uid):\(info.st_nlink):\(info.st_size)"
                    + ":\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    result[relative] = value
                    for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                        try visit(child)
                    }
                case S_IFLNK:
                    value += ":" + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
                    result[relative] = value
                case S_IFREG:
                    result[relative] = value + ":" + (try Data(contentsOf: url)).base64EncodedString()
                default:
                    result[relative] = value
                }
            }
            try visit(root)
            return result
        }
    }

    private actor StorageApprovalRPC: HermesNativeApprovalRPCConnection {
        let responses: [Data]
        let afterResponse: (@Sendable (Int) throws -> Void)?
        private(set) var methods: [String] = []

        init(responses: [Data], afterResponse: (@Sendable (Int) throws -> Void)? = nil) {
            self.responses = responses
            self.afterResponse = afterResponse
        }

        func exchange(method: String, params: Data, permit: HermesApprovalPermit,
                      decision: (id: String, attempt: HermesNativeApprovalTransport.Attempt)?,
                      validate: @Sendable () throws -> Void) async throws -> Data {
            try validate()
            if let decision {
                try permit.enqueueOnce(requestID: decision.id) { decision.attempt.mark() }
            } else { try permit.check() }
            let index = methods.count
            methods.append(method)
            guard index < responses.count else { throw HermesNativeApprovalFailure.unavailable }
            try afterResponse?(index)
            return responses[index]
        }
    }
}
