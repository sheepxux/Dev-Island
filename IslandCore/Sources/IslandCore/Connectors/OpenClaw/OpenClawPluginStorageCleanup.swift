import Foundation

enum OpenClawPluginStorageCleanup {
    struct Record: Codable, Sendable {
        let schema: Int
        let connector: String
        let profile: String
        let volume: ManagedPluginStorageVolume
        let base: ManagedPluginStorageIdentity
        let configuration: ManagedConfigFile.ReadFingerprint
        let control: ManagedConfigFile.ReadFingerprint
        let result: OpenClawPluginStorageMigration.Result
    }
    static let maximumBytes = 16 * 1_024
    static func name(_ configURL: URL) -> String {
        "." + OpenClawPluginStorageLocation.baseName(profile: OpenClawPluginStorageLocation.profileURL(configURL)) + ".cleanup.json"
    }
    static func read(parent: ManagedPluginDirectory, configURL: URL,
                     volume: ManagedPluginStorageVolume) throws -> (Record, ManagedConfigFile.Snapshot)? {
        guard let snapshot = try parent.snapshot(name(configURL), maximum: maximumBytes) else { return nil }
        guard snapshot.permissions == 0o600, (try? HookPackConfigEditor.strictJSONObject(snapshot.data)) != nil,
              let record = try? JSONDecoder().decode(Record.self, from: snapshot.data),
              record.schema == 1, record.connector == "openclaw",
              record.profile == OpenClawPluginStorageLocation.profileURL(configURL).path,
              record.volume == volume, record.result != .moved,
              try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint == record.configuration else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        return (record, snapshot)
    }
    static func finalize(journal: OpenClawPluginStorageMigration.Journal, snapshot: ManagedConfigFile.Snapshot,
                         base: ManagedPluginDirectory, configURL: URL, volumeInspector: ManagedPluginVolumeInspector,
                         result: OpenClawPluginStorageMigration.Result) throws {
        guard try base.names() == [OpenClawPluginStorageLocation.journalName],
              let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        let parent = try ManagedPluginDirectory(base.url.deletingLastPathComponent())
        let record = Record(schema: 1, connector: "openclaw", profile: journal.binding.profile,
            volume: journal.binding.volume, base: base.identity, configuration: configuration.readFingerprint,
            control: snapshot.readFingerprint, result: result)
        let control = try parent.write(OpenClawPluginStorageLocation.encoded(record), name: name(configURL), maximum: maximumBytes)
        try finish(record, snapshot: control, parent: parent, configURL: configURL, volumeInspector: volumeInspector)
    }
    static func finish(_ record: Record, snapshot: ManagedConfigFile.Snapshot, parent: ManagedPluginDirectory,
                       configURL: URL, volumeInspector: ManagedPluginVolumeInspector) throws {
        let volume = try volumeInspector(parent.url)
        try volume.requireUsable(for: parent.url)
        guard volume == record.volume,
              let (_, current) = try read(parent: parent, configURL: configURL, volume: volume),
              current.readFingerprint == snapshot.readFingerprint else { throw OpenClawPluginStorageError.recoveryRequired }
        try ManagedPluginStorageFiles.removeControlledDirectory(OpenClawPluginStorageLocation.baseName(
            profile: OpenClawPluginStorageLocation.profileURL(configURL)), parent: parent, identity: record.base,
            controlName: OpenClawPluginStorageLocation.journalName, control: record.control,
            maximumBytes: OpenClawPluginStorageMigration.maximumJournalBytes)
        try parent.remove(name(configURL), expecting: snapshot, maximum: maximumBytes)
    }
}
