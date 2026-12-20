import CryptoKit
import Foundation

/// Discovery relocation is independent of enable, consent and Gateway restart.
/// After source retirement begins, recovery finishes the approved move.
public enum OpenClawPluginStorageMigration {
    public enum Status: Equatable, Sendable { case local, profileOnExternalDisk, external, unavailable, recoveryRequired }
    public enum Result: String, Codable, Equatable, Sendable { case moved, restoredLocal, removed }
    enum Phase: String, Codable, CaseIterable, Sendable {
        case staged, sourceRetirementStarted, sourceRetired, pathsCommitted, cleanupStarted
    }
    public final class Plan: @unchecked Sendable {
        let configURL: URL
        let destination: URL
        let pluginURL: URL
        let volume: ManagedPluginStorageVolume
        let volumeInspector: ManagedPluginVolumeInspector
        let selected: ManagedPluginStorageIdentity
        let configuration: ManagedConfigFile.Snapshot
        let source: OpenClawPluginStorageLocation?
        let updatedConfiguration: Data?
        let paths: OpenClawPluginPathEditor.Paths?
        let recoveryControl: ManagedConfigFile.ReadFingerprint?
        let recoveryBase: ManagedPluginStorageIdentity?
        private let lock = NSLock()
        private var consumed = false
        init(configURL: URL, destination: URL, volume: ManagedPluginStorageVolume,
             inspector: @escaping ManagedPluginVolumeInspector, selected: ManagedPluginStorageIdentity,
             configuration: ManagedConfigFile.Snapshot, source: OpenClawPluginStorageLocation? = nil,
             updatedConfiguration: Data? = nil, paths: OpenClawPluginPathEditor.Paths? = nil,
             recoveryControl: ManagedConfigFile.ReadFingerprint? = nil, recoveryBase: ManagedPluginStorageIdentity? = nil) {
            self.configURL = configURL; self.destination = destination; self.volume = volume
            volumeInspector = inspector; self.selected = selected; self.configuration = configuration; self.source = source
            self.updatedConfiguration = updatedConfiguration; self.paths = paths
            self.recoveryControl = recoveryControl; self.recoveryBase = recoveryBase
            pluginURL = destination.appendingPathComponent(OpenClawPluginStorageLocation.baseName(
                profile: OpenClawPluginStorageLocation.profileURL(configURL)), isDirectory: true)
                .appendingPathComponent("hooks/dev-island", isDirectory: true)
        }
        func consume() throws {
            lock.lock(); defer { lock.unlock() }
            guard !consumed else { throw OpenClawPluginStorageError.configurationChanged }
            consumed = true
        }
    }
    struct ArchivedFile: Codable, Sendable {
        let name: String
        let original: ManagedConfigFile.ReadFingerprint
        let archive: ManagedConfigFile.ReadFingerprint
    }
    struct Journal: Codable, Sendable {
        let schema: Int
        var binding: OpenClawPluginStorageBinding
        let source: ManagedPluginStorageIdentity
        let archiveDirectory: ManagedPluginStorageIdentity
        let files: [ArchivedFile]
        var payloadFiles: [String: ManagedConfigFile.ReadFingerprint]
        var recordFingerprint: ManagedConfigFile.ReadFingerprint
        let originalConfiguration: ManagedConfigFile.ReadFingerprint
        let updatedConfigurationDigest: Data
        let configurationPermissions: Int
        var configuration: ManagedConfigFile.ReadFingerprint
        var phase: Phase
        var completed: Bool
        var removing: Bool = false
        var removalIntent: OpenClawPluginStorageRemoval.Intent? = nil
        var updating: Bool = false
        var updateIntent: OpenClawPluginStorageUpdate.Intent? = nil
    }
    static let maximumJournalBytes = 128 * 1_024

    public static func inspect(configURL: URL? = nil) -> Status {
        inspect(configURL: configURL ?? LocalAgentDescriptor.openClaw.configURL, volumeInspector: ManagedPluginStorageVolume.live)
    }
    static func inspect(configURL: URL, volumeInspector: @escaping ManagedPluginVolumeInspector) -> Status {
        do {
            let location = try OpenClawPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
            if location.isExternal { return .external }
            // This describes the profile's physical disk, not a managed relocation binding.
            if let volume = try? volumeInspector(location.profile), volume.isLocal, volume.isExternal,
               location.profile == volume.mountURL || location.profile.path.hasPrefix(volume.mountURL.path + "/") {
                return .profileOnExternalDisk
            }
            return .local
        }
        catch OpenClawPluginStorageError.recoveryRequired { return .recoveryRequired }
        catch { return .unavailable }
    }
    public static func prepare(configURL: URL? = nil, destination: URL) throws -> Plan {
        try prepare(configURL: configURL ?? LocalAgentDescriptor.openClaw.configURL, destination: destination,
            volumeInspector: ManagedPluginStorageVolume.live)
    }
    static func prepare(configURL: URL, destination: URL, volumeInspector: @escaping ManagedPluginVolumeInspector) throws -> Plan {
        let destination = destination.standardizedFileURL
        let volume = try volumeInspector(destination)
        try volume.requireUsable(for: destination)
        let selected = try ManagedPluginDirectory(destination)
        let baseName = OpenClawPluginStorageLocation.baseName(profile: OpenClawPluginStorageLocation.profileURL(configURL))
        let scannerPath = selected.physicalPath + "/" + baseName + "/hooks"
        let source = try OpenClawPluginStorageLocation.localForMove(configURL: configURL, scannerPath: scannerPath, volumeInspector: volumeInspector)
        guard let configuration = source.configuration else { throw OpenClawPluginStorageError.unsupportedInstallation }
        guard !ManagedConfigFile.pathEntryExists(at: selected.url.appendingPathComponent(baseName)) else {
            throw OpenClawPluginStorageError.destinationInUse
        }
        guard try OpenClawPluginStorageCleanup.read(parent: selected, configURL: configURL, volume: volume) == nil else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        let (updated, paths) = try OpenClawPluginPathEditor.prepareMove(from: configuration.data, configURL: configURL,
            source: source.payload.url, nativePath: scannerPath + "/dev-island", scannerParent: scannerPath)
        try source.validateReady()
        return Plan(configURL: configURL, destination: destination, volume: volume, inspector: volumeInspector,
            selected: selected.identity, configuration: configuration, source: source, updatedConfiguration: updated, paths: paths)
    }
    public static func prepareRecovery(configURL: URL? = nil, destination: URL) throws -> Plan {
        try prepareRecovery(configURL: configURL ?? LocalAgentDescriptor.openClaw.configURL, destination: destination,
            volumeInspector: ManagedPluginStorageVolume.live)
    }
    static func prepareRecovery(configURL: URL, destination: URL, volumeInspector: @escaping ManagedPluginVolumeInspector) throws -> Plan {
        let destination = destination.standardizedFileURL
        let volume = try volumeInspector(destination)
        try volume.requireUsable(for: destination)
        let selected = try ManagedPluginDirectory(destination)
        guard let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL) else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        if let (cleanup, snapshot) = try OpenClawPluginStorageCleanup.read(parent: selected, configURL: configURL, volume: volume) {
            return Plan(configURL: configURL, destination: destination, volume: volume, inspector: volumeInspector,
                selected: selected.identity, configuration: configuration, recoveryControl: snapshot.readFingerprint, recoveryBase: cleanup.base)
        }
        let base = try selected.child(OpenClawPluginStorageLocation.baseName(profile: OpenClawPluginStorageLocation.profileURL(configURL)))
        let (journal, snapshot) = try readJournal(base)
        try validate(journal, base: base, configURL: configURL, volume: volume)
        guard !journal.completed else { throw OpenClawPluginStorageError.unsupportedInstallation }
        return Plan(configURL: configURL, destination: destination, volume: volume, inspector: volumeInspector,
            selected: selected.identity, configuration: configuration, recoveryControl: snapshot.readFingerprint, recoveryBase: base.identity)
    }
    public static func commit(_ plan: Plan) throws -> Result { try commit(plan, beforePhase: nil) }
    static func commit(_ plan: Plan, beforePhase: ((Phase) throws -> Void)?) throws -> Result {
        try plan.consume()
        try validatePlan(plan)
        let parent = try ManagedPluginDirectory(plan.destination)
        if let expected = plan.recoveryControl {
            if let (cleanup, snapshot) = try OpenClawPluginStorageCleanup.read(parent: parent, configURL: plan.configURL, volume: plan.volume) {
                guard snapshot.readFingerprint == expected, cleanup.base == plan.recoveryBase else { throw OpenClawPluginStorageError.configurationChanged }
                try OpenClawPluginStorageCleanup.finish(cleanup, snapshot: snapshot, parent: parent,
                    configURL: plan.configURL, volumeInspector: plan.volumeInspector)
                return cleanup.result
            }
            let base = try parent.child(OpenClawPluginStorageLocation.baseName(profile: OpenClawPluginStorageLocation.profileURL(plan.configURL)))
            var (journal, snapshot) = try readJournal(base)
            guard base.identity == plan.recoveryBase, snapshot.readFingerprint == expected else { throw OpenClawPluginStorageError.configurationChanged }
            try validate(journal, base: base, configURL: plan.configURL, volume: plan.volume)
            if journal.updating {
                try OpenClawPluginStorageUpdate.finish(journal, snapshot: snapshot, base: base,
                    configURL: plan.configURL, volumeInspector: plan.volumeInspector)
                return .moved
            }
            if journal.removing {
                try OpenClawPluginStorageRemoval.finish(journal, snapshot: snapshot, base: base,
                    configURL: plan.configURL, volumeInspector: plan.volumeInspector)
                return .removed
            }
            if journal.phase == .staged {
                let source = try ManagedPluginDirectory(URL(fileURLWithPath: journal.binding.paths.originalNativePlugin, isDirectory: true), privateDirectory: true)
                guard source.identity == journal.source else { throw OpenClawPluginStorageError.configurationChanged }
                for file in journal.files {
                    guard try source.snapshot(file.name)?.readFingerprint == file.original else { throw OpenClawPluginStorageError.configurationChanged }
                }
                try clearStaging(journal, snapshot: snapshot, base: base, configURL: plan.configURL, inspector: plan.volumeInspector)
                return .restoredLocal
            }
            try finishMove(&journal, snapshot: &snapshot, base: base, configURL: plan.configURL,
                inspector: plan.volumeInspector, hook: beforePhase)
            return .moved
        }
        guard let source = plan.source, let updated = plan.updatedConfiguration, let paths = plan.paths else {
            throw OpenClawPluginStorageError.unsupportedInstallation
        }
        try source.validateReady()
        let base = try parent.child(OpenClawPluginStorageLocation.baseName(profile: source.profile), create: true)
        let archive = try base.child("archive", create: true)
        let scanner = try base.child("hooks", create: true)
        let payload = try scanner.child("dev-island", create: true)
        var files: [ArchivedFile] = []
        for name in source.files.keys.sorted() {
            let old = source.files[name]!
            let saved = try archive.write(old.data, name: name)
            files.append(ArchivedFile(name: name, original: old.readFingerprint, archive: saved.readFingerprint))
        }
        var payloadFiles: [String: ManagedConfigFile.ReadFingerprint] = [:]
        for (name, bytes) in OpenClawPluginStorageLocation.rendered() {
            payloadFiles[name] = try payload.write(bytes, name: name).readFingerprint
        }
        let binding = OpenClawPluginStorageBinding(schema: 1, connector: "openclaw", profile: source.profile.path,
            profileKey: source.profileKey, volume: plan.volume, base: base.identity, scanner: scanner.identity,
            payload: payload.identity, generation: UUID(), buildIdentifier: OpenClawHookPack.currentBuildIdentifier, paths: paths)
        let record = try base.write(OpenClawPluginStorageLocation.encoded(binding), name: OpenClawPluginStorageLocation.recordName,
            maximum: OpenClawPluginStorageLocation.maximumRecordBytes)
        var journal = Journal(schema: 1, binding: binding, source: source.payload.identity, archiveDirectory: archive.identity,
            files: files, payloadFiles: payloadFiles, recordFingerprint: record.readFingerprint,
            originalConfiguration: plan.configuration.readFingerprint, updatedConfigurationDigest: Data(SHA256.hash(data: updated)),
            configurationPermissions: plan.configuration.permissions, configuration: plan.configuration.readFingerprint,
            phase: .staged, completed: false)
        var snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName, maximum: maximumJournalBytes)
        do {
            try phase(.staged, journal: &journal, snapshot: &snapshot, base: base, configURL: plan.configURL,
                inspector: plan.volumeInspector, hook: beforePhase)
            try source.validateReady()
            try phase(.sourceRetirementStarted, journal: &journal, snapshot: &snapshot, base: base, configURL: plan.configURL,
                inspector: plan.volumeInspector, hook: beforePhase)
            try finishMove(&journal, snapshot: &snapshot, base: base, configURL: plan.configURL, inspector: plan.volumeInspector, hook: beforePhase)
            return .moved
        } catch {
            if journal.phase == .staged {
                do {
                    try source.validateReady()
                    try clearStaging(journal, snapshot: snapshot, base: base, configURL: plan.configURL, inspector: plan.volumeInspector)
                } catch { throw OpenClawPluginStorageError.recoveryRequired }
            } else { throw OpenClawPluginStorageError.recoveryRequired }
            throw error
        }
    }

    static func readJournal(_ base: ManagedPluginDirectory) throws -> (Journal, ManagedConfigFile.Snapshot) {
        guard let snapshot = try base.snapshot(OpenClawPluginStorageLocation.journalName, maximum: maximumJournalBytes),
              snapshot.permissions == 0o600, (try? HookPackConfigEditor.strictJSONObject(snapshot.data)) != nil,
              let journal = try? JSONDecoder().decode(Journal.self, from: snapshot.data), journal.schema == 1,
              Set(journal.files.map(\.name)) == Set(OpenClawPluginStorageLocation.fileNames),
              journal.files.count == OpenClawPluginStorageLocation.fileNames.count,
              Set(journal.payloadFiles.keys) == Set(OpenClawPluginStorageLocation.fileNames) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        return (journal, snapshot)
    }
    static func matchesCompleted(_ snapshot: ManagedConfigFile.Snapshot, binding: OpenClawPluginStorageBinding,
                                 record: ManagedConfigFile.ReadFingerprint) -> Bool {
        guard snapshot.permissions == 0o600, (try? HookPackConfigEditor.strictJSONObject(snapshot.data)) != nil,
              let journal = try? JSONDecoder().decode(Journal.self, from: snapshot.data) else { return false }
        return journal.schema == 1 && journal.completed && !journal.removing && !journal.updating && journal.binding == binding
            && journal.recordFingerprint == record
    }
    static func validate(_ journal: Journal, base: ManagedPluginDirectory, configURL: URL, volume: ManagedPluginStorageVolume) throws {
        let profile = OpenClawPluginStorageLocation.profileURL(configURL)
        guard journal.binding.schema == 1, journal.binding.connector == "openclaw", journal.binding.profile == profile.path,
              journal.binding.profileKey == OpenClawPluginStorageLocation.profileKey(for: profile),
              journal.binding.base == base.identity, journal.binding.volume == volume,
              base.url.lastPathComponent == OpenClawPluginStorageLocation.baseName(profile: profile),
              journal.binding.paths.originalNativePlugin == profile.appendingPathComponent("hooks/dev-island", isDirectory: true).path,
              journal.binding.paths.scannerParent == base.physicalPath + "/hooks",
              journal.binding.paths.nativePlugin == base.physicalPath + "/hooks/dev-island" else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        if let record = try base.snapshot(OpenClawPluginStorageLocation.recordName, maximum: OpenClawPluginStorageLocation.maximumRecordBytes) {
            guard record.permissions == 0o600,
                  let binding = try? JSONDecoder().decode(OpenClawPluginStorageBinding.self, from: record.data) else {
                throw OpenClawPluginStorageError.configurationChanged
            }
            if journal.updating, let intent = journal.updateIntent,
               intent.restorations["location.json"]?.staged.matchesRenamed(record.readFingerprint) == true {
                guard binding == intent.binding else { throw OpenClawPluginStorageError.configurationChanged }
            } else {
                guard record.readFingerprint == journal.recordFingerprint, binding == journal.binding else {
                    throw OpenClawPluginStorageError.configurationChanged
                }
            }
        } else {
            guard (journal.removing || journal.phase == .staged), try base.names() == [OpenClawPluginStorageLocation.journalName] else {
                throw OpenClawPluginStorageError.configurationChanged
            }
        }
        if journal.updating {
            try OpenClawPluginStorageUpdate.validateConfiguration(journal, configURL: configURL)
        } else if journal.removing {
            try OpenClawPluginStorageRemoval.validateConfiguration(journal, configURL: configURL)
        } else {
            guard let config = try ManagedConfigFile.snapshotIfExists(at: configURL),
                  config.readFingerprint == journal.configuration || (config.permissions == journal.configurationPermissions
                    && Data(SHA256.hash(data: config.data)) == journal.updatedConfigurationDigest) else {
                throw OpenClawPluginStorageError.configurationChanged
            }
        }
    }
    private static func validatePlan(_ plan: Plan) throws {
        let volume = try plan.volumeInspector(plan.destination)
        try volume.requireUsable(for: plan.destination)
        guard volume == plan.volume, try ManagedPluginDirectory(plan.destination).identity == plan.selected,
              try ManagedConfigFile.snapshotIfExists(at: plan.configURL)?.readFingerprint == plan.configuration.readFingerprint else {
            throw OpenClawPluginStorageError.configurationChanged
        }
    }
    static func requireControl(_ journal: Journal, snapshot: ManagedConfigFile.Snapshot, base: ManagedPluginDirectory,
                               configURL: URL, inspector: ManagedPluginVolumeInspector) throws {
        let volume = try inspector(base.url)
        try volume.requireUsable(for: base.url)
        try validate(journal, base: base, configURL: configURL, volume: volume)
        try ManagedPluginStorageFiles.requireControl(in: base, name: OpenClawPluginStorageLocation.journalName,
            expected: snapshot.readFingerprint, maximumBytes: maximumJournalBytes)
    }
    private static func phase(_ phase: Phase, journal: inout Journal, snapshot: inout ManagedConfigFile.Snapshot,
                              base: ManagedPluginDirectory, configURL: URL, inspector: ManagedPluginVolumeInspector,
                              hook: ((Phase) throws -> Void)?) throws {
        try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector)
        journal.phase = phase
        snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: maximumJournalBytes)
        try hook?(phase)
        try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector)
        try requirePayload(journal, base: base)
    }
    private static func finishMove(_ journal: inout Journal, snapshot: inout ManagedConfigFile.Snapshot,
                                   base: ManagedPluginDirectory, configURL: URL, inspector: @escaping ManagedPluginVolumeInspector,
                                   hook: ((Phase) throws -> Void)?) throws {
        try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector)
        try requirePayload(journal, base: base)
        let source = try ManagedPluginDirectory(URL(fileURLWithPath: journal.binding.paths.originalNativePlugin, isDirectory: true), privateDirectory: true)
        guard source.identity == journal.source,
              Set(try source.names()).isSubset(of: Set(OpenClawPluginStorageLocation.fileNames + ["runtime"])) else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        // Stop both discovery paths and the shared sender before config points
        // to the new tree. Runtime/socket nodes are never read or removed here.
        let retirement = ["observer.mjs", "HOOK.md", "index.js"]
            + OpenClawPluginStorageLocation.fileNames.filter { !["observer.mjs", "HOOK.md", "index.js"].contains($0) }
        for name in retirement {
            try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector)
            if let current = try source.snapshot(name) {
                guard current.readFingerprint == journal.files.first(where: { $0.name == name })?.original else {
                    throw OpenClawPluginStorageError.configurationChanged
                }
                try source.remove(name, expecting: current)
            }
        }
        try phase(.sourceRetired, journal: &journal, snapshot: &snapshot, base: base, configURL: configURL, inspector: inspector, hook: hook)
        guard try source.names().allSatisfy({ $0 == "runtime" }),
              let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL) else { throw OpenClawPluginStorageError.configurationChanged }
        if Data(SHA256.hash(data: configuration.data)) != journal.updatedConfigurationDigest {
            guard configuration.readFingerprint == journal.originalConfiguration else { throw OpenClawPluginStorageError.configurationChanged }
            let updated = try OpenClawPluginPathEditor.prepareResume(from: configuration.data, configURL: configURL, paths: journal.binding.paths)
            guard Data(SHA256.hash(data: updated)) == journal.updatedConfigurationDigest else { throw OpenClawPluginStorageError.configurationChanged }
            let committed = try ManagedConfigFile.replace(updated, at: configURL, expecting: .snapshot(configuration), permissions: configuration.permissions)
            journal.configuration = committed.readFingerprint
        } else { journal.configuration = configuration.readFingerprint }
        snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: maximumJournalBytes)
        try phase(.pathsCommitted, journal: &journal, snapshot: &snapshot, base: base, configURL: configURL, inspector: inspector, hook: hook)
        try phase(.cleanupStarted, journal: &journal, snapshot: &snapshot, base: base, configURL: configURL, inspector: inspector, hook: hook)
        try requirePayload(journal, base: base)
        guard try source.names().allSatisfy({ $0 == "runtime" }) else { throw OpenClawPluginStorageError.configurationChanged }
        journal.completed = true
        snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: maximumJournalBytes)
        try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector)
        _ = try OpenClawPluginStorageLocation.resolve(configURL: configURL, volumeInspector: inspector)
    }
    static func requirePayload(_ journal: Journal, base: ManagedPluginDirectory) throws {
        let scanner = try base.child("hooks"), payload = try scanner.child("dev-island")
        guard scanner.identity == journal.binding.scanner, payload.identity == journal.binding.payload,
              try scanner.names() == ["dev-island"], try payload.names() == journal.payloadFiles.keys.sorted(),
              try base.snapshot(OpenClawPluginStorageLocation.recordName,
                maximum: OpenClawPluginStorageLocation.maximumRecordBytes)?.readFingerprint == journal.recordFingerprint else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        for (name, expected) in journal.payloadFiles {
            guard try payload.snapshot(name)?.readFingerprint == expected else { throw OpenClawPluginStorageError.configurationChanged }
        }
        try requireArchive(journal, base: base)
    }
    static func requireArchive(_ journal: Journal, base: ManagedPluginDirectory) throws {
        let archive = try base.child("archive")
        guard archive.identity == journal.archiveDirectory, try archive.names() == journal.files.map(\.name).sorted() else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        for file in journal.files {
            guard try archive.snapshot(file.name)?.readFingerprint == file.archive else { throw OpenClawPluginStorageError.configurationChanged }
        }
    }
    static func clearStaging(_ journal: Journal, snapshot: ManagedConfigFile.Snapshot, base: ManagedPluginDirectory,
                             configURL: URL, inspector: ManagedPluginVolumeInspector) throws {
        try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector)
        try OpenClawPluginStorageRemoval.clearExternalFiles(journal, payloadFiles: journal.payloadFiles,
            base: base, validate: { try requireControl(journal, snapshot: snapshot, base: base, configURL: configURL, inspector: inspector) })
        try OpenClawPluginStorageCleanup.finalize(journal: journal, snapshot: snapshot, base: base,
            configURL: configURL, volumeInspector: inspector, result: .restoredLocal)
    }
}
