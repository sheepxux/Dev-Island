import Foundation

public struct LocalAgentHookRemovalResult: Equatable, Sendable {
    public let removedSources: [String]

    public var removedCount: Int { removedSources.count }
    public var wasNoOp: Bool { removedSources.isEmpty }
}

public enum LocalAgentHookMaintenanceError: LocalizedError, Equatable, Sendable {
    case couldNotPrepare(source: String)
    case configurationChanged(source: String, rollbackConflicts: [String])
    case writeFailed(source: String, rollbackConflicts: [String])

    public var requiresManualReview: Bool {
        switch self {
        case .couldNotPrepare:
            false
        case .configurationChanged(_, let conflicts), .writeFailed(_, let conflicts):
            !conflicts.isEmpty
        }
    }

    public var errorDescription: String? {
        switch self {
        case .couldNotPrepare(let source):
            return "Couldn't safely read the \(source) configuration. No changes were made."
        case .configurationChanged(let source, let conflicts):
            if conflicts.isEmpty {
                return "The \(source) configuration changed during disconnect. Earlier changes were restored."
            }
            return "The \(source) configuration changed during disconnect. Review \(conflicts.joined(separator: ", ")) manually."
        case .writeFailed(let source, let conflicts):
            if conflicts.isEmpty {
                return "Couldn't disconnect \(source). Earlier changes were restored."
            }
            return "Couldn't disconnect \(source). Review \(conflicts.joined(separator: ", ")) manually."
        }
    }
}

/// Cross-file maintenance for the registry-driven local Agent integrations.
/// Every edit is prepared before the first write. A later failure rolls back
/// only files that still equal our planned bytes, so an external edit is never
/// overwritten merely to simulate transactionality across separate files.
public enum LocalAgentHookMaintenance {
    public static func hasManagedHooks() -> Bool {
        LocalAgentRegistry.all.contains {
            LocalHooksInstaller($0).hasManagedEntries()
        }
    }

    @discardableResult
    public static func removeAllManagedHooks() throws -> LocalAgentHookRemovalResult {
        try removeAllManagedHooks(
            descriptors: LocalAgentRegistry.all,
            configURLsBySource: [:]
        )
    }

    // Internal injection points keep production behavior registry-driven while
    // allowing deterministic rollback/concurrent-edit tests in temporary dirs.
    @discardableResult
    static func removeAllManagedHooks(
        descriptors: [LocalAgentDescriptor],
        configURLsBySource: [String: URL],
        hermesVolumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live,
        openClawVolumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live,
        afterFileWrites: (() throws -> Void)? = nil,
        afterRollbackWrite: ((_ url: URL) throws -> Void)? = nil,
        beforeWrite: ((_ source: String, _ url: URL, _ index: Int) throws -> Void)? = nil
    ) throws -> LocalAgentHookRemovalResult {
        let descriptors = descriptors.filter {
            !isLinkedConfigOfUnconnectedAgent($0, url: configURLsBySource[$0.source] ?? $0.configURL)
        }
        let grouped = groupedTargets(
            descriptors: descriptors,
            configURLsBySource: configURLsBySource
        )
        var changes: [PreparedChange] = []
        var hermesLocations: [String: HermesPluginStorageLocation] = [:]
        var hermesConfigurations: [String: ManagedConfigFile.Snapshot] = [:]
        var hermesFiles: [String: [(URL, ManagedConfigFile.Snapshot)]] = [:]
        var openClawLocations: [String: OpenClawPluginStorageLocation] = [:]
        for descriptor in descriptors where descriptor.source == "openclaw" {
            let url = configURLsBySource[descriptor.source] ?? descriptor.configURL
            do {
                openClawLocations[descriptor.source] = try OpenClawPluginStorageLocation.externalLocation(
                    configURL: url, volumeInspector: openClawVolumeInspector)
            } catch { throw LocalAgentHookMaintenanceError.couldNotPrepare(source: descriptor.source) }
        }
        for descriptor in descriptors {
            guard case .hermesNativePlugin = descriptor.hookEntryStyle else { continue }
            let url = configURLsBySource[descriptor.source] ?? descriptor.configURL
            do {
                hermesLocations[descriptor.source] = try HermesPluginStorageLocation.resolve(configURL: url, volumeInspector: hermesVolumeInspector)
                hermesConfigurations[descriptor.source] = try ManagedConfigFile.snapshotIfExists(at: url)
            }
            catch { throw LocalAgentHookMaintenanceError.couldNotPrepare(source: descriptor.source) }
        }

        // Prepare every file first. No bytes have changed if any config is
        // unreadable, malformed around our marker, or structurally unsafe.
        for group in grouped {
            guard StandalonePluginFileEditor.pathEntryExists(at: group.url) else { continue }
            // A structured JSON/TOML config Dev Island never wrote is not part
            // of this transaction: a user's symlinked or shared dotfile for an
            // unconnected Agent must not block disconnecting the Agents that
            // are connected. Only a file that still carries one of our markers
            // has to be safe. Plugin-file and native-plugin owners keep their
            // own fail-closed preflight: a same-named foreign plugin reference
            // is reported, never silently skipped.
            let structuredEditorsOnly = group.targets.allSatisfy { target in
                switch target.descriptor.hookEntryStyle {
                case .hermesNativePlugin, .standaloneJavaScriptPlugin, .managedHookPack:
                    return false
                default:
                    return openClawLocations[target.descriptor.source] == nil
                }
            }
            if structuredEditorsOnly, !group.targets.contains(where: {
                LocalHooksInstaller($0.descriptor).hasManagedEntries(configURL: group.url)
            }) { continue }
            let original: Data
            let permissions: Int?
            let originalSnapshot: ManagedConfigFile.Snapshot
            let maximumBytes: Int
            let isStandalonePlugin = group.targets.contains {
                if case .standaloneJavaScriptPlugin = $0.descriptor.hookEntryStyle {
                    return true
                }
                return false
            }
            do {
                // A complete-file plugin cannot safely share one path with a
                // structured JSON/TOML editor (or another plugin owner).
                guard !isStandalonePlugin || group.targets.count == 1 else {
                    throw LocalAgentHookMaintenanceError.couldNotPrepare(
                        source: group.targets.first?.descriptor.source ?? "local Agent"
                    )
                }
                if isStandalonePlugin {
                    let snapshot = try StandalonePluginFileEditor.snapshot(at: group.url)
                    original = snapshot.data
                    permissions = snapshot.permissions
                    originalSnapshot = snapshot.fileSnapshot
                    maximumBytes = StandalonePluginFileEditor.maximumPluginBytes
                } else {
                    guard let snapshot = try ManagedConfigFile.snapshotIfExists(at: group.url) else {
                        throw LocalAgentHookMaintenanceError.couldNotPrepare(
                            source: group.targets.first?.descriptor.source ?? "local Agent"
                        )
                    }
                    original = snapshot.data
                    permissions = snapshot.permissions
                    originalSnapshot = snapshot
                    maximumBytes = ManagedConfigFile.maximumConfigBytes
                }
            } catch {
                let source = group.targets.first?.descriptor.source ?? "local Agent"
                IslandLogger.store.error("Couldn't snapshot local Hook configuration for \(source)")
                throw LocalAgentHookMaintenanceError.couldNotPrepare(source: source)
            }

            var updated: Data? = original
            var removedSources: [String] = []
            for target in group.targets {
                do {
                    guard let current = updated else {
                        throw LocalAgentHookMaintenanceError.couldNotPrepare(
                            source: target.descriptor.source
                        )
                    }
                    let prepared: PreparedHookUninstall
                    if let location = openClawLocations[target.descriptor.source], let binding = location.binding {
                        prepared = .replace(try OpenClawPluginPathEditor.prepareRemoval(from: current,
                            configURL: group.url, paths: binding.paths))
                    } else if case .hermesNativePlugin = target.descriptor.hookEntryStyle {
                        prepared = try HermesPluginInstaller.preparedConfigurationRemoval(from: current,
                            at: group.url, volumeInspector: hermesVolumeInspector).map(PreparedHookUninstall.replace) ?? .unchanged
                    } else {
                        prepared = try LocalHooksInstaller(target.descriptor).preparedUninstall(from: current, at: group.url)
                    }
                    switch prepared {
                    case .unchanged:
                        break
                    case .replace(let next):
                        updated = next
                        removedSources.append(target.descriptor.source)
                    case .removeFile:
                        updated = nil
                        removedSources.append(target.descriptor.source)
                    }
                } catch {
                    IslandLogger.store.error("Couldn't prepare local Hook removal for \(target.descriptor.source)")
                    throw LocalAgentHookMaintenanceError.couldNotPrepare(
                        source: target.descriptor.source
                    )
                }
            }

            guard updated != Optional(original) else { continue }
            var configChange = PreparedChange(
                url: group.url,
                original: original,
                updated: updated,
                permissions: permissions,
                originalSnapshot: originalSnapshot,
                maximumBytes: maximumBytes,
                sources: removedSources,
                isStandalonePlugin: isStandalonePlugin
            )
            configChange.hermesLocation = group.targets.compactMap { hermesLocations[$0.descriptor.source] }.first
            configChange.openClawLocation = group.targets.compactMap { openClawLocations[$0.descriptor.source] }.first
            changes.append(configChange)
        }

        // A hook pack's owned files sit beside its config edit in the same
        // transaction: prepared here, written and rolled back below like any
        // standalone plugin file. An unowned or unsafe file at a pack path
        // stops Disconnect All before the first write.
        for descriptor in descriptors where descriptor.managedHookPackRenderer != nil {
            if openClawLocations[descriptor.source] != nil { continue }
            let installer = LocalHooksInstaller(descriptor)
            let configURL = configURLsBySource[descriptor.source] ?? descriptor.configURL
            do {
                guard try installer.hasRemovableManagedHookPack(configURL: configURL) else { continue }
            } catch {
                throw LocalAgentHookMaintenanceError.couldNotPrepare(source: descriptor.source)
            }
            for fileURL in installer.managedHookPackFileURLs(configURL: configURL) {
                guard StandalonePluginFileEditor.pathEntryExists(at: fileURL) else { continue }
                do {
                    let snapshot = try StandalonePluginFileEditor.snapshot(at: fileURL)
                    guard try StandalonePluginFileEditor.shouldRemoveManagedFile(
                        from: snapshot.data,
                        at: fileURL,
                        marker: installer.managedFileMarker
                    ) else { continue }
                    changes.append(PreparedChange(
                        url: fileURL,
                        original: snapshot.data,
                        updated: nil,
                        permissions: snapshot.permissions,
                        originalSnapshot: snapshot.fileSnapshot,
                        maximumBytes: StandalonePluginFileEditor.maximumPluginBytes,
                        sources: [descriptor.source],
                        isStandalonePlugin: true
                    ))
                } catch {
                    IslandLogger.store.error("Couldn't prepare hook pack removal for \(descriptor.source)")
                    throw LocalAgentHookMaintenanceError.couldNotPrepare(source: descriptor.source)
                }
            }
        }

        // Native Hermes uses its active marker as a runtime revocation
        // boundary. Remove it before any configuration or source file and
        // restore it last if the multi-Agent transaction must roll back.
        var hermesMarkers: [PreparedChange] = []
        for descriptor in descriptors {
            guard case .hermesNativePlugin = descriptor.hookEntryStyle else { continue }
            let configURL = configURLsBySource[descriptor.source] ?? descriptor.configURL
            do {
                let location = hermesLocations[descriptor.source]!
                let files = try HermesPluginInstaller.removalFiles(configURL: configURL, volumeInspector: hermesVolumeInspector)
                    + HermesPluginStorageRemoval.additionalFiles(location)
                hermesFiles[descriptor.source] = files
                for (fileURL, snapshot) in files {
                    var change = PreparedChange(url: fileURL, original: snapshot.data, updated: nil,
                        permissions: snapshot.permissions, originalSnapshot: snapshot,
                        maximumBytes: fileURL.deletingLastPathComponent().lastPathComponent == "__pycache__"
                            ? 512 * 1_024 : HermesPluginInstaller.maximumFileBytes,
                        sources: [descriptor.source], isStandalonePlugin: true)
                    change.hermesLocation = location
                    change.hermesDirectory = fileURL.deletingLastPathComponent() == location.payloadURL
                        ? location.directory : try location.directory?.child("__pycache__", privateDirectory: false)
                    if fileURL.lastPathComponent == HermesPluginInstaller.activeFile {
                        hermesMarkers.append(change)
                    } else { changes.append(change) }
                }
            } catch {
                throw LocalAgentHookMaintenanceError.couldNotPrepare(source: descriptor.source)
            }
        }
        changes.insert(contentsOf: hermesMarkers, at: 0)

        for (source, location) in openClawLocations {
            try location.validateReady()
            for name in OpenClawPluginStorageLocation.fileNames {
                guard let snapshot = location.files[name] else { throw LocalAgentHookMaintenanceError.couldNotPrepare(source: source) }
                var change = PreparedChange(url: location.payload.url.appendingPathComponent(name), original: snapshot.data,
                    updated: nil, permissions: snapshot.permissions, originalSnapshot: snapshot,
                    maximumBytes: StandalonePluginFileEditor.maximumPluginBytes, sources: [source], isStandalonePlugin: true)
                change.openClawLocation = location; change.openClawDirectory = location.payload
                if name == "observer.mjs" { changes.insert(change, at: 0) } else { changes.append(change) }
            }
        }

        // Persist the external uninstall intent before retiring its marker or
        // changing any Agent. A process crash can then finish this exact intent.
        var hermesMutations: [String: HermesPluginStorageRemoval.Mutation] = [:]
        var openClawMutations: [String: OpenClawPluginStorageRemoval.Mutation] = [:]
        for (source, location) in openClawLocations {
            do {
                guard let configuration = location.configuration else {
                    throw OpenClawPluginStorageError.configurationChanged
                }
                let updated = changes.first(where: { $0.url == location.configURL })?.updated ?? configuration.data
                openClawMutations[source] = try OpenClawPluginStorageRemoval.begin(location: location,
                    configuration: configuration, updatedConfiguration: updated)
            } catch {
                let conflicts = rollback([], hermesMutations: hermesMutations, openClawMutations: openClawMutations, afterRollbackWrite: afterRollbackWrite)
                throw LocalAgentHookMaintenanceError.writeFailed(source: source, rollbackConflicts: Array(Set(conflicts + [source])))
            }
        }
        for (source, location) in hermesLocations where location.isExternal {
            let configURL = configURLsBySource[source] ?? LocalAgentDescriptor.hermes.configURL
            let original = hermesConfigurations[source]
            let updated = changes.first(where: { $0.url == configURL })?.updated ?? original?.data
            do {
                hermesMutations[source] = try HermesPluginStorageRemoval.begin(location,
                    configURL: configURL, configuration: original, updatedConfiguration: updated,
                    files: hermesFiles[source] ?? [])
            } catch {
                var conflicts = rollback([], hermesMutations: hermesMutations, openClawMutations: openClawMutations, afterRollbackWrite: afterRollbackWrite)
                if !conflicts.contains(source) { conflicts.append(source) }
                throw LocalAgentHookMaintenanceError.writeFailed(source: source, rollbackConflicts: conflicts)
            }
        }

        var written: [WrittenChange] = []
        for (index, change) in changes.enumerated() {
            let source = change.sources.first ?? "local Agent"
            do {
                try beforeWrite?(source, change.url, index)
                if let mutation = hermesMutation(for: change, in: hermesMutations) {
                    try HermesPluginStorageRemoval.validatePending(mutation)
                }
                if let mutation = openClawMutation(for: change, in: openClawMutations) {
                    try OpenClawPluginStorageRemoval.validatePending(mutation)
                }
                try change.hermesLocation?.validate()
                try change.openClawLocation?.validateLocation()
                let committedSnapshot: ManagedConfigFile.Snapshot?
                if let directory = change.openClawDirectory ?? change.hermesDirectory {
                    if let updated = change.updated {
                        committedSnapshot = try directory.write(updated, name: change.url.lastPathComponent,
                            expecting: change.originalSnapshot, permissions: change.permissions ?? 0o600,
                            maximum: change.maximumBytes)
                    } else {
                        try directory.remove(change.url.lastPathComponent, expecting: change.originalSnapshot,
                            maximum: change.maximumBytes)
                        committedSnapshot = nil
                    }
                } else if let updated = change.updated {
                    committedSnapshot = try HookConfigEditor.writeData(
                        updated,
                        to: change.url,
                        expecting: .snapshot(change.originalSnapshot),
                        permissions: change.permissions,
                        maximumBytes: change.maximumBytes
                    )
                } else {
                    try ManagedConfigFile.remove(
                        at: change.url,
                        expecting: change.originalSnapshot,
                        maximumBytes: change.maximumBytes
                    )
                    committedSnapshot = nil
                }
                written.append(WrittenChange(
                    change: change,
                    committedSnapshot: committedSnapshot
                ))
            } catch ManagedConfigFile.FileError.configurationChanged {
                let conflicts = rollback(written, hermesMutations: hermesMutations, openClawMutations: openClawMutations, afterRollbackWrite: afterRollbackWrite)
                throw LocalAgentHookMaintenanceError.configurationChanged(
                    source: source,
                    rollbackConflicts: conflicts
                )
            } catch {
                IslandLogger.store.error("Couldn't write local Hook removal for \(source)")
                let conflicts = rollback(written, hermesMutations: hermesMutations, openClawMutations: openClawMutations, afterRollbackWrite: afterRollbackWrite)
                throw LocalAgentHookMaintenanceError.writeFailed(
                    source: source,
                    rollbackConflicts: conflicts
                )
            }
        }

        // File rollback is finished. The already durable intent now owns
        // monotonic cleanup; an interruption never resurrects the plugin.
        do { try afterFileWrites?() }
        catch {
            throw LocalAgentHookMaintenanceError.writeFailed(source: openClawMutations.isEmpty ? "hermes" : "openclaw",
                rollbackConflicts: Array(hermesMutations.keys) + Array(openClawMutations.keys))
        }
        for (source, mutation) in hermesMutations {
            do { try HermesPluginStorageRemoval.complete(mutation) }
            catch { throw LocalAgentHookMaintenanceError.writeFailed(source: source, rollbackConflicts: [source]) }
        }
        for (source, mutation) in openClawMutations {
            do { try OpenClawPluginStorageRemoval.complete(mutation) }
            catch { throw LocalAgentHookMaintenanceError.writeFailed(source: source, rollbackConflicts: [source]) }
        }

        // Every write committed. An emptied pack directory is removed last;
        // it holds no bytes to roll back and a non-empty one is left alone.
        for descriptor in descriptors where descriptor.managedHookPackRenderer != nil
            && changes.contains(where: { $0.sources.contains(descriptor.source) }) && openClawLocations[descriptor.source] == nil {
            LocalHooksInstaller(descriptor).removeManagedHookPackDirectoryIfEmpty(
                configURL: configURLsBySource[descriptor.source] ?? descriptor.configURL
            )
        }

        for (source, location) in hermesLocations where changes.contains(where: { $0.sources.contains(source) }) {
            HermesPluginStorageRemoval.removeLocalLeftovers(location)
        }

        var removedSources: [String] = []
        for source in changes.flatMap(\.sources) where !removedSources.contains(source) {
            removedSources.append(source)
        }
        return LocalAgentHookRemovalResult(removedSources: removedSources)
    }

    /// Dev Island never writes through a link, so a config linked in from
    /// elsewhere (a dotfiles folder) with none of our files or markers beside
    /// it belongs to an Agent that was never connected. It is not part of the
    /// removal and must not stop it for the Agents that are connected. Once
    /// anything of ours is there, the fail-closed preflight applies as before.
    private static func isLinkedConfigOfUnconnectedAgent(_ descriptor: LocalAgentDescriptor, url: URL) -> Bool {
        switch descriptor.hookEntryStyle {
        case .hermesNativePlugin, .managedHookPack: break
        default: return false
        }
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK else { return false }
        return !LocalHooksInstaller(descriptor).hasManagedEntries(configURL: url)
    }

    private struct Target {
        let descriptor: LocalAgentDescriptor
    }

    private struct TargetGroup {
        let url: URL
        var targets: [Target]
    }

    private struct PreparedChange {
        let url: URL
        let original: Data
        let updated: Data?
        let permissions: Int?
        let originalSnapshot: ManagedConfigFile.Snapshot
        let maximumBytes: Int
        let sources: [String]
        let isStandalonePlugin: Bool
        var hermesLocation: HermesPluginStorageLocation? = nil
        var hermesDirectory: HermesPluginStorageDirectory? = nil
        var openClawLocation: OpenClawPluginStorageLocation? = nil
        var openClawDirectory: ManagedPluginDirectory? = nil
    }

    private struct WrittenChange {
        let change: PreparedChange
        let committedSnapshot: ManagedConfigFile.Snapshot?
    }

    private static func groupedTargets(
        descriptors: [LocalAgentDescriptor],
        configURLsBySource: [String: URL]
    ) -> [TargetGroup] {
        var groups: [TargetGroup] = []
        for descriptor in descriptors {
            let url = configURLsBySource[descriptor.source] ?? descriptor.configURL
            if let index = groups.firstIndex(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
                groups[index].targets.append(Target(descriptor: descriptor))
            } else {
                groups.append(TargetGroup(url: url, targets: [Target(descriptor: descriptor)]))
            }
        }
        return groups
    }

    private static func hermesMutation(for change: PreparedChange,
                                       in mutations: [String: HermesPluginStorageRemoval.Mutation]) -> HermesPluginStorageRemoval.Mutation? {
        mutations.values.first { mutation in
            change.url == mutation.configURL || (change.hermesLocation?.isExternal == true
                && change.hermesLocation?.payloadURL == mutation.location.payloadURL)
        }
    }

    private static func rollback(_ changes: [WrittenChange],
                                 hermesMutations: [String: HermesPluginStorageRemoval.Mutation],
                                 openClawMutations: [String: OpenClawPluginStorageRemoval.Mutation],
                                 afterRollbackWrite: ((_ url: URL) throws -> Void)?) -> [String] {
        var conflicts: [String] = []
        var restored: [URL: ManagedConfigFile.Snapshot] = [:]
        for written in changes.reversed() {
            let change = written.change
            do {
                try change.hermesLocation?.validate()
                if let mutation = openClawMutation(for: change, in: openClawMutations) {
                    restored[change.url] = try OpenClawPluginStorageRemoval.restore(mutation, at: change.url,
                        data: change.original, expecting: written.committedSnapshot, permissions: change.permissions,
                        maximumBytes: change.maximumBytes, directory: change.openClawDirectory)
                    do { try afterRollbackWrite?(change.url) }
                    catch { return Array(Set(conflicts + changes.flatMap { $0.change.sources }
                        + Array(hermesMutations.keys) + Array(openClawMutations.keys))).sorted() }
                    continue
                }
                if let mutation = hermesMutation(for: change, in: hermesMutations) {
                    restored[change.url] = try HermesPluginStorageRemoval.restore(mutation, at: change.url,
                        data: change.original, expecting: written.committedSnapshot,
                        permissions: change.permissions, maximumBytes: change.maximumBytes,
                        directory: change.hermesDirectory)
                    // A throwing fixture models process loss after the restore
                    // committed, before any later restore or intent cancellation.
                    do { try afterRollbackWrite?(change.url) }
                    catch { return Array(Set(conflicts + changes.flatMap { $0.change.sources } + Array(hermesMutations.keys) + Array(openClawMutations.keys))).sorted() }
                    continue
                }
                if let directory = change.hermesDirectory {
                    restored[change.url] = try directory.write(change.original, name: change.url.lastPathComponent,
                        expecting: written.committedSnapshot, permissions: change.permissions ?? 0o600,
                        maximum: change.maximumBytes)
                    continue
                }
                let expected: ManagedConfigFile.ExpectedState
                if let committed = written.committedSnapshot {
                    expected = .snapshot(committed)
                } else {
                    expected = .absent
                }
                restored[change.url] = try HookConfigEditor.writeData(
                    change.original,
                    to: change.url,
                    expecting: expected,
                    permissions: change.permissions,
                    maximumBytes: change.maximumBytes
                )
            } catch {
                conflicts.append(contentsOf: change.sources)
            }
        }
        for (source, mutation) in hermesMutations {
            do { try HermesPluginStorageRemoval.cancel(mutation, restored: restored) }
            catch { if !conflicts.contains(source) { conflicts.append(source) } }
        }
        for (source, mutation) in openClawMutations {
            do { try OpenClawPluginStorageRemoval.cancel(mutation, restored: restored) }
            catch { if !conflicts.contains(source) { conflicts.append(source) } }
        }
        return conflicts
    }

    private static func openClawMutation(for change: PreparedChange,
        in mutations: [String: OpenClawPluginStorageRemoval.Mutation]) -> OpenClawPluginStorageRemoval.Mutation? {
        mutations.values.first { mutation in
            change.url == mutation.location.configURL || change.openClawLocation?.payload.url == mutation.location.payload.url
        }
    }
}
