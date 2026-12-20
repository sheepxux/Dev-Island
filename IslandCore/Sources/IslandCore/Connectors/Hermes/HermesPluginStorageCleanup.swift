import Darwin
import Foundation

/// A single external tombstone closes the final journal-delete/rmdir gap.
/// Unknown empty directories are never adopted without this identity binding.
enum HermesPluginStorageCleanup {
    struct Record: Codable, Sendable {
        let schema: Int
        let profile: String
        let volume: HermesPluginStorageVolume
        let base: HermesPluginStorageIdentity
        let configuration: ManagedConfigFile.ReadFingerprint?
        let result: HermesPluginStorageMigration.Result
        let journalFingerprint: ManagedConfigFile.ReadFingerprint
    }
    static let maximumBytes = 16 * 1_024
    static func name(profile: URL) -> String { "." + HermesPluginStorageLocation.baseName(profile: profile) + ".cleanup.json" }

    static func read(parent: HermesPluginStorageDirectory, configURL: URL,
                     volume: HermesPluginStorageVolume) throws -> (Record, ManagedConfigFile.Snapshot)? {
        let profile = HermesPluginStorageLocation.profileURL(configURL)
        guard let snapshot = try parent.snapshot(name(profile: profile), maximum: maximumBytes) else { return nil }
        _ = try HookPackConfigEditor.strictJSONObject(snapshot.data)
        guard snapshot.permissions == 0o600,
              let record = try? JSONDecoder().decode(Record.self, from: snapshot.data),
              record.schema == 1, record.profile == profile.path, record.volume == volume,
              record.result == .recovered || record.result == .removed,
              try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint == record.configuration else {
            throw HermesPluginStorageError.recoveryRequired
        }
        let baseURL = parent.url.appendingPathComponent(HermesPluginStorageLocation.baseName(profile: profile))
        if ManagedConfigFile.pathEntryExists(at: baseURL) {
            let base = try HermesPluginStorageDirectory(baseURL, privateDirectory: true)
            guard base.identity == record.base,
                  Set(try base.names()).isSubset(of: [HermesPluginStorageLocation.journalName]) else {
                throw HermesPluginStorageError.recoveryRequired
            }
        }
        return (record, snapshot)
    }

    static func finalize(base: HermesPluginStorageDirectory, journal: HermesPluginStorageMigration.Journal,
                         journalSnapshot: ManagedConfigFile.Snapshot, configURL: URL,
                         volumeInspector: HermesPluginStorageVolumeInspector,
                         result: HermesPluginStorageMigration.Result) throws {
        let parent = try HermesPluginStorageDirectory(base.url.deletingLastPathComponent())
        let profile = HermesPluginStorageLocation.profileURL(configURL)
        guard try base.names() == [HermesPluginStorageLocation.journalName] else { throw HermesPluginStorageError.recoveryRequired }
        let record = Record(schema: 1, profile: profile.path, volume: journal.volume, base: base.identity,
            configuration: journal.configuration, result: result, journalFingerprint: journalSnapshot.readFingerprint)
        let snapshot = try parent.write(JSONEncoder().encode(record), name: name(profile: profile), maximum: maximumBytes)
        try finish(record, snapshot: snapshot, parent: parent, configURL: configURL,
            volumeInspector: volumeInspector, journalSnapshot: journalSnapshot)
    }

    static func finish(_ record: Record, snapshot: ManagedConfigFile.Snapshot,
                       parent: HermesPluginStorageDirectory, configURL: URL,
                       volumeInspector: HermesPluginStorageVolumeInspector,
                       journalSnapshot: ManagedConfigFile.Snapshot? = nil) throws {
        let volume = try volumeInspector(parent.url)
        try volume.requireUsable(for: parent.url)
        guard volume == record.volume, let checked = try read(parent: parent, configURL: configURL, volume: volume),
              checked.1.readFingerprint == snapshot.readFingerprint else { throw HermesPluginStorageError.recoveryRequired }
        let baseName = HermesPluginStorageLocation.baseName(profile: HermesPluginStorageLocation.profileURL(configURL))
        if ManagedConfigFile.pathEntryExists(at: parent.url.appendingPathComponent(baseName)) {
            let base = try parent.child(baseName)
            guard base.identity == record.base else { throw HermesPluginStorageError.recoveryRequired }
            if let remaining = try base.snapshot(HermesPluginStorageLocation.journalName,
                maximum: HermesPluginStorageMigration.maximumJournalBytes) {
                guard remaining.readFingerprint == record.journalFingerprint,
                      journalSnapshot == nil || remaining.readFingerprint == journalSnapshot?.readFingerprint else {
                    throw HermesPluginStorageError.recoveryRequired
                }
                try base.remove(HermesPluginStorageLocation.journalName, expecting: remaining,
                    maximum: HermesPluginStorageMigration.maximumJournalBytes)
            }
        }
        try HermesPluginStorageMigration.removeDirectory(baseName, parent: parent, expecting: record.base)
        try parent.remove(name(profile: HermesPluginStorageLocation.profileURL(configURL)), expecting: snapshot, maximum: maximumBytes)
    }
}
