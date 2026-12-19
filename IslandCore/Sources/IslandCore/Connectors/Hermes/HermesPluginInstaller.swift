import Darwin
import Foundation

/// Prepares only Dev Island's default-profile native observer. The official
/// Hermes enable command is a separate, explicit activation action.
public enum HermesPluginInstaller {
    public enum InstallError: LocalizedError {
        case ownershipConflict
        case rollbackRequired
        public var errorDescription: String? {
            switch self {
            case .ownershipConflict: "The Hermes plugin contains files or settings Dev Island cannot safely own. Review the default profile before connecting."
            case .rollbackRequired: "The Hermes plugin changed during rollback. External changes were preserved; review the default profile."
            }
        }
    }

    public static func isInstalled(configURL: URL? = nil) -> Bool {
        isInstalled(configURL: configURL ?? LocalAgentDescriptor.hermes.configURL, volumeInspector: HermesPluginStorageVolume.live)
    }

    static func isInstalled(configURL url: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector) -> Bool {
        do {
            let location = try HermesPluginStorageLocation.resolve(configURL: url, volumeInspector: volumeInspector)
            guard let directory = location.directory else { return false }
            let expected = HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort)
            for name in HermesNativePlugin.fileNames {
                guard let bytes = expected[name],
                      let snapshot = try directory.snapshot(name),
                      snapshot.data == bytes, snapshot.permissions == 0o600 else { return false }
            }
            if let config = try ManagedConfigFile.snapshotIfExists(at: url) {
                try HermesPluginConfigEditor.validate(config.data)
                guard try YamlHookConfigEditor.preparedUninstall(from: config.data, at: url, marker: legacyMarker) == nil else { return false }
            }
            try location.validateReady()
            return true
        } catch { return false }
    }

    public static func isEnabled(configURL: URL? = nil) -> Bool {
        isEnabled(configURL: configURL ?? LocalAgentDescriptor.hermes.configURL, volumeInspector: HermesPluginStorageVolume.live)
    }

    static func isEnabled(configURL url: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector) -> Bool {
        guard isInstalled(configURL: url, volumeInspector: volumeInspector),
              let bytes = try? ManagedConfigFile.snapshotIfExists(at: url)?.data else { return false }
        return (try? HermesPluginConfigEditor.isEnabled(bytes)) == true
    }

    struct ReadCompatibleObserverFingerprint: Equatable, Hashable, Codable, Sendable {
        let location: HermesPluginStorageLocation.Fingerprint
        let configuration: ManagedConfigFile.ReadFingerprint
        let files: [ManagedConfigFile.ReadFingerprint]
    }

    /// Read compatibility is separate from the latest-source installation UI.
    /// Each admitted version is a complete exact three-file set, never a
    /// marker-prefix or a mixture of old code and a current activation file.
    static func readCompatibleEnabledFingerprint(configURL: URL? = nil, volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live) -> ReadCompatibleObserverFingerprint? {
        let url = configURL ?? LocalAgentDescriptor.hermes.configURL
        do {
            let location = try HermesPluginStorageLocation.resolve(configURL: url, volumeInspector: volumeInspector)
            guard let directory = location.directory else { return nil }
            guard let config = try ManagedConfigFile.snapshotIfExists(at: url),
                  try HermesPluginConfigEditor.isEnabled(config.data),
                  try YamlHookConfigEditor.preparedUninstall(from: config.data, at: url, marker: legacyMarker) == nil
            else { return nil }
            var snapshots: [ManagedConfigFile.Snapshot] = []
            for name in HermesNativePlugin.fileNames {
                guard let snapshot = try directory.snapshot(name),
                      snapshot.permissions == 0o600 else { return nil }
                snapshots.append(snapshot)
            }
            let versions = [HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort),
                            HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort),
                            HermesNativePluginReviewedObserverV2.render(port: LocalHooksInstaller.defaultPort)]
            guard versions.contains(where: { expected in
                zip(HermesNativePlugin.fileNames, snapshots).allSatisfy { expected[$0.0] == $0.1.data }
            }) else { return nil }
            let fingerprint = ReadCompatibleObserverFingerprint(location: location.fingerprint, configuration: config.readFingerprint,
                                                                files: snapshots.map(\.readFingerprint))
            // A version/config change during the multi-file read must not
            // produce a synthetic, mixed installation fingerprint.
            try location.validateReady()
            guard try ManagedConfigFile.snapshotIfExists(at: url)?.readFingerprint == fingerprint.configuration
            else { return nil }
            for (index, name) in HermesNativePlugin.fileNames.enumerated() {
                guard try directory.snapshot(name)?.readFingerprint == fingerprint.files[index] else { return nil }
            }
            try location.validateReady()
            return fingerprint
        } catch { return nil }
    }

    static let maximumFileBytes = StandalonePluginFileEditor.maximumPluginBytes
    static let legacyMarker = "/hooks/hermes"
    static let activeFile = ".dev-island-active"

    static func directoryURL(configURL: URL) -> URL {
        configURL.deletingLastPathComponent().appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent(HermesNativePlugin.pluginID, isDirectory: true)
    }

    static func fileURL(_ name: String, configURL: URL) -> URL {
        directoryURL(configURL: configURL).appendingPathComponent(name)
    }

    static func hasManagedEntries(configURL: URL) -> Bool {
        if YamlHookConfigEditor.containsManagedEntries(at: configURL, marker: legacyMarker) { return true }
        let discovery = HermesPluginStorageLocation.profileURL(configURL).appendingPathComponent("plugins/dev-island")
        var info = stat()
        // Presence is conservative, never mutation authority. A broken or
        // replaced locator must not offer a fresh internal installation.
        if lstat(discovery.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK { return true }
        if ManagedConfigFile.pathEntryExists(at: discovery.deletingLastPathComponent()
            .appendingPathComponent(HermesPluginStorageLocation.temporaryName)) { return true }
        guard let location = try? HermesPluginStorageLocation.resolve(configURL: configURL),
              let directory = location.directory else { return false }
        return HermesNativePlugin.fileNames.contains { name in
            guard let snapshot = try? directory.snapshot(name) else { return false }
            return isOwned(snapshot.data, name: name)
        }
    }

    /// Returns whether the source or activation marker changed, invalidating
    /// an observer already loaded by Hermes. Config-only migration does not.
    @discardableResult
    static func install(
        configURL: URL,
        port: Int,
        volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live,
        beforeWrite: ((_ url: URL, _ index: Int) throws -> Void)? = nil
    ) throws -> Bool {
        var location = try HermesPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
        if location.directory == nil {
            // A missing local installation may be prepared as before. An
            // external/missing-volume link never resolves to this branch.
            try FileManager.default.createDirectory(at: location.discoveryURL, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            location = try HermesPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
        }
        guard let directory = location.directory else { throw InstallError.ownershipConflict }
        let config = try ManagedConfigFile.snapshotIfExists(at: configURL)
        let originals = try ownedSnapshots(configURL: configURL, location: location)
        let ownsNative = !originals.isEmpty
        if let config, !ownsNative, try HermesPluginConfigEditor.containsPluginID(config.data) {
            throw InstallError.ownershipConflict
        }
        let migrated = try config.map {
            try YamlHookConfigEditor.preparedUninstall(from: $0.data, at: configURL, marker: legacyMarker) ?? $0.data
        }
        if let migrated { try HermesPluginConfigEditor.validate(migrated) }
        let rendered = HermesNativePlugin.render(port: port)
        guard Set(rendered.keys) == Set(HermesNativePlugin.fileNames) else { throw InstallError.ownershipConflict }
        var plans: [Change] = []
        // Removing legacy declarations is the first durable edit. A new
        // launcher also neutralizes callbacks retained by an old process.
        if let config, let migrated, config.data != migrated {
            plans.append(Change(url: configURL, original: config, data: migrated, maximumBytes: ManagedConfigFile.maximumConfigBytes, permissions: config.permissions))
        }
        // The runtime checks its source identity and activation marker on
        // every delivery. The new marker is committed after the code files.
        for name in HermesNativePlugin.fileNames.filter({ $0 != activeFile }) + [activeFile] {
            guard let bytes = rendered[name], isOwned(bytes, name: name), bytes.count <= maximumFileBytes else { throw InstallError.ownershipConflict }
            let original = originals[name]
            if original?.data == bytes && original?.permissions == 0o600 { continue } // Preserve live marker inode on no-op updates.
            plans.append(Change(url: directory.url.appendingPathComponent(name), original: original, data: bytes, maximumBytes: maximumFileBytes, permissions: 0o600))
        }
        var written: [(Change, ManagedConfigFile.Snapshot)] = []
        do {
            for (index, plan) in plans.enumerated() {
                try beforeWrite?(plan.url, index)
                try location.validateReady()
                let snapshot: ManagedConfigFile.Snapshot
                if plan.url.deletingLastPathComponent() == directory.url {
                    snapshot = try directory.write(plan.data, name: plan.url.lastPathComponent, expecting: plan.original)
                } else {
                    snapshot = try HookConfigEditor.writeData(plan.data, to: plan.url,
                        expecting: plan.original.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent,
                        permissions: plan.permissions, maximumBytes: plan.maximumBytes)
                }
                written.append((plan, snapshot))
            }
            // Even a files-only repair must not race a vendor enable/revoke
            // or unrelated config edit and report a misleading ready state.
            let current = try ManagedConfigFile.snapshotIfExists(at: configURL)
            guard current?.data == migrated, current?.permissions == config?.permissions else {
                throw ManagedConfigFile.FileError.configurationChanged(configURL)
            }
            for name in HermesNativePlugin.fileNames {
                let url = directory.url.appendingPathComponent(name)
                guard let current = try directory.snapshot(name),
                      current.data == rendered[name], current.permissions == 0o600 else {
                    throw ManagedConfigFile.FileError.configurationChanged(url)
                }
            }
            try location.validateReady()
        } catch {
            var conflict = false
            for (plan, committed) in written.reversed() {
                do {
                    try location.validateReady()
                    if plan.url.deletingLastPathComponent() == directory.url {
                        if let original = plan.original {
                            _ = try directory.write(original.data, name: plan.url.lastPathComponent, expecting: committed)
                        } else {
                            try directory.remove(plan.url.lastPathComponent, expecting: committed)
                        }
                    } else if let original = plan.original {
                        try HookConfigEditor.writeData(original.data, to: plan.url, expecting: .snapshot(committed),
                            permissions: original.permissions, maximumBytes: plan.maximumBytes)
                    } else {
                        try ManagedConfigFile.remove(at: plan.url, expecting: committed, maximumBytes: plan.maximumBytes)
                    }
                } catch { conflict = true }
            }
            if conflict { throw InstallError.rollbackRequired }
            throw error
        }
        return plans.contains {
            $0.url == directory.url.appendingPathComponent("__init__.py")
                || $0.url == directory.url.appendingPathComponent(activeFile)
        }
    }

    static func preparedConfigurationRemoval(from data: Data, at url: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live) throws -> Data? {
        let snapshots = try ownedSnapshots(configURL: url, location: HermesPluginStorageLocation.resolve(configURL: url, volumeInspector: volumeInspector))
        let legacyRemoved = try YamlHookConfigEditor.preparedUninstall(from: data, at: url, marker: legacyMarker) ?? data
        let result: Data
        if snapshots.isEmpty {
            // A coincidentally same-named vendor plugin is never ours.
            if try HermesPluginConfigEditor.containsPluginID(legacyRemoved) { throw InstallError.ownershipConflict }
            result = legacyRemoved
        } else {
            result = try HermesPluginConfigEditor.removingPluginID(from: legacyRemoved)
        }
        return result == data ? nil : result
    }

    /// All files are preflighted together before returning any removal work.
    /// The active marker is removed first, before config or Python code.
    static func removalFiles(configURL: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live) throws -> [(URL, ManagedConfigFile.Snapshot)] {
        let location = try HermesPluginStorageLocation.resolve(configURL: configURL, volumeInspector: volumeInspector)
        let snapshots = try ownedSnapshots(configURL: configURL, location: location)
        return ([activeFile] + HermesNativePlugin.fileNames.filter { $0 != activeFile }).compactMap { name in
            snapshots[name].map { (location.payloadURL.appendingPathComponent(name), $0) }
        }
    }

    private struct Change {
        let url: URL
        let original: ManagedConfigFile.Snapshot?
        let data: Data
        let maximumBytes: Int
        let permissions: Int
    }

    private static func ownedSnapshots(configURL: URL, location: HermesPluginStorageLocation) throws -> [String: ManagedConfigFile.Snapshot] {
        try location.validateReady()
        guard let directory = location.directory else { return [:] }
        var snapshots: [String: ManagedConfigFile.Snapshot] = [:]
        for name in HermesNativePlugin.fileNames {
            if let snapshot = try directory.snapshot(name) {
                guard isOwned(snapshot.data, name: name) else { throw InstallError.ownershipConflict }
                snapshots[name] = snapshot
            }
        }
        // Without one of our files the directory is someone else's, unless
        // all it holds is the cache Hermes's Python left of our old source.
        if snapshots.isEmpty, !(try directory.names()).isEmpty,
           !HermesPluginStorageRemoval.holdsOnlyCache(directory) {
            throw InstallError.ownershipConflict
        }
        try location.validateReady()
        return snapshots
    }

    private static func isOwned(_ data: Data, name: String) -> Bool {
        let prefix = (name == activeFile ? "" : "# ") + HermesNativePlugin.managedMarker + " v1\n"
        return data.starts(with: Data(prefix.utf8))
    }

}
