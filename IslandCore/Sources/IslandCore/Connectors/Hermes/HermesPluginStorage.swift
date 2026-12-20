import CryptoKit
import Darwin
import Foundation

public typealias HermesPluginStorageError = ManagedPluginStorageError
typealias HermesPluginStorageVolume = ManagedPluginStorageVolume
typealias HermesPluginStorageVolumeInspector = ManagedPluginVolumeInspector
typealias HermesPluginStorageIdentity = ManagedPluginStorageIdentity
typealias HermesPluginStorageDirectory = ManagedPluginDirectory

struct HermesPluginStorageBinding: Codable, Equatable, Hashable, Sendable {
    let schema: Int
    let connector: String
    let profile: String
    let volume: HermesPluginStorageVolume
    let base: HermesPluginStorageIdentity
    let payload: HermesPluginStorageIdentity
    let generation: UUID
    var link: HermesPluginStorageIdentity?
}

struct HermesPluginStorageLocation {
    static let recordName = "location.json"
    static let journalName = "transaction.json"
    static let maximumRecordBytes = 64 * 1_024
    static let temporaryName = ".dev-island-relocation"
    let profile: URL
    let discoveryURL: URL
    let directory: HermesPluginStorageDirectory?
    let binding: HermesPluginStorageBinding?
    let record: ManagedConfigFile.Snapshot?
    let journalFingerprint: ManagedConfigFile.ReadFingerprint?
    let base: HermesPluginStorageDirectory?
    let volumeInspector: HermesPluginStorageVolumeInspector

    struct Fingerprint: Equatable, Hashable, Codable, Sendable {
        let directory: HermesPluginStorageIdentity?
        let binding: HermesPluginStorageBinding?
        let record: ManagedConfigFile.ReadFingerprint?
        let journal: ManagedConfigFile.ReadFingerprint?
    }

    var fingerprint: Fingerprint {
        Fingerprint(directory: directory?.identity, binding: binding, record: record?.readFingerprint,
            journal: journalFingerprint)
    }
    var isExternal: Bool { binding != nil }
    var payloadURL: URL { directory?.url ?? discoveryURL }

    static func profileURL(_ configURL: URL) -> URL {
        configURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    }

    static func baseName(profile: URL) -> String {
        let digest = SHA256.hash(data: Data(profile.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return "DevIsland-Hermes-" + String(digest.prefix(24))
    }

    static func resolve(configURL: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live) throws -> Self {
        let profile = profileURL(configURL)
        let pluginsURL = profile.appendingPathComponent("plugins", isDirectory: true)
        let discovery = pluginsURL.appendingPathComponent("dev-island", isDirectory: true)
        var info = stat()
        if lstat(pluginsURL.path, &info) != 0 {
            guard errno == ENOENT else { throw HermesPluginStorageError.unsafeLocation }
            return Self(profile: profile, discoveryURL: discovery, directory: nil, binding: nil, record: nil, journalFingerprint: nil, base: nil, volumeInspector: volumeInspector)
        }
        let plugins = try HermesPluginStorageDirectory(pluginsURL)
        guard !ManagedConfigFile.pathEntryExists(at: pluginsURL.appendingPathComponent(temporaryName)) else {
            throw HermesPluginStorageError.recoveryRequired
        }
        if fstatat(plugins.descriptor, "dev-island", &info, AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw HermesPluginStorageError.unsafeLocation }
            return Self(profile: profile, discoveryURL: discovery, directory: nil, binding: nil, record: nil, journalFingerprint: nil, base: nil, volumeInspector: volumeInspector)
        }
        if info.st_mode & S_IFMT == S_IFDIR {
            let directory = try HermesPluginStorageDirectory(discovery)
            return Self(profile: profile, discoveryURL: discovery, directory: directory, binding: nil, record: nil, journalFingerprint: nil, base: nil, volumeInspector: volumeInspector)
        }
        guard info.st_mode & S_IFMT == S_IFLNK, info.st_uid == geteuid() else { throw HermesPluginStorageError.unsafeLocation }
        let link = HermesPluginStorageIdentity(info)
        let target = try readLink(in: plugins, name: "dev-island")
        guard target.path.hasPrefix("/"), target == target.standardizedFileURL,
              target.lastPathComponent == "dev-island",
              target.deletingLastPathComponent().lastPathComponent == baseName(profile: profile)
        else { throw HermesPluginStorageError.unsafeLocation }
        let volume = try volumeInspector(target)
        try volume.requireUsable(for: target)
        let base = try HermesPluginStorageDirectory(target.deletingLastPathComponent(), privateDirectory: true)
        let directory = try base.child("dev-island")
        guard let record = try base.snapshot(recordName, maximum: maximumRecordBytes), record.permissions == 0o600,
              (try? HookPackConfigEditor.strictJSONObject(record.data)) != nil,
              let binding = try? JSONDecoder().decode(HermesPluginStorageBinding.self, from: record.data),
              binding.schema == 1, binding.connector == "hermes", binding.profile == profile.path,
              binding.volume == volume, binding.base == base.identity, binding.payload == directory.identity,
              binding.link == link else { throw HermesPluginStorageError.unsafeLocation }
        guard let journal = try base.snapshot(journalName, maximum: HermesPluginStorageMigration.maximumJournalBytes), journal.permissions == 0o600,
              HermesPluginStorageMigration.journalMatchesLocation(journal.data, binding: binding, record: record.readFingerprint) else { throw HermesPluginStorageError.recoveryRequired }
        let location = Self(profile: profile, discoveryURL: discovery, directory: directory,
            binding: binding, record: record, journalFingerprint: journal.readFingerprint, base: base, volumeInspector: volumeInspector)
        try location.validateReady()
        return location
    }

    /// Ordinary reads and updates must still be outside a removal or recovery
    /// transaction at their final validation boundary.
    func validateReady() throws {
        try validate()
        if let base, let journalFingerprint {
            guard try base.snapshot(Self.journalName,
                maximum: HermesPluginStorageMigration.maximumJournalBytes)?.readFingerprint == journalFingerprint else {
                throw HermesPluginStorageError.recoveryRequired
            }
        }
    }

    func validate() throws {
        try directory?.validatePath()
        if let binding, let base, let record {
            let volume = try volumeInspector(payloadURL)
            try volume.requireUsable(for: payloadURL)
            guard volume == binding.volume else { throw HermesPluginStorageError.volumeUnavailable }
            try base.validatePath()
            guard try base.snapshot(Self.recordName, maximum: Self.maximumRecordBytes)?.readFingerprint == record.readFingerprint
            else { throw HermesPluginStorageError.configurationChanged }
            let plugins = try HermesPluginStorageDirectory(discoveryURL.deletingLastPathComponent())
            var info = stat()
            guard fstatat(plugins.descriptor, "dev-island", &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFLNK, info.st_uid == geteuid(),
                  HermesPluginStorageIdentity(info) == binding.link,
                  try Self.readLink(in: plugins, name: "dev-island") == payloadURL
            else { throw HermesPluginStorageError.configurationChanged }
        }
    }

    static func readLink(in directory: HermesPluginStorageDirectory, name: String) throws -> URL {
        try ManagedPluginStorageFiles.readLink(in: directory, name: name)
    }
}
