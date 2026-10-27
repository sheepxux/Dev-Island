import CryptoKit
import Foundation

/// An external repair is a durable forward update, with the same recorded
/// staging-inode boundary used by rollback. A partial pack never becomes ready.
enum OpenClawPluginStorageUpdate {
    struct Intent: Codable, Sendable {
        let configuration: ManagedConfigFile.ReadFingerprint
        let updatedDigest: Data
        let permissions: Int
        let allowConversationAccess: Bool
        let binding: OpenClawPluginStorageBinding
        let files: [String: ManagedConfigFile.ReadFingerprint]
        var restorations: [String: OpenClawPluginStorageRemoval.Restoration] = [:]
    }
    static func install(_ location: OpenClawPluginStorageLocation, allowConversationAccess: Bool,
                        beforeWrite: ((_ url: URL, _ index: Int) throws -> Void)?) throws {
        try location.validateReady()
        guard let base = location.base, let binding = location.binding,
              let configuration = location.configuration, let record = location.record else { throw OpenClawPluginStorageError.unsafeLocation }
        let desired = try HookPackConfigEditor.preparedInstall(from: configuration.data, at: location.configURL,
            hookName: OpenClawHookPack.hookName, nativePluginPath: binding.paths.nativePlugin,
            allowConversationAccessOptIn: allowConversationAccess) ?? configuration.data
        let rendered = OpenClawPluginStorageLocation.rendered()
        guard desired != configuration.data || location.files.mapValues(\.data) != rendered else { return }
        var (journal, snapshot) = try OpenClawPluginStorageMigration.readJournal(base)
        guard OpenClawPluginStorageMigration.matchesCompleted(snapshot, binding: binding, record: record.readFingerprint) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        let paths = OpenClawPluginPathEditor.Paths(nativePlugin: binding.paths.nativePlugin,
            scannerParent: binding.paths.scannerParent, originalNativePlugin: binding.paths.originalNativePlugin,
            nativeReferenced: true, scannerAdded: binding.paths.scannerAdded)
        let updatedBinding = OpenClawPluginStorageBinding(schema: 1, connector: "openclaw", profile: binding.profile,
            profileKey: binding.profileKey, volume: binding.volume, base: binding.base, scanner: binding.scanner,
            payload: binding.payload, generation: UUID(), buildIdentifier: OpenClawHookPack.currentBuildIdentifier, paths: paths)
        journal.updating = true; journal.completed = false; journal.configuration = configuration.readFingerprint
        journal.updateIntent = Intent(configuration: configuration.readFingerprint,
            updatedDigest: Data(SHA256.hash(data: desired)), permissions: configuration.permissions,
            allowConversationAccess: allowConversationAccess, binding: updatedBinding, files: location.files.mapValues(\.readFingerprint))
        snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
        do {
            try finish(journal, snapshot: snapshot, base: base, configURL: location.configURL,
                volumeInspector: location.volumeInspector, beforeWrite: beforeWrite)
        } catch { throw OpenClawPluginStorageError.recoveryRequired }
    }
    private static func intent(_ journal: OpenClawPluginStorageMigration.Journal) throws -> Intent {
        guard journal.updating, !journal.completed, !journal.removing, let intent = journal.updateIntent,
              Set(intent.files.keys) == Set(OpenClawPluginStorageLocation.fileNames),
              intent.binding.profile == journal.binding.profile, intent.binding.base == journal.binding.base,
              intent.binding.scanner == journal.binding.scanner, intent.binding.payload == journal.binding.payload,
              intent.binding.volume == journal.binding.volume,
              intent.binding.schema == 1, intent.binding.connector == "openclaw",
              intent.binding.profileKey == journal.binding.profileKey,
              intent.binding.buildIdentifier == OpenClawHookPack.currentBuildIdentifier,
              intent.binding.paths.nativePlugin == journal.binding.paths.nativePlugin,
              intent.binding.paths.scannerParent == journal.binding.paths.scannerParent,
              intent.binding.paths.originalNativePlugin == journal.binding.paths.originalNativePlugin,
              intent.binding.paths.nativeReferenced,
              intent.binding.paths.scannerAdded == journal.binding.paths.scannerAdded,
              Set(intent.restorations.keys).isSubset(of: Set(OpenClawPluginStorageLocation.fileNames + ["configuration", "location.json"])) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        return intent
    }
    static func validateConfiguration(_ journal: OpenClawPluginStorageMigration.Journal, configURL: URL) throws {
        let intent = try intent(journal)
        guard let current = try ManagedConfigFile.snapshotIfExists(at: configURL) else { throw OpenClawPluginStorageError.configurationChanged }
        if current.readFingerprint == intent.configuration || current.readFingerprint == journal.configuration { return }
        guard current.permissions == intent.permissions, Data(SHA256.hash(data: current.data)) == intent.updatedDigest else {
            throw OpenClawPluginStorageError.configurationChanged
        }
    }
    static func finish(_ initial: OpenClawPluginStorageMigration.Journal, snapshot initialSnapshot: ManagedConfigFile.Snapshot,
                       base: ManagedPluginDirectory, configURL: URL, volumeInspector: @escaping ManagedPluginVolumeInspector,
                       beforeWrite: ((_ url: URL, _ index: Int) throws -> Void)? = nil) throws {
        var journal = initial, snapshot = initialSnapshot
        var desired = try intent(journal)
        let scanner = try base.child("hooks"), payload = try scanner.child("dev-island")
        guard scanner.identity == journal.binding.scanner, payload.identity == journal.binding.payload,
              try scanner.names() == ["dev-island"] else { throw OpenClawPluginStorageError.configurationChanged }
        func validate() throws {
            try scanner.validatePath(); try payload.validatePath()
            try OpenClawPluginStorageMigration.requireControl(journal, snapshot: snapshot, base: base,
                configURL: configURL, inspector: volumeInspector)
            guard let record = try base.snapshot(OpenClawPluginStorageLocation.recordName, maximum: OpenClawPluginStorageLocation.maximumRecordBytes),
                  record.readFingerprint == journal.recordFingerprint
                    || desired.restorations["location.json"]?.staged.matchesRenamed(record.readFingerprint) == true else {
                throw OpenClawPluginStorageError.configurationChanged
            }
        }
        func save() throws {
            try validate()
            journal.updateIntent = desired
            snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
                expecting: snapshot, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
        }
        func replace(_ key: String, data: Data, at url: URL, directory: ManagedPluginDirectory?,
                     original: ManagedConfigFile.ReadFingerprint, permissions: Int, maximum: Int) throws -> ManagedConfigFile.Snapshot {
            try validate()
            let current: ManagedConfigFile.Snapshot?
            if let directory { current = try directory.snapshot(url.lastPathComponent, maximum: maximum) }
            else { current = try ManagedConfigFile.snapshotIfExists(at: url, maximumBytes: maximum) }
            let previous = desired.restorations[key]
            if let current, let previous, previous.staged.matchesRenamed(current.readFingerprint), current.data == data {
                try cleanupTemporary(previous, url: url, directory: directory, maximum: maximum)
                return current
            }
            guard let current, current.readFingerprint == original else { throw OpenClawPluginStorageError.configurationChanged }
            if let previous {
                try cleanupTemporary(previous, url: url, directory: directory, maximum: maximum)
                desired.restorations.removeValue(forKey: key); try save()
            }
            let capture: (String, ManagedConfigFile.Snapshot) throws -> Void = { temporary, staged in
                try validate()
                desired.restorations[key] = .init(temporaryName: temporary, staged: staged.readFingerprint, displaced: current.readFingerprint)
                try save()
            }
            if let directory {
                return try ManagedConfigFile.replace(data, in: directory.descriptor, name: url.lastPathComponent,
                    url: url, expecting: .snapshot(current), permissions: permissions, maximumBytes: maximum, stagedForCommit: capture)
            }
            return try ManagedConfigFile.replace(data, at: url, expecting: .snapshot(current), permissions: permissions,
                maximumBytes: maximum, stagedForCommit: capture)
        }
        func cleanupTemporary(_ restoration: OpenClawPluginStorageRemoval.Restoration, url: URL,
                              directory: ManagedPluginDirectory?, maximum: Int) throws {
            try validate()
            guard ManagedPluginDirectory.isLeaf(restoration.temporaryName),
                  restoration.temporaryName.hasPrefix("." + url.lastPathComponent + ".dev-island."),
                  restoration.temporaryName.hasSuffix(".tmp") else { throw OpenClawPluginStorageError.recoveryRequired }
            let temporary = url.deletingLastPathComponent().appendingPathComponent(restoration.temporaryName)
            let file: ManagedConfigFile.Snapshot?
            if let directory { file = try directory.snapshot(restoration.temporaryName, maximum: maximum) }
            else { file = try ManagedConfigFile.snapshotIfExists(at: temporary, maximumBytes: maximum) }
            if let file {
                guard restoration.staged.matchesRenamed(file.readFingerprint)
                    || restoration.displaced?.matchesRenamed(file.readFingerprint) == true else { throw OpenClawPluginStorageError.configurationChanged }
                if let directory { try directory.remove(restoration.temporaryName, expecting: file, maximum: maximum) }
                else { try ManagedConfigFile.remove(at: temporary, expecting: file, maximumBytes: maximum) }
            }
        }
        try validate()
        let allowedTemps = desired.restorations.filter { OpenClawPluginStorageLocation.fileNames.contains($0.key) }.map { $0.value.temporaryName }
        guard Set(try payload.names()).isSubset(of: Set(OpenClawPluginStorageLocation.fileNames + allowedTemps)) else { throw OpenClawPluginStorageError.recoveryRequired }
        let rendered = OpenClawPluginStorageLocation.rendered()
        var committed: [String: ManagedConfigFile.ReadFingerprint] = [:]
        for (index, name) in OpenClawPluginStorageLocation.fileNames.enumerated() {
            let url = payload.url.appendingPathComponent(name)
            try beforeWrite?(url, index)
            guard let bytes = rendered[name], let original = desired.files[name] else { throw OpenClawPluginStorageError.recoveryRequired }
            let current = try replace(name, data: bytes, at: url, directory: payload, original: original,
                permissions: 0o600, maximum: StandalonePluginFileEditor.maximumPluginBytes)
            committed[name] = current.readFingerprint
        }
        try beforeWrite?(configURL, rendered.count)
        try validate()
        guard let config = try ManagedConfigFile.snapshotIfExists(at: configURL) else { throw OpenClawPluginStorageError.configurationChanged }
        if Data(SHA256.hash(data: config.data)) != desired.updatedDigest {
            let updated = try HookPackConfigEditor.preparedInstall(from: config.data, at: configURL,
                hookName: OpenClawHookPack.hookName, nativePluginPath: desired.binding.paths.nativePlugin,
                allowConversationAccessOptIn: desired.allowConversationAccess) ?? config.data
            guard Data(SHA256.hash(data: updated)) == desired.updatedDigest else { throw OpenClawPluginStorageError.configurationChanged }
            _ = try replace("configuration", data: updated, at: configURL, directory: nil, original: desired.configuration,
                permissions: desired.permissions, maximum: ManagedConfigFile.maximumConfigBytes)
        } else if let restoration = desired.restorations["configuration"] {
            try cleanupTemporary(restoration, url: configURL, directory: nil, maximum: ManagedConfigFile.maximumConfigBytes)
        }
        let record = try replace("location.json", data: OpenClawPluginStorageLocation.encoded(desired.binding),
            at: base.url.appendingPathComponent("location.json"), directory: base, original: journal.recordFingerprint,
            permissions: 0o600, maximum: OpenClawPluginStorageLocation.maximumRecordBytes)
        try validate()
        guard let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL),
              try OpenClawPluginPathEditor.matches(configuration.data, paths: desired.binding.paths) else { throw OpenClawPluginStorageError.configurationChanged }
        journal.binding = desired.binding; journal.recordFingerprint = record.readFingerprint
        journal.payloadFiles = committed; journal.configuration = configuration.readFingerprint
        journal.completed = true; journal.updating = false; journal.updateIntent = nil
        snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
    }
}
