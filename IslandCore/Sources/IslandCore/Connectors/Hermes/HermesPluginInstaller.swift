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
        let url = configURL ?? LocalAgentDescriptor.hermes.configURL
        do {
            try requireSafeDirectories(configURL: url)
            let expected = HermesNativePlugin.render(port: LocalHooksInstaller.defaultPort)
            for name in HermesNativePlugin.fileNames {
                guard let bytes = expected[name],
                      let snapshot = try ManagedConfigFile.snapshotIfExists(at: fileURL(name, configURL: url), maximumBytes: maximumFileBytes),
                      snapshot.data == bytes, snapshot.permissions == 0o600 else { return false }
            }
            if let config = try ManagedConfigFile.snapshotIfExists(at: url) {
                try HermesPluginConfigEditor.validate(config.data)
                guard try YamlHookConfigEditor.preparedUninstall(from: config.data, at: url, marker: legacyMarker) == nil else { return false }
            }
            return true
        } catch { return false }
    }

    public static func isEnabled(configURL: URL? = nil) -> Bool {
        let url = configURL ?? LocalAgentDescriptor.hermes.configURL
        guard isInstalled(configURL: url),
              let bytes = try? ManagedConfigFile.snapshotIfExists(at: url)?.data else { return false }
        return (try? HermesPluginConfigEditor.isEnabled(bytes)) == true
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
        return HermesNativePlugin.fileNames.contains {
            StandalonePluginFileEditor.containsManagedEntries(at: fileURL($0, configURL: configURL), marker: HermesNativePlugin.managedMarker)
        }
    }

    /// Returns whether the source or activation marker changed, invalidating
    /// an observer already loaded by Hermes. Config-only migration does not.
    @discardableResult
    static func install(
        configURL: URL,
        port: Int,
        beforeWrite: ((_ url: URL, _ index: Int) throws -> Void)? = nil
    ) throws -> Bool {
        try requireSafeDirectories(configURL: configURL)
        let config = try ManagedConfigFile.snapshotIfExists(at: configURL)
        let originals = try ownedSnapshots(configURL: configURL)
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
            plans.append(Change(url: fileURL(name, configURL: configURL), original: original, data: bytes, maximumBytes: maximumFileBytes, permissions: 0o600))
        }
        var written: [(Change, ManagedConfigFile.Snapshot)] = []
        do {
            for (index, plan) in plans.enumerated() {
                try beforeWrite?(plan.url, index)
                try requireSafeDirectories(configURL: configURL)
                let snapshot = try HookConfigEditor.writeData(plan.data, to: plan.url,
                    expecting: plan.original.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent,
                    permissions: plan.permissions, maximumBytes: plan.maximumBytes)
                written.append((plan, snapshot))
            }
            // Even a files-only repair must not race a vendor enable/revoke
            // or unrelated config edit and report a misleading ready state.
            let current = try ManagedConfigFile.snapshotIfExists(at: configURL)
            guard current?.data == migrated, current?.permissions == config?.permissions else {
                throw ManagedConfigFile.FileError.configurationChanged(configURL)
            }
            for name in HermesNativePlugin.fileNames {
                let url = fileURL(name, configURL: configURL)
                guard let current = try ManagedConfigFile.snapshotIfExists(at: url, maximumBytes: maximumFileBytes),
                      current.data == rendered[name], current.permissions == 0o600 else {
                    throw ManagedConfigFile.FileError.configurationChanged(url)
                }
            }
        } catch {
            var conflict = false
            for (plan, committed) in written.reversed() {
                do {
                    if let original = plan.original {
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
            $0.url == fileURL("__init__.py", configURL: configURL)
                || $0.url == fileURL(activeFile, configURL: configURL)
        }
    }

    static func preparedConfigurationRemoval(from data: Data, at url: URL) throws -> Data? {
        let snapshots = try ownedSnapshots(configURL: url)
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
    static func removalFiles(configURL: URL) throws -> [(URL, ManagedConfigFile.Snapshot)] {
        let snapshots = try ownedSnapshots(configURL: configURL)
        return ([activeFile] + HermesNativePlugin.fileNames.filter { $0 != activeFile }).compactMap { name in
            snapshots[name].map { (fileURL(name, configURL: configURL), $0) }
        }
    }

    private struct Change {
        let url: URL
        let original: ManagedConfigFile.Snapshot?
        let data: Data
        let maximumBytes: Int
        let permissions: Int
    }

    private static func ownedSnapshots(configURL: URL) throws -> [String: ManagedConfigFile.Snapshot] {
        try requireSafeDirectories(configURL: configURL)
        var snapshots: [String: ManagedConfigFile.Snapshot] = [:]
        for name in HermesNativePlugin.fileNames {
            if let snapshot = try ManagedConfigFile.snapshotIfExists(at: fileURL(name, configURL: configURL), maximumBytes: maximumFileBytes) {
                guard isOwned(snapshot.data, name: name) else { throw InstallError.ownershipConflict }
                snapshots[name] = snapshot
            }
        }
        let directory = directoryURL(configURL: configURL)
        if snapshots.isEmpty, ManagedConfigFile.pathEntryExists(at: directory),
           !(try FileManager.default.contentsOfDirectory(atPath: directory.path)).isEmpty {
            throw InstallError.ownershipConflict
        }
        return snapshots
    }

    private static func isOwned(_ data: Data, name: String) -> Bool {
        let prefix = (name == activeFile ? "" : "# ") + HermesNativePlugin.managedMarker + " v1\n"
        return data.starts(with: Data(prefix.utf8))
    }

    private static func requireSafeDirectories(configURL: URL) throws {
        let directory = directoryURL(configURL: configURL)
        for url in [directory.deletingLastPathComponent(), directory] {
            var info = stat()
            if lstat(url.path, &info) != 0 {
                guard errno == ENOENT else { throw InstallError.ownershipConflict }
                continue
            }
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o022 == 0 else {
                throw InstallError.ownershipConflict
            }
        }
    }
}
