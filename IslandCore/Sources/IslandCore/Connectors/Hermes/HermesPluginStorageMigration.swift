import CryptoKit
import Darwin
import Foundation

/// Explicit file relocation. No method enables a plugin or launches Hermes.
public enum HermesPluginStorageMigration {
    public enum Status: Equatable, Sendable { case local, external, unavailable, recoveryRequired }
    public enum Result: String, Equatable, Codable, Sendable { case moved, recovered, removed }
    enum Phase: String, Codable, CaseIterable, Sendable {
        case staged, markerRetired, sourceRenamed, linkCommitted, cleanupStarted
    }

    /// Immutable prepared snapshots cross the worker boundary. Commit is one-shot.
    public final class Plan: @unchecked Sendable {
        let configURL: URL
        let pluginURL: URL
        let destination: URL
        let volume: HermesPluginStorageVolume
        let volumeInspector: HermesPluginStorageVolumeInspector
        let source: HermesPluginStorageDirectory?
        let files: [String: ManagedConfigFile.Snapshot]
        let config: ManagedConfigFile.ReadFingerprint?
        let recovering: Bool
        let cleanup: HermesPluginStorageCleanup.Record?
        let destinationIdentity: HermesPluginStorageIdentity
        let recoveryControl: ManagedConfigFile.ReadFingerprint?
        let recoveryBase: HermesPluginStorageIdentity?
        private let lock = NSLock()
        private var consumed = false
        init(configURL: URL, destination: URL, volume: HermesPluginStorageVolume,
             volumeInspector: @escaping HermesPluginStorageVolumeInspector,
             source: HermesPluginStorageDirectory?, files: [String: ManagedConfigFile.Snapshot],
             config: ManagedConfigFile.ReadFingerprint?, recovering: Bool, destinationIdentity: HermesPluginStorageIdentity,
             cleanup: HermesPluginStorageCleanup.Record? = nil, recoveryControl: ManagedConfigFile.ReadFingerprint? = nil,
             recoveryBase: HermesPluginStorageIdentity? = nil) {
            self.configURL = configURL; self.destination = destination; self.volume = volume
            self.volumeInspector = volumeInspector; self.source = source; self.files = files
            self.config = config; self.recovering = recovering; self.cleanup = cleanup
            self.destinationIdentity = destinationIdentity; self.recoveryControl = recoveryControl; self.recoveryBase = recoveryBase
            pluginURL = destination.appendingPathComponent(HermesPluginStorageLocation.baseName(
                profile: HermesPluginStorageLocation.profileURL(configURL)), isDirectory: true)
                .appendingPathComponent("dev-island", isDirectory: true)
        }
        func consume() throws {
            lock.lock(); defer { lock.unlock() }
            guard !consumed else { throw HermesPluginStorageError.configurationChanged }
            consumed = true
        }
    }

    public static func inspect(configURL: URL? = nil) -> Status {
        inspect(configURL: configURL ?? LocalAgentDescriptor.hermes.configURL,
            volumeInspector: HermesPluginStorageVolume.live)
    }
    static func inspect(configURL: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector) -> Status {
        do {
            let location = try HermesPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
            return location.isExternal ? .external : .local
        } catch HermesPluginStorageError.recoveryRequired { return .recoveryRequired }
        catch { return .unavailable }
    }

    public static func prepare(configURL: URL? = nil, destination: URL) throws -> Plan {
        try prepare(configURL: configURL ?? LocalAgentDescriptor.hermes.configURL, destination: destination,
            volumeInspector: HermesPluginStorageVolume.live)
    }
    static func prepare(configURL: URL, destination: URL,
                        volumeInspector: @escaping HermesPluginStorageVolumeInspector) throws -> Plan {
        let destination = destination.standardizedFileURL
        let volume = try volumeInspector(destination)
        try volume.requireUsable(for: destination)
        let selected = try HermesPluginStorageDirectory(destination)
        if try HermesPluginStorageCleanup.read(parent: selected, configURL: configURL, volume: volume) != nil {
            throw HermesPluginStorageError.recoveryRequired
        }
        let location = try HermesPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
        guard !location.isExternal, let source = location.directory else { throw HermesPluginStorageError.unsupportedInstallation }
        let target = destination.appendingPathComponent(HermesPluginStorageLocation.baseName(profile: location.profile))
        guard !ManagedConfigFile.pathEntryExists(at: target) else { throw HermesPluginStorageError.destinationInUse }
        let config = try ManagedConfigFile.snapshotIfExists(at: configURL)
        if let config {
            try HermesPluginConfigEditor.validate(config.data)
            guard try YamlHookConfigEditor.preparedUninstall(from: config.data, at: configURL,
                marker: HermesPluginInstaller.legacyMarker) == nil else { throw HermesPluginStorageError.unsupportedInstallation }
        }
        let files = try capturedFiles(source)
        guard exactReviewedPayload(files) else { throw HermesPluginStorageError.unsupportedInstallation }
        let plan = Plan(configURL: configURL, destination: destination, volume: volume, volumeInspector: volumeInspector,
            source: source, files: files, config: config?.readFingerprint, recovering: false, destinationIdentity: selected.identity)
        try validatePrepared(plan)
        return plan
    }

    public static func prepareRecovery(configURL: URL? = nil, destination: URL) throws -> Plan {
        try prepareRecovery(configURL: configURL ?? LocalAgentDescriptor.hermes.configURL, destination: destination,
            volumeInspector: HermesPluginStorageVolume.live)
    }
    static func prepareRecovery(configURL: URL, destination: URL,
                                volumeInspector: @escaping HermesPluginStorageVolumeInspector) throws -> Plan {
        let destination = destination.standardizedFileURL
        let volume = try volumeInspector(destination)
        try volume.requireUsable(for: destination)
        let parent = try HermesPluginStorageDirectory(destination)
        if let (cleanup, control) = try HermesPluginStorageCleanup.read(parent: parent, configURL: configURL, volume: volume) {
            return Plan(configURL: configURL, destination: destination, volume: volume, volumeInspector: volumeInspector,
                source: nil, files: [:], config: cleanup.configuration, recovering: true, destinationIdentity: parent.identity,
                cleanup: cleanup, recoveryControl: control.readFingerprint, recoveryBase: cleanup.base)
        }
        let base = try parent.child(HermesPluginStorageLocation.baseName(profile: HermesPluginStorageLocation.profileURL(configURL)))
        let (journal, control) = try readJournal(base)
        try validateJournal(journal, base: base, configURL: configURL, volume: volume)
        guard !journal.completed else { throw HermesPluginStorageError.unsupportedInstallation }
        if !journal.removing && !journal.rollbackRestored { _ = try readArchive(journal, base: base) }
        return Plan(configURL: configURL, destination: destination, volume: volume, volumeInspector: volumeInspector,
            source: nil, files: [:], config: try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint,
            recovering: true, destinationIdentity: parent.identity,
            recoveryControl: control.readFingerprint, recoveryBase: base.identity)
    }

    public static func commit(_ plan: Plan) throws -> Result { try commit(plan, beforePhase: nil) }

    static func commit(_ plan: Plan, beforePhase: ((Phase) throws -> Void)?) throws -> Result {
        try plan.consume()
        try validateVolumeAndConfig(plan)
        if let cleanup = plan.cleanup {
            let parent = try HermesPluginStorageDirectory(plan.destination)
            guard let (_, snapshot) = try HermesPluginStorageCleanup.read(parent: parent, configURL: plan.configURL, volume: plan.volume),
                  snapshot.readFingerprint == plan.recoveryControl else {
                throw HermesPluginStorageError.recoveryRequired
            }
            try HermesPluginStorageCleanup.finish(cleanup, snapshot: snapshot, parent: parent,
                configURL: plan.configURL, volumeInspector: plan.volumeInspector)
            return cleanup.result
        }
        if plan.recovering {
            let base = try HermesPluginStorageDirectory(plan.pluginURL.deletingLastPathComponent(), privateDirectory: true)
            let (journal, control) = try readJournal(base)
            guard base.identity == plan.recoveryBase, control.readFingerprint == plan.recoveryControl else {
                throw HermesPluginStorageError.configurationChanged
            }
            let removing = journal.removing
            try recoverPrepared(plan, control: control.readFingerprint, baseIdentity: base.identity)
            return removing ? .removed : .recovered
        }
        try validatePrepared(plan)
        return try performMigration(plan, beforePhase: beforePhase)
    }

    struct ArchivedFile: Codable, Sendable {
        let name: String
        let fingerprint: ManagedConfigFile.ReadFingerprint
        let digest: Data
        let archiveName: String
        let archiveFingerprint: ManagedConfigFile.ReadFingerprint
        let permissions: Int
    }
    struct Journal: Codable, Sendable {
        let schema: Int
        let profile: String
        let volume: HermesPluginStorageVolume
        let base: HermesPluginStorageIdentity
        let source: HermesPluginStorageIdentity
        var configuration: ManagedConfigFile.ReadFingerprint?
        let files: [ArchivedFile]
        let cacheDirectory: HermesPluginStorageIdentity?
        let archiveDirectory: HermesPluginStorageIdentity
        let payloadFiles: [String: ManagedConfigFile.ReadFingerprint]
        let recordFingerprint: ManagedConfigFile.ReadFingerprint
        var restorations: [String: Restoration]
        var restoredDirectory: HermesPluginStorageIdentity? = nil
        var binding: HermesPluginStorageBinding
        var phase: Phase
        var completed: Bool
        var removing: Bool = false
        var removalIntent: HermesPluginStorageRemoval.Intent? = nil
        var rollbackRestored: Bool = false
    }
    struct Restoration: Codable, Sendable {
        let identity: HermesPluginStorageIdentity
        let temporaryName: String
    }
    static let maximumJournalBytes = 64 * 1_024

    static func pendingName(_ binding: HermesPluginStorageBinding) -> String {
        "__dev-island-pending-" + binding.generation.uuidString
    }

    private static func validatePrepared(_ plan: Plan) throws {
        let volume = try plan.volumeInspector(plan.destination)
        try volume.requireUsable(for: plan.destination)
        guard volume == plan.volume,
              try HermesPluginStorageDirectory(plan.destination).identity == plan.destinationIdentity,
              let source = plan.source else { throw HermesPluginStorageError.volumeUnavailable }
        try source.validatePath()
        guard try ManagedConfigFile.snapshotIfExists(at: plan.configURL)?.readFingerprint == plan.config else {
            throw HermesPluginStorageError.configurationChanged
        }
        let files = try capturedFiles(source)
        guard files.keys.sorted() == plan.files.keys.sorted(), files.allSatisfy({ plan.files[$0.key]?.readFingerprint == $0.value.readFingerprint })
        else { throw HermesPluginStorageError.configurationChanged }
    }

    static func capturedFiles(_ directory: HermesPluginStorageDirectory) throws -> [String: ManagedConfigFile.Snapshot] {
        let names = try directory.names()
        guard Set(names).isSubset(of: Set(HermesNativePlugin.fileNames + ["__pycache__"])) else {
            throw HermesPluginStorageError.unsupportedInstallation
        }
        var files: [String: ManagedConfigFile.Snapshot] = [:]
        for name in HermesNativePlugin.fileNames {
            guard let file = try directory.snapshot(name), file.permissions == 0o600 else {
                throw HermesPluginStorageError.unsupportedInstallation
            }
            files[name] = file
        }
        if names.contains("__pycache__") {
            let cache = try directory.child("__pycache__", privateDirectory: false)
            let names = try cache.names()
            guard names.count <= 8 else { throw HermesPluginStorageError.unsupportedInstallation }
            for name in names {
                guard name.range(of: "^__init__\\.cpython-31[1-4](\\.opt-[012])?\\.pyc$", options: .regularExpression) != nil,
                      let snapshot = try cache.snapshot(name, maximum: 512 * 1_024), [0o600, 0o644].contains(snapshot.permissions)
                else { throw HermesPluginStorageError.unsupportedInstallation }
                files["__pycache__/" + name] = snapshot
            }
        }
        guard files.values.reduce(0, { $0 + $1.data.count }) <= 4 * 1_024 * 1_024 else {
            throw HermesPluginStorageError.unsupportedInstallation
        }
        return files
    }

    static func exactReviewedPayload(_ files: [String: ManagedConfigFile.Snapshot]) -> Bool {
        [HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort),
         HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort),
                            HermesNativePluginReviewedObserverV2.render(port: LocalHooksInstaller.defaultPort)].contains { expected in
            HermesNativePlugin.fileNames.allSatisfy { files[$0]?.data == expected[$0] }
        }
    }

    static func readJournal(_ base: HermesPluginStorageDirectory) throws -> (Journal, ManagedConfigFile.Snapshot) {
        guard let snapshot = try base.snapshot(HermesPluginStorageLocation.journalName, maximum: maximumJournalBytes),
              snapshot.permissions == 0o600,
              (try? HookPackConfigEditor.strictJSONObject(snapshot.data)) != nil,
              let journal = try? JSONDecoder().decode(Journal.self, from: snapshot.data),
              journal.schema == 1, journal.files.count >= 3, journal.files.count <= 11,
              Set(journal.files.map(\.name)).count == journal.files.count,
              Set(journal.files.map(\.archiveName)).count == journal.files.count,
              journal.files.allSatisfy({ file in
                  HermesPluginStorageDirectory.isLeaf(file.archiveName)
                    && (HermesNativePlugin.fileNames.contains(file.name)
                        || file.name.range(of: "^__pycache__/__init__\\.cpython-31[1-4](\\.opt-[012])?\\.pyc$", options: .regularExpression) != nil)
                    && [0o600, 0o644].contains(file.permissions)
              }),
              Set(journal.payloadFiles.keys) == Set(HermesNativePlugin.fileNames),
              Set(journal.restorations.keys).isSubset(of: Set(journal.files.map(\.name))),
              journal.restorations.values.allSatisfy({ HermesPluginStorageDirectory.isLeaf($0.temporaryName)
                  && $0.temporaryName.hasPrefix(".restore-") })
        else { throw HermesPluginStorageError.recoveryRequired }
        return (journal, snapshot)
    }

    static func validateJournal(_ journal: Journal, base: HermesPluginStorageDirectory,
                                        configURL: URL, volume: HermesPluginStorageVolume) throws {
        guard journal.profile == HermesPluginStorageLocation.profileURL(configURL).path,
              journal.volume == volume, journal.base == base.identity,
              journal.binding.base == base.identity, journal.binding.profile == journal.profile,
              journal.binding.volume == volume
        else { throw HermesPluginStorageError.configurationChanged }
        if journal.removing {
            try HermesPluginStorageRemoval.validateConfiguration(journal: journal, base: base, configURL: configURL)
        } else if try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint != journal.configuration {
            throw HermesPluginStorageError.configurationChanged
        }
    }

    private static func readArchive(_ journal: Journal, base: HermesPluginStorageDirectory) throws -> [String: Data] {
        let archive = try base.child("archive")
        guard archive.identity == journal.archiveDirectory,
              try archive.names() == journal.files.map(\.archiveName).sorted() else { throw HermesPluginStorageError.recoveryRequired }
        var result: [String: Data] = [:]
        for file in journal.files {
            guard let snapshot = try archive.snapshot(file.archiveName, maximum: 512 * 1_024),
                  Data(SHA256.hash(data: snapshot.data)) == file.digest,
                  snapshot.readFingerprint == file.archiveFingerprint else { throw HermesPluginStorageError.recoveryRequired }
            result[file.name] = snapshot.data
        }
        let reviewed = [HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort),
            HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort),
            HermesNativePluginReviewedObserverV2.render(port: LocalHooksInstaller.defaultPort)]
        guard result.values.reduce(0, { $0 + $1.count }) <= 4 * 1_024 * 1_024,
              reviewed.contains(where: { expected in HermesNativePlugin.fileNames.allSatisfy { result[$0] == expected[$0] } }) else {
            throw HermesPluginStorageError.recoveryRequired
        }
        return result
    }

    static func journalMatchesLocation(_ data: Data, binding: HermesPluginStorageBinding,
                                       record: ManagedConfigFile.ReadFingerprint) -> Bool {
        guard (try? HookPackConfigEditor.strictJSONObject(data)) != nil,
              let journal = try? JSONDecoder().decode(Journal.self, from: data) else { return false }
        return journal.schema == 1 && journal.completed && !journal.removing && !journal.rollbackRestored
            && journal.profile == binding.profile && journal.volume == binding.volume && journal.base == binding.base
            && journal.binding == binding && journal.recordFingerprint == record
    }

    private static func performMigration(_ plan: Plan, beforePhase: ((Phase) throws -> Void)?) throws -> Result {
        guard let source = plan.source else { throw HermesPluginStorageError.unsupportedInstallation }
        let selected = try HermesPluginStorageDirectory(plan.destination)
        let profile = HermesPluginStorageLocation.profileURL(plan.configURL)
        let base = try selected.child(HermesPluginStorageLocation.baseName(profile: profile), create: true)
        var staged = [(HermesPluginStorageDirectory, String, ManagedConfigFile.Snapshot)]()
        var automaticRecoveryControl: ManagedConfigFile.ReadFingerprint?
        var stagedLocator: (HermesPluginStorageDirectory, String, HermesPluginStorageIdentity, URL)?
        do {
            let payload = try base.child("dev-island", create: true)
            let archive = try base.child("archive", create: true)
            var files: [ArchivedFile] = []
            for (index, name) in plan.files.keys.sorted().enumerated() {
                let archiveName = "file-\(index)"
                let snapshot = try archive.write(plan.files[name]!.data, name: archiveName)
                staged.append((archive, archiveName, snapshot))
                files.append(ArchivedFile(name: name, fingerprint: plan.files[name]!.readFingerprint,
                    digest: Data(SHA256.hash(data: plan.files[name]!.data)), archiveName: archiveName,
                    archiveFingerprint: snapshot.readFingerprint, permissions: plan.files[name]!.permissions))
            }
            var payloadFiles: [String: ManagedConfigFile.ReadFingerprint] = [:]
            let rendered = HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort)
            for name in HermesNativePlugin.fileNames.filter({ $0 != HermesPluginInstaller.activeFile }) + [HermesPluginInstaller.activeFile] {
                let snapshot = try payload.write(rendered[name]!, name: name)
                staged.append((payload, name, snapshot))
                payloadFiles[name] = snapshot.readFingerprint
            }
            var binding = HermesPluginStorageBinding(schema: 1, connector: "hermes", profile: profile.path,
                volume: plan.volume, base: base.identity, payload: payload.identity, generation: UUID(), link: nil)
            // Capture a pending locator before retiring the source. The final
            // switch is one rename of this already journaled link identity.
            let plugins = try HermesPluginStorageDirectory(source.url.deletingLastPathComponent())
            let pending = pendingName(binding)
            guard symlinkat(payload.physicalPath, plugins.descriptor, pending) == 0, fsync(plugins.descriptor) == 0 else {
                throw HermesPluginStorageError.operationFailed
            }
            var linkInfo = stat()
            guard fstatat(plugins.descriptor, pending, &linkInfo, AT_SYMLINK_NOFOLLOW) == 0,
                  linkInfo.st_mode & S_IFMT == S_IFLNK else { throw HermesPluginStorageError.configurationChanged }
            binding.link = HermesPluginStorageIdentity(linkInfo)
            stagedLocator = (plugins, pending, HermesPluginStorageIdentity(linkInfo), payload.url)
            let record = try base.write(JSONEncoder().encode(binding), name: HermesPluginStorageLocation.recordName,
                maximum: HermesPluginStorageLocation.maximumRecordBytes)
            staged.append((base, HermesPluginStorageLocation.recordName, record))
            let cacheDirectory = (try source.names()).contains("__pycache__")
                ? try source.child("__pycache__", privateDirectory: false).identity : nil
            var journal = Journal(schema: 1, profile: profile.path, volume: plan.volume, base: base.identity,
                source: source.identity, configuration: plan.config, files: files, cacheDirectory: cacheDirectory,
                archiveDirectory: archive.identity,
                payloadFiles: payloadFiles, recordFingerprint: record.readFingerprint, restorations: [:],
                binding: binding, phase: .staged, completed: false)
            var journalSnapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
                maximum: maximumJournalBytes)
            automaticRecoveryControl = journalSnapshot.readFingerprint
            try phase(.staged, plan: plan, journal: &journal, snapshot: &journalSnapshot,
                control: &automaticRecoveryControl, base: base, hook: beforePhase)
            try validatePrepared(plan)
            guard let active = plan.files[HermesPluginInstaller.activeFile] else { throw HermesPluginStorageError.unsupportedInstallation }
            try source.remove(HermesPluginInstaller.activeFile, expecting: active)
            try phase(.markerRetired, plan: plan, journal: &journal, snapshot: &journalSnapshot,
                control: &automaticRecoveryControl, base: base, hook: beforePhase)
            try renameDirectory("dev-island", to: HermesPluginStorageLocation.temporaryName,
                parent: plugins, expecting: source.identity)
            try phase(.sourceRenamed, plan: plan, journal: &journal, snapshot: &journalSnapshot,
                control: &automaticRecoveryControl, base: base, hook: beforePhase)
            try validateVolumeAndConfig(plan)
            try requireStaged(journal, base: base)
            guard renameatx_np(plugins.descriptor, pending, plugins.descriptor, "dev-island", UInt32(RENAME_EXCL)) == 0,
                  fsync(plugins.descriptor) == 0 else { throw HermesPluginStorageError.configurationChanged }
            try phase(.linkCommitted, plan: plan, journal: &journal, snapshot: &journalSnapshot,
                control: &automaticRecoveryControl, base: base, hook: beforePhase)
            try phase(.cleanupStarted, plan: plan, journal: &journal, snapshot: &journalSnapshot,
                control: &automaticRecoveryControl, base: base, hook: beforePhase)
            try validateVolumeAndConfig(plan)
            try requireBinding(journal.binding, base: base, configURL: plan.configURL)
            try requireStaged(journal, base: base)
            let old = try HermesPluginStorageDirectory(plugins.url.appendingPathComponent(HermesPluginStorageLocation.temporaryName))
            guard old.identity == journal.source else { throw HermesPluginStorageError.configurationChanged }
            try removeOriginals(journal, directory: old)
            try removeDirectory(HermesPluginStorageLocation.temporaryName, parent: plugins, expecting: journal.source)
            try requireStaged(journal, base: base)
            journal.completed = true
            journalSnapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
                expecting: journalSnapshot, maximum: maximumJournalBytes)
            automaticRecoveryControl = journalSnapshot.readFingerprint
            try validateVolumeAndConfig(plan)
            let installed = try HermesPluginStorageLocation.resolve(configURL: plan.configURL, volumeInspector: plan.volumeInspector)
            guard installed.binding == binding else { throw HermesPluginStorageError.configurationChanged }
            return .moved
        } catch {
            if let automaticRecoveryControl {
                do { try recoverPrepared(plan, control: automaticRecoveryControl, baseIdentity: base.identity) }
                catch { throw HermesPluginStorageError.recoveryRequired }
            } else {
                // Source has not been retired. Delete only our recorded staged inodes.
                do {
                    if let (parent, name, identity, target) = stagedLocator {
                        try removeLink(name, parent: parent, expecting: identity, target: target)
                    }
                    for (directory, name, snapshot) in staged.reversed() { try directory.remove(name, expecting: snapshot) }
                    for name in ["archive", "dev-island"] {
                        let childURL = base.url.appendingPathComponent(name)
                        if ManagedConfigFile.pathEntryExists(at: childURL) {
                            let child = try base.child(name)
                            try removeDirectory(name, parent: base, expecting: child.identity)
                        }
                    }
                    try removeDirectory(base.url.lastPathComponent, parent: selected, expecting: base.identity)
                } catch { throw HermesPluginStorageError.recoveryRequired }
            }
            throw (error as? HermesPluginStorageError) ?? .operationFailed
        }
    }

    private static func phase(_ phase: Phase, plan: Plan, journal: inout Journal,
                              snapshot: inout ManagedConfigFile.Snapshot,
                              control: inout ManagedConfigFile.ReadFingerprint?, base: HermesPluginStorageDirectory,
                              hook: ((Phase) throws -> Void)?) throws {
        try validateVolumeAndConfig(plan)
        journal.phase = phase
        snapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
            expecting: snapshot, maximum: maximumJournalBytes)
        control = snapshot.readFingerprint
        try requireStaged(journal, base: base)
        try hook?(phase)
        try validateVolumeAndConfig(plan)
        try requireStaged(journal, base: base)
        guard try base.snapshot(HermesPluginStorageLocation.journalName,
            maximum: maximumJournalBytes)?.readFingerprint == snapshot.readFingerprint else {
            throw HermesPluginStorageError.configurationChanged
        }
    }

    private static func validateVolumeAndConfig(_ plan: Plan) throws {
        let volume = try plan.volumeInspector(plan.destination)
        try volume.requireUsable(for: plan.destination)
        guard volume == plan.volume else { throw HermesPluginStorageError.volumeUnavailable }
        guard try HermesPluginStorageDirectory(plan.destination).identity == plan.destinationIdentity else {
            throw HermesPluginStorageError.configurationChanged
        }
        guard try ManagedConfigFile.snapshotIfExists(at: plan.configURL)?.readFingerprint == plan.config else {
            throw HermesPluginStorageError.configurationChanged
        }
    }

    private static func requireStaged(_ journal: Journal, base: HermesPluginStorageDirectory) throws {
        let payload = try base.child("dev-island")
        guard payload.identity == journal.binding.payload,
              try payload.names() == journal.payloadFiles.keys.sorted(),
              try base.snapshot(HermesPluginStorageLocation.recordName, maximum: HermesPluginStorageLocation.maximumRecordBytes)?.readFingerprint == journal.recordFingerprint
        else { throw HermesPluginStorageError.configurationChanged }
        for (name, fingerprint) in journal.payloadFiles {
            guard try payload.snapshot(name)?.readFingerprint == fingerprint else { throw HermesPluginStorageError.configurationChanged }
        }
    }

    private static func requireBinding(_ binding: HermesPluginStorageBinding, base: HermesPluginStorageDirectory,
                                       configURL: URL) throws {
        let payload = try base.child("dev-island")
        guard payload.identity == binding.payload,
              let record = try base.snapshot(HermesPluginStorageLocation.recordName, maximum: HermesPluginStorageLocation.maximumRecordBytes),
              (try? JSONDecoder().decode(HermesPluginStorageBinding.self, from: record.data)) == binding
        else { throw HermesPluginStorageError.configurationChanged }
        if let link = binding.link {
            let plugins = try HermesPluginStorageDirectory(HermesPluginStorageLocation.profileURL(configURL).appendingPathComponent("plugins"))
            var info = stat()
            guard fstatat(plugins.descriptor, "dev-island", &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFLNK, HermesPluginStorageIdentity(info) == link,
                  try HermesPluginStorageLocation.readLink(in: plugins, name: "dev-island") == payload.url
            else { throw HermesPluginStorageError.configurationChanged }
        }
    }

    private static func recoverPrepared(_ plan: Plan, control: ManagedConfigFile.ReadFingerprint,
                                        baseIdentity: HermesPluginStorageIdentity) throws {
        try validateVolumeAndConfig(plan)
        let selected = try HermesPluginStorageDirectory(plan.destination)
        let profile = HermesPluginStorageLocation.profileURL(plan.configURL)
        let base = try selected.child(HermesPluginStorageLocation.baseName(profile: profile))
        var (journal, journalSnapshot) = try readJournal(base)
        try validateJournal(journal, base: base, configURL: plan.configURL, volume: plan.volume)
        guard base.identity == baseIdentity, journalSnapshot.readFingerprint == control else {
            throw HermesPluginStorageError.configurationChanged
        }
        guard !journal.completed else { throw HermesPluginStorageError.recoveryRequired }
        if journal.removing {
            try HermesPluginStorageRemoval.finish(journal, journalSnapshot: journalSnapshot, base: base,
                configURL: plan.configURL, volumeInspector: plan.volumeInspector)
            return
        }
        if journal.rollbackRestored {
            let restored = try HermesPluginStorageDirectory(profile.appendingPathComponent("plugins/dev-island"))
            guard restored.identity == journal.source || restored.identity == journal.restoredDirectory else {
                throw HermesPluginStorageError.recoveryRequired
            }
            try verifyRestored(journal, directory: restored)
            try removeStaging(journal, base: base)
            try HermesPluginStorageCleanup.finalize(base: base, journal: journal, journalSnapshot: journalSnapshot,
                configURL: plan.configURL, volumeInspector: plan.volumeInspector, result: .recovered)
            return
        }
        let archive = try readArchive(journal, base: base)
        let plugins = try HermesPluginStorageDirectory(profile.appendingPathComponent("plugins"))
        let temporaryURL = plugins.url.appendingPathComponent(HermesPluginStorageLocation.temporaryName)
        let discoveryURL = plugins.url.appendingPathComponent("dev-island")
        var info = stat()
        let heldSource = directoryQuarantineName(HermesPluginStorageLocation.temporaryName, identity: journal.source)
        if !ManagedConfigFile.pathEntryExists(at: temporaryURL),
           ManagedConfigFile.pathEntryExists(at: plugins.url.appendingPathComponent(heldSource)) {
            try renameDirectory(heldSource, to: HermesPluginStorageLocation.temporaryName, parent: plugins, expecting: journal.source)
        }
        let hasTemporary = lstat(temporaryURL.path, &info) == 0
        if hasTemporary {
            guard info.st_mode & S_IFMT == S_IFDIR, HermesPluginStorageIdentity(info) == journal.source else {
                throw HermesPluginStorageError.recoveryRequired
            }
        }
        let pending = pendingName(journal.binding)
        if let link = journal.binding.link {
            try removeLink(pending, parent: plugins, expecting: link, target: plan.pluginURL)
        }
        let hasDiscovery = lstat(discoveryURL.path, &info) == 0
        let hasOriginalDiscovery = hasDiscovery && info.st_mode & S_IFMT == S_IFDIR
        if hasDiscovery, info.st_mode & S_IFMT == S_IFLNK {
            guard let link = journal.binding.link, HermesPluginStorageIdentity(info) == link else {
                throw HermesPluginStorageError.recoveryRequired
            }
            try requireBinding(journal.binding, base: base, configURL: plan.configURL)
            try removeLink("dev-island", parent: plugins, expecting: link, target: plan.pluginURL)
        } else if hasDiscovery {
            guard !hasTemporary, info.st_mode & S_IFMT == S_IFDIR,
                  (HermesPluginStorageIdentity(info) == journal.source || HermesPluginStorageIdentity(info) == journal.restoredDirectory)
            else { throw HermesPluginStorageError.recoveryRequired }
        } else if let link = journal.binding.link {
            try removeLink("dev-island", parent: plugins, expecting: link, target: plan.pluginURL)
        }
        let old: HermesPluginStorageDirectory
        if hasTemporary {
            old = try HermesPluginStorageDirectory(temporaryURL)
        } else if hasOriginalDiscovery {
            old = try HermesPluginStorageDirectory(discoveryURL)
        } else {
            // A crash during final cleanup may already have removed the empty
            // original directory. Restore only to an absent managed leaf.
            old = try plugins.child("dev-island", create: true)
            journal.restoredDirectory = old.identity
            journalSnapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
                expecting: journalSnapshot, maximum: maximumJournalBytes)
        }
        try restoreOriginals(&journal, bytes: archive, directory: old, base: base, journalSnapshot: &journalSnapshot)
        if hasTemporary {
            try renameDirectory(HermesPluginStorageLocation.temporaryName, to: "dev-island", parent: plugins, expecting: old.identity)
        }
        try validateVolumeAndConfig(plan)
        let restored = try HermesPluginStorageDirectory(discoveryURL)
        try verifyRestored(journal, directory: restored)
        journal.rollbackRestored = true
        journalSnapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
            expecting: journalSnapshot, maximum: maximumJournalBytes)
        // Rollback restores bytes, never the retired marker inode. It is not
        // evidence that a previously loaded sender has resumed.
        try removeStaging(journal, base: base)
        try HermesPluginStorageCleanup.finalize(base: base, journal: journal, journalSnapshot: journalSnapshot,
            configURL: plan.configURL, volumeInspector: plan.volumeInspector, result: .recovered)
    }

    private static func verifyRestored(_ journal: Journal, directory: HermesPluginStorageDirectory) throws {
        let expected = Set(HermesNativePlugin.fileNames + (journal.cacheDirectory == nil ? [] : ["__pycache__"]))
        guard Set(try directory.names()) == expected else { throw HermesPluginStorageError.recoveryRequired }
        for file in journal.files {
            let parts = file.name.split(separator: "/").map(String.init)
            let parent = parts.count == 2 ? try directory.child("__pycache__", privateDirectory: false) : directory
            guard let name = parts.last, let snapshot = try parent.snapshot(name, maximum: 512 * 1_024) else {
                throw HermesPluginStorageError.recoveryRequired
            }
            if snapshot.readFingerprint == file.fingerprint { continue }
            guard let restored = journal.restorations[file.name],
                  try fileIdentity(name, parent: parent) == restored.identity,
                  snapshot.permissions == file.permissions, Data(SHA256.hash(data: snapshot.data)) == file.digest else {
                throw HermesPluginStorageError.recoveryRequired
            }
        }
        if journal.cacheDirectory != nil {
            let cache = try directory.child("__pycache__", privateDirectory: false)
            let expectedNames = journal.files.filter { $0.name.hasPrefix("__pycache__/") }
                .map { String($0.name.dropFirst("__pycache__/".count)) }.sorted()
            guard try cache.names() == expectedNames else { throw HermesPluginStorageError.recoveryRequired }
        }
    }

    private static func restoreOriginals(_ journal: inout Journal, bytes: [String: Data],
                                         directory: HermesPluginStorageDirectory, base: HermesPluginStorageDirectory,
                                         journalSnapshot: inout ManagedConfigFile.Snapshot) throws {
        let allowed = Set(HermesNativePlugin.fileNames + ["__pycache__"] + journal.restorations.values.map(\.temporaryName))
        if let cacheIdentity = journal.cacheDirectory,
           !ManagedConfigFile.pathEntryExists(at: directory.url.appendingPathComponent("__pycache__")) {
            let heldCache = directoryQuarantineName("__pycache__", identity: cacheIdentity)
            if ManagedConfigFile.pathEntryExists(at: directory.url.appendingPathComponent(heldCache)) {
                try renameDirectory(heldCache, to: "__pycache__", parent: directory, expecting: cacheIdentity)
            }
        }
        if journal.cacheDirectory != nil,
           !ManagedConfigFile.pathEntryExists(at: directory.url.appendingPathComponent("__pycache__")) {
            _ = try directory.child("__pycache__", create: true, privateDirectory: false)
        }
        guard Set(try directory.names()).isSubset(of: allowed) else { throw HermesPluginStorageError.recoveryRequired }
        let order = journal.files.filter { $0.name != HermesPluginInstaller.activeFile }
            + journal.files.filter { $0.name == HermesPluginInstaller.activeFile }
        for file in order {
            let parts = file.name.split(separator: "/").map(String.init)
            let parent: HermesPluginStorageDirectory
            let name: String
            if parts.count == 2, parts[0] == "__pycache__" {
                let exists = ManagedConfigFile.pathEntryExists(at: directory.url.appendingPathComponent("__pycache__"))
                parent = try directory.child("__pycache__", create: !exists, privateDirectory: false); name = parts[1]
            } else if parts.count == 1, HermesNativePlugin.fileNames.contains(file.name) {
                parent = directory; name = file.name
            } else { throw HermesPluginStorageError.recoveryRequired }
            if let existing = try parent.snapshot(name, maximum: 512 * 1_024) {
                if existing.readFingerprint == file.fingerprint { continue }
                guard let restored = journal.restorations[file.name],
                      try fileIdentity(name, parent: parent) == restored.identity,
                      Data(SHA256.hash(data: existing.data)) == file.digest else { throw HermesPluginStorageError.recoveryRequired }
                continue
            }
            guard let data = bytes[file.name] else { throw HermesPluginStorageError.recoveryRequired }
            let restored: Restoration
            if let recorded = journal.restorations[file.name] {
                guard let temporary = try parent.snapshot(recorded.temporaryName, maximum: 512 * 1_024),
                      try fileIdentity(recorded.temporaryName, parent: parent) == recorded.identity,
                      Data(SHA256.hash(data: temporary.data)) == file.digest else { throw HermesPluginStorageError.recoveryRequired }
                restored = recorded
            } else {
                let temporaryName = ".restore-" + UUID().uuidString
                _ = try parent.write(data, name: temporaryName, permissions: file.permissions, maximum: 512 * 1_024)
                restored = Restoration(identity: try fileIdentity(temporaryName, parent: parent), temporaryName: temporaryName)
                journal.restorations[file.name] = restored
                journalSnapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
                    expecting: journalSnapshot, maximum: maximumJournalBytes)
            }
            guard renameatx_np(parent.descriptor, restored.temporaryName, parent.descriptor, name, UInt32(RENAME_EXCL)) == 0,
                  fsync(parent.descriptor) == 0 else { throw HermesPluginStorageError.recoveryRequired }

        }
    }

    private static func removeOriginals(_ journal: Journal, directory: HermesPluginStorageDirectory) throws {
        let expectedNames = Set(journal.files.filter { !$0.name.contains("/") && $0.name != HermesPluginInstaller.activeFile }.map(\.name))
        let hasCache = journal.cacheDirectory != nil
        guard Set(try directory.names()) == expectedNames.union(hasCache ? ["__pycache__"] : []) else {
            throw HermesPluginStorageError.configurationChanged
        }
        for file in journal.files where file.name != HermesPluginInstaller.activeFile {
            let parts = file.name.split(separator: "/").map(String.init)
            let parent = parts.count == 2 ? try directory.child("__pycache__", privateDirectory: false) : directory
            let name = parts.last!
            guard let current = try parent.snapshot(name, maximum: 512 * 1_024), current.readFingerprint == file.fingerprint else {
                throw HermesPluginStorageError.configurationChanged
            }
            try parent.remove(name, expecting: current, maximum: 512 * 1_024)
        }
        if hasCache {
            let cache = try directory.child("__pycache__", privateDirectory: false)
            guard cache.identity == journal.cacheDirectory else { throw HermesPluginStorageError.configurationChanged }
            try removeDirectory("__pycache__", parent: directory, expecting: cache.identity)
        }
    }

    private static func removeStaging(_ journal: Journal, base: HermesPluginStorageDirectory) throws {
        if ManagedConfigFile.pathEntryExists(at: base.url.appendingPathComponent("dev-island")) {
            let payload = try base.child("dev-island")
            guard payload.identity == journal.binding.payload,
                  Set(try payload.names()).isSubset(of: Set(journal.payloadFiles.keys)) else { throw HermesPluginStorageError.recoveryRequired }
            for name in [HermesPluginInstaller.activeFile] + HermesNativePlugin.fileNames.filter({ $0 != HermesPluginInstaller.activeFile }) {
                if let snapshot = try payload.snapshot(name) {
                    guard snapshot.readFingerprint == journal.payloadFiles[name] else { throw HermesPluginStorageError.recoveryRequired }
                    try payload.remove(name, expecting: snapshot)
                }
            }
        }
        try removeDirectory("dev-island", parent: base, expecting: journal.binding.payload)
        if ManagedConfigFile.pathEntryExists(at: base.url.appendingPathComponent("archive")) {
            let archive = try base.child("archive")
            guard archive.identity == journal.archiveDirectory,
                  Set(try archive.names()).isSubset(of: Set(journal.files.map(\.archiveName))) else { throw HermesPluginStorageError.recoveryRequired }
            for file in journal.files {
                if let snapshot = try archive.snapshot(file.archiveName, maximum: 512 * 1_024) {
                    guard snapshot.readFingerprint == file.archiveFingerprint else { throw HermesPluginStorageError.recoveryRequired }
                    try archive.remove(file.archiveName, expecting: snapshot, maximum: 512 * 1_024)
                }
            }
        }
        try removeDirectory("archive", parent: base, expecting: journal.archiveDirectory)
        if let record = try base.snapshot(HermesPluginStorageLocation.recordName, maximum: HermesPluginStorageLocation.maximumRecordBytes) {
            guard record.readFingerprint == journal.recordFingerprint else { throw HermesPluginStorageError.recoveryRequired }
            try base.remove(HermesPluginStorageLocation.recordName, expecting: record, maximum: HermesPluginStorageLocation.maximumRecordBytes)
        }
    }

    private static func fileIdentity(_ name: String, parent: HermesPluginStorageDirectory) throws -> HermesPluginStorageIdentity {
        var info = stat()
        guard fstatat(parent.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1 else {
            throw HermesPluginStorageError.recoveryRequired
        }
        return HermesPluginStorageIdentity(info)
    }

    static func renameDirectory(_ name: String, to destination: String, parent: HermesPluginStorageDirectory,
                                expecting identity: HermesPluginStorageIdentity) throws {
        try ManagedPluginStorageFiles.renameDirectory(name, to: destination, parent: parent, expecting: identity)
    }
    static func directoryQuarantineName(_ name: String, identity: HermesPluginStorageIdentity) -> String {
        ManagedPluginStorageFiles.directoryQuarantineName(name, identity: identity)
    }
    static func removeDirectory(_ name: String, parent: HermesPluginStorageDirectory,
                                expecting identity: HermesPluginStorageIdentity) throws {
        try ManagedPluginStorageFiles.removeDirectory(name, parent: parent, expecting: identity)
    }
    static func removeLink(_ name: String, parent: HermesPluginStorageDirectory,
                           expecting identity: HermesPluginStorageIdentity, target: URL) throws {
        try ManagedPluginStorageFiles.removeLink(name, parent: parent, expecting: identity, target: target)
    }
    static func linkQuarantineName(_ name: String, identity: HermesPluginStorageIdentity) -> String {
        ManagedPluginStorageFiles.linkQuarantineName(name, identity: identity)
    }
}
