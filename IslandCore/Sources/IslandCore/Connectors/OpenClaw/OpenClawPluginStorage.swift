import CryptoKit
import Foundation

public typealias OpenClawPluginStorageError = ManagedPluginStorageError

struct OpenClawPluginStorageBinding: Codable, Equatable, Hashable, Sendable {
    let schema: Int
    let connector: String
    let profile: String
    let profileKey: String
    let volume: ManagedPluginStorageVolume
    let base: ManagedPluginStorageIdentity
    let scanner: ManagedPluginStorageIdentity
    let payload: ManagedPluginStorageIdentity
    let generation: UUID
    let buildIdentifier: String
    let paths: OpenClawPluginPathEditor.Paths
}

struct OpenClawPluginStorageLocation {
    enum Placement: String, Codable, Sendable { case local, external }
    struct Fingerprint: Equatable, Hashable, Codable, Sendable {
        let profileKey: String
        let binding: OpenClawPluginStorageBinding?
        let payload: ManagedPluginStorageIdentity
        let scanner: ManagedPluginStorageIdentity
        let configuration: ManagedConfigFile.ReadFingerprint?
        let record: ManagedConfigFile.ReadFingerprint?
        let control: ManagedConfigFile.ReadFingerprint?
        let files: [String: ManagedConfigFile.ReadFingerprint]
    }
    static let recordName = "location.json"
    static let journalName = "transaction.json"
    static let maximumRecordBytes = 64 * 1_024
    let profile: URL
    let payload: ManagedPluginDirectory
    let scannerParent: ManagedPluginDirectory
    let base: ManagedPluginDirectory?
    let binding: OpenClawPluginStorageBinding?
    let configuration: ManagedConfigFile.Snapshot?
    let record: ManagedConfigFile.Snapshot?
    let control: ManagedConfigFile.Snapshot?
    let files: [String: ManagedConfigFile.Snapshot]
    let configURL: URL
    let volumeInspector: ManagedPluginVolumeInspector

    var placement: Placement { binding == nil ? .local : .external }
    var isExternal: Bool { binding != nil }
    var generation: UUID? { binding?.generation }
    var profileKey: String { Self.profileKey(for: profile) }
    var runtimeRootURL: URL { profile.appendingPathComponent("hooks/dev-island/runtime", isDirectory: true) }
    var fingerprint: Fingerprint {
        Fingerprint(profileKey: profileKey, binding: binding, payload: payload.identity, scanner: scannerParent.identity,
            configuration: configuration?.readFingerprint, record: record?.readFingerprint, control: control?.readFingerprint,
            files: files.mapValues(\.readFingerprint))
    }

    static func profileURL(_ configURL: URL) -> URL {
        configURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    }
    static func profileKey(for profile: URL) -> String {
        String(SHA256.hash(data: Data(profile.path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24))
    }
    static func baseName(profile: URL) -> String { "DevIsland-OpenClaw-" + profileKey(for: profile) }
    static var fileNames: [String] { OpenClawHookPack.render(port: LocalHooksInstaller.defaultPort).files.map(\.name) }
    static func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    static func hasExternalReference(configURL: URL) -> Bool {
        guard let data = try? ManagedConfigFile.snapshotIfExists(at: configURL)?.data else { return false }
        if let references = try? OpenClawPluginPathEditor.references(data) {
            return (references.native + references.scanners).contains { $0.contains("DevIsland-OpenClaw-") }
        }
        return data.range(of: Data("DevIsland-OpenClaw-".utf8)) != nil
    }

    static func externalLocation(configURL: URL,
        volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) throws -> Self? {
        guard hasExternalReference(configURL: configURL) else { return nil }
        let location = try resolve(configURL: configURL, volumeInspector: volumeInspector)
        guard location.isExternal else { throw OpenClawPluginStorageError.unsafeLocation }
        return location
    }
    static func rendered(port: Int = LocalHooksInstaller.defaultPort) -> [String: Data] {
        Dictionary(uniqueKeysWithValues: OpenClawHookPack.render(port: port).files.map { ($0.name, $0.data) })
    }

    static func resolve(configURL: URL, volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) throws -> Self {
        let profile = profileURL(configURL)
        let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL)
        let references = try configuration.map { try OpenClawPluginPathEditor.references($0.data) }
        var candidates = Set<URL>()
        for value in references?.native ?? [] {
            let url = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
            if url.lastPathComponent == "dev-island", url.deletingLastPathComponent().lastPathComponent == "hooks",
               url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == baseName(profile: profile) {
                candidates.insert(url.deletingLastPathComponent().deletingLastPathComponent())
            }
        }
        for value in references?.scanners ?? [] {
            let url = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
            if url.lastPathComponent == "hooks", url.deletingLastPathComponent().lastPathComponent == baseName(profile: profile) {
                candidates.insert(url.deletingLastPathComponent())
            }
        }
        guard candidates.count <= 1 else { throw OpenClawPluginStorageError.unsafeLocation }
        if let external = candidates.first {
            let volume = try volumeInspector(external)
            try volume.requireUsable(for: external)
            let base = try ManagedPluginDirectory(external, privateDirectory: true)
            guard let record = try base.snapshot(recordName, maximum: maximumRecordBytes), record.permissions == 0o600,
                  (try? HookPackConfigEditor.strictJSONObject(record.data)) != nil,
                  let binding = try? JSONDecoder().decode(OpenClawPluginStorageBinding.self, from: record.data),
                  binding.schema == 1, binding.connector == "openclaw", binding.profile == profile.path,
                  binding.profileKey == profileKey(for: profile), binding.volume == volume, binding.base == base.identity,
                  binding.paths.originalNativePlugin == profile.appendingPathComponent("hooks/dev-island", isDirectory: true).path,
                  references?.native.filter({ $0.contains("DevIsland-OpenClaw-") }).allSatisfy({ $0 == binding.paths.nativePlugin }) == true,
                  references?.scanners.filter({ $0.contains("DevIsland-OpenClaw-") }).allSatisfy({ $0 == binding.paths.scannerParent }) == true,
                  let configuration, try OpenClawPluginPathEditor.matches(configuration.data, paths: binding.paths) else {
                throw OpenClawPluginStorageError.unsafeLocation
            }
            let scanner = try base.child("hooks"), payload = try scanner.child("dev-island")
            guard scanner.identity == binding.scanner, payload.identity == binding.payload,
                  try scanner.names() == ["dev-island"],
                  binding.paths.scannerParent == scanner.physicalPath, binding.paths.nativePlugin == payload.physicalPath,
                  let control = try base.snapshot(journalName, maximum: OpenClawPluginStorageMigration.maximumJournalBytes),
                  OpenClawPluginStorageMigration.matchesCompleted(control, binding: binding, record: record.readFingerprint) else {
                throw OpenClawPluginStorageError.recoveryRequired
            }
            let result = Self(profile: profile, payload: payload, scannerParent: scanner, base: base, binding: binding,
                configuration: configuration, record: record, control: control, files: try capturedFiles(payload, local: false),
                configURL: configURL, volumeInspector: volumeInspector)
            try result.validateReady()
            return result
        }
        // An invalid or foreign external tuple must not revive a leftover
        // local pack. It still represents external storage authority.
        guard !(references.map { ($0.native + $0.scanners).contains { $0.contains("DevIsland-OpenClaw-") } } ?? false) else {
            throw OpenClawPluginStorageError.unsafeLocation
        }
        return try localLocation(configURL: configURL, configuration: configuration, volumeInspector: volumeInspector)
    }

    /// Only an explicit move may retain this exact preconfigured destination
    /// scanner. Runtime discovery never treats a missing external base as local.
    static func localForMove(configURL: URL, scannerPath: String,
                             volumeInspector: @escaping ManagedPluginVolumeInspector) throws -> Self {
        guard let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL) else {
            throw OpenClawPluginStorageError.unsupportedInstallation
        }
        let references = try OpenClawPluginPathEditor.references(configuration.data)
        guard !references.native.contains(where: { $0.contains("DevIsland-OpenClaw-") }),
              references.scanners.filter({ $0.contains("DevIsland-OpenClaw-") }).allSatisfy({ $0 == scannerPath }) else {
            throw OpenClawPluginStorageError.unsafeLocation
        }
        return try localLocation(configURL: configURL, configuration: configuration, volumeInspector: volumeInspector)
    }
    private static func localLocation(configURL: URL, configuration: ManagedConfigFile.Snapshot?,
                                      volumeInspector: @escaping ManagedPluginVolumeInspector) throws -> Self {
        let profile = profileURL(configURL)
        let scanner = try ManagedPluginDirectory(profile.appendingPathComponent("hooks", isDirectory: true))
        let payload = try scanner.child("dev-island")
        let result = Self(profile: profile, payload: payload, scannerParent: scanner, base: nil, binding: nil,
            configuration: configuration, record: nil, control: nil, files: try capturedFiles(payload, local: true),
            configURL: configURL, volumeInspector: volumeInspector)
        try result.validateReady()
        return result
    }

    static func capturedFiles(_ directory: ManagedPluginDirectory, local: Bool) throws -> [String: ManagedConfigFile.Snapshot] {
        let names = try directory.names()
        guard Set(names) == Set(fileNames + (local && names.contains("runtime") ? ["runtime"] : [])) else {
            throw OpenClawPluginStorageError.unsupportedInstallation
        }
        if local, names.contains("runtime") { _ = try directory.child("runtime") }
        var result: [String: ManagedConfigFile.Snapshot] = [:]
        for name in fileNames {
            guard let file = try directory.snapshot(name), file.permissions == 0o600 else {
                throw OpenClawPluginStorageError.unsupportedInstallation
            }
            result[name] = file
        }
        let bytes = result.mapValues(\.data)
        guard reviewed(bytes) || (local && OpenClawReviewedLocalStoragePayload.matches(bytes)) else {
            throw OpenClawPluginStorageError.unsupportedInstallation
        }
        return result
    }

    static func reviewed(_ files: [String: Data]) -> Bool {
        OpenClawHookPack.reviewedStoragePayloads(port: LocalHooksInstaller.defaultPort).contains { $0 == files }
            || OpenClawReviewedPreQuestionPayload.matches(files)
    }

    func validateLocation() throws {
        try payload.validatePath(); try scannerParent.validatePath()
        if let base, let binding, let record {
            try base.validatePath()
            let volume = try volumeInspector(base.url)
            try volume.requireUsable(for: base.url)
            guard volume == binding.volume,
                  try base.snapshot(Self.recordName, maximum: Self.maximumRecordBytes)?.readFingerprint == record.readFingerprint,
                  try scannerParent.names() == ["dev-island"] else { throw OpenClawPluginStorageError.configurationChanged }
        }
    }

    func validateStorage() throws {
        try validateLocation()
        if let base, let control {
            try ManagedPluginStorageFiles.requireControl(in: base, name: Self.journalName,
                expected: control.readFingerprint, maximumBytes: OpenClawPluginStorageMigration.maximumJournalBytes)
        }
    }

    func validateReady() throws {
        try validateStorage()
        if let binding, let control {
            guard let journal = try? JSONDecoder().decode(OpenClawPluginStorageMigration.Journal.self, from: control.data) else {
                throw OpenClawPluginStorageError.recoveryRequired
            }
            let retired = try ManagedPluginDirectory(URL(fileURLWithPath: binding.paths.originalNativePlugin, isDirectory: true), privateDirectory: true)
            let names = try retired.names()
            guard retired.identity == journal.source, names.allSatisfy({ $0 == "runtime" }) else {
                throw OpenClawPluginStorageError.configurationChanged
            }
            if names.contains("runtime") { _ = try retired.child("runtime") }
        }
        guard try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint == configuration?.readFingerprint else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        for (name, snapshot) in files {
            guard try payload.snapshot(name)?.readFingerprint == snapshot.readFingerprint else {
                throw OpenClawPluginStorageError.configurationChanged
            }
        }
    }
}
