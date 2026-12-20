import CryptoKit
import Darwin
import Foundation

/// Records removal authority before the multi-Agent transaction changes any
/// file. Recovery completes that removal; it never revives the archived plugin.
enum HermesPluginStorageRemoval {
    struct File: Codable, Sendable {
        let name: String
        let fingerprint: ManagedConfigFile.ReadFingerprint
    }
    struct Restoration: Codable, Sendable {
        let temporaryName: String
        let staged: ManagedConfigFile.ReadFingerprint
        let displaced: ManagedConfigFile.ReadFingerprint?
    }
    struct Intent: Codable, Sendable {
        let schema: Int
        let configuration: ManagedConfigFile.ReadFingerprint?
        let configurationChanges: Bool
        let updatedConfigurationDigest: Data?
        let configurationPermissions: Int?
        let files: [File]
        let cacheDirectory: HermesPluginStorageIdentity?
        var restorations: [String: Restoration] = [:]
    }
    final class Mutation {
        let location: HermesPluginStorageLocation
        let configURL: URL
        let originalJournal: ManagedConfigFile.Snapshot
        var pendingJournal: ManagedConfigFile.Snapshot
        var intent: Intent

        init(location: HermesPluginStorageLocation, configURL: URL,
             originalJournal: ManagedConfigFile.Snapshot, pendingJournal: ManagedConfigFile.Snapshot, intent: Intent) {
            self.location = location; self.configURL = configURL
            self.originalJournal = originalJournal; self.pendingJournal = pendingJournal; self.intent = intent
        }
    }

    static func additionalFiles(_ location: HermesPluginStorageLocation) throws -> [(URL, ManagedConfigFile.Snapshot)] {
        guard location.isExternal, let payload = location.directory else { return [] }
        let names = try payload.names()
        guard Set(names).isSubset(of: Set(HermesNativePlugin.fileNames + ["__pycache__"])) else {
            throw HermesPluginStorageError.unsafeLocation
        }
        return try cacheFiles(payload, names: names)
    }

    /// The bytecode Hermes's own Python writes beside `__init__.py`. Only
    /// these names, in this number and size, are recognised as that cache.
    static func cacheFiles(_ payload: HermesPluginStorageDirectory, names: [String]) throws -> [(URL, ManagedConfigFile.Snapshot)] {
        guard names.contains("__pycache__") else { return [] }
        let cache = try payload.child("__pycache__", privateDirectory: false)
        let namesInCache = try cache.names()
        guard namesInCache.count <= 8 else { throw HermesPluginStorageError.unsafeLocation }
        return try namesInCache.map { name in
            guard validCacheName(name),
                  let snapshot = try cache.snapshot(name, maximum: 512 * 1_024), snapshot.permissions & 0o022 == 0 else {
                throw HermesPluginStorageError.unsafeLocation
            }
            return (cache.url.appendingPathComponent(name), snapshot)
        }
    }

    /// A directory that holds nothing but that cache: what a disconnect
    /// leaves once Hermes has loaded the plugin. It is not a foreign plugin.
    static func holdsOnlyCache(_ payload: HermesPluginStorageDirectory) -> Bool {
        guard let names = try? payload.names(), names == ["__pycache__"] else { return false }
        return (try? cacheFiles(payload, names: names)) != nil
    }

    /// After a local disconnect has committed: the cache of the source that
    /// was just removed, then the emptied directories. Best effort, with
    /// nothing to roll back; a directory holding anything else is left as
    /// it is, and `holdsOnlyCache` covers whatever stays behind.
    static func removeLocalLeftovers(_ location: HermesPluginStorageLocation) {
        guard !location.isExternal, let payload = location.directory,
              let names = try? payload.names() else { return }
        if !names.isEmpty {
            guard names == ["__pycache__"], let files = try? cacheFiles(payload, names: names),
                  let cache = try? payload.child("__pycache__", privateDirectory: false) else { return }
            for (url, snapshot) in files {
                guard (try? cache.remove(url.lastPathComponent, expecting: snapshot, maximum: 512 * 1_024)) != nil else { return }
            }
            guard (try? HermesPluginStorageMigration.removeDirectory("__pycache__", parent: payload, expecting: cache.identity)) != nil
            else { return }
        }
        // `rmdir` takes only an empty directory and never follows a link.
        _ = payload.url.path.withCString { rmdir($0) }
    }

    static func begin(_ location: HermesPluginStorageLocation, configURL: URL,
                      configuration: ManagedConfigFile.Snapshot?, updatedConfiguration: Data?,
                      files: [(URL, ManagedConfigFile.Snapshot)]) throws -> Mutation {
        guard location.isExternal, let base = location.base, let payload = location.directory,
              let binding = location.binding, let record = location.record else {
            throw HermesPluginStorageError.unsafeLocation
        }
        try location.validateReady()
        var (journal, original) = try HermesPluginStorageMigration.readJournal(base)
        guard journal.completed, !journal.removing, journal.binding == binding,
              journal.base == base.identity, journal.profile == location.profile.path,
              journal.volume == binding.volume, journal.recordFingerprint == record.readFingerprint,
              try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint == configuration?.readFingerprint,
              configuration == nil || updatedConfiguration != nil else {
            throw HermesPluginStorageError.configurationChanged
        }
        let cache = (try payload.names()).contains("__pycache__")
            ? try payload.child("__pycache__", privateDirectory: false) : nil
        let captured: [File] = try files.map { url, snapshot in
            let name: String
            let parent: HermesPluginStorageDirectory
            if url.deletingLastPathComponent() == payload.url {
                name = url.lastPathComponent; parent = payload
                guard HermesNativePlugin.fileNames.contains(name) else { throw HermesPluginStorageError.unsafeLocation }
            } else if let cache, url.deletingLastPathComponent() == cache.url {
                name = "__pycache__/" + url.lastPathComponent; parent = cache
                guard validCacheName(url.lastPathComponent) else { throw HermesPluginStorageError.unsafeLocation }
            } else { throw HermesPluginStorageError.unsafeLocation }
            guard try parent.snapshot(url.lastPathComponent, maximum: maximum(name))?.readFingerprint == snapshot.readFingerprint
            else { throw HermesPluginStorageError.configurationChanged }
            return File(name: name, fingerprint: snapshot.readFingerprint)
        }
        guard captured.count <= 11, Set(captured.map(\.name)).count == captured.count else {
            throw HermesPluginStorageError.unsafeLocation
        }
        let changes = updatedConfiguration != configuration?.data
        let intent = Intent(schema: 1, configuration: configuration?.readFingerprint,
            configurationChanges: changes,
            updatedConfigurationDigest: changes ? updatedConfiguration.map { Data(SHA256.hash(data: $0)) } : nil,
            configurationPermissions: configuration?.permissions, files: captured, cacheDirectory: cache?.identity)
        journal.removing = true
        journal.completed = false
        journal.configuration = configuration?.readFingerprint
        journal.removalIntent = intent
        let pending = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
            expecting: original, maximum: HermesPluginStorageMigration.maximumJournalBytes)
        return Mutation(location: location, configURL: configURL, originalJournal: original,
                        pendingJournal: pending, intent: intent)
    }

    static func validatePending(_ mutation: Mutation) throws {
        try mutation.location.validate()
        guard let base = mutation.location.base,
              try base.snapshot(HermesPluginStorageLocation.journalName,
                maximum: HermesPluginStorageMigration.maximumJournalBytes)?.readFingerprint == mutation.pendingJournal.readFingerprint else {
            throw HermesPluginStorageError.configurationChanged
        }
    }

    /// Record the exact staged inode before the existing atomic write boundary
    /// installs it. Recovery can identify both sides of an interrupted swap.
    static func restore(_ mutation: Mutation, at url: URL, data: Data,
                        expecting: ManagedConfigFile.Snapshot?, permissions: Int?, maximumBytes: Int,
                        directory: HermesPluginStorageDirectory?) throws -> ManagedConfigFile.Snapshot {
        try validatePending(mutation)
        let name: String
        if url == mutation.configURL { name = "configuration" }
        else if let file = mutation.intent.files.first(where: {
            mutation.location.payloadURL.appendingPathComponent($0.name) == url
        }) { name = file.name }
        else { throw HermesPluginStorageError.recoveryRequired }
        let capture: (String, ManagedConfigFile.Snapshot) throws -> Void = { temporaryName, staged in
            try validatePending(mutation)
            guard let base = mutation.location.base else { throw HermesPluginStorageError.recoveryRequired }
            var (journal, snapshot) = try HermesPluginStorageMigration.readJournal(base)
            guard snapshot.readFingerprint == mutation.pendingJournal.readFingerprint,
                  mutation.intent.restorations[name] == nil else {
                throw HermesPluginStorageError.configurationChanged
            }
            var intent = mutation.intent
            intent.restorations[name] = Restoration(temporaryName: temporaryName,
                staged: staged.readFingerprint, displaced: expecting?.readFingerprint)
            journal.removalIntent = intent
            mutation.pendingJournal = try base.write(JSONEncoder().encode(journal),
                name: HermesPluginStorageLocation.journalName, expecting: snapshot,
                maximum: HermesPluginStorageMigration.maximumJournalBytes)
            mutation.intent = intent
        }
        let expected = expecting.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent
        if let directory {
            try directory.validatePath()
            return try ManagedConfigFile.replace(data, in: directory.descriptor, name: url.lastPathComponent,
                url: url, expecting: expected, permissions: permissions, maximumBytes: maximumBytes,
                stagedForCommit: capture)
        }
        return try ManagedConfigFile.replace(data, at: url, expecting: expected, permissions: permissions,
            maximumBytes: maximumBytes, stagedForCommit: capture)
    }

    /// Rollback calls this only after its file writes finish. Newly restored
    /// inodes must come from that exact rollback, never from a same-bytes guess.
    static func cancel(_ mutation: Mutation, restored: [URL: ManagedConfigFile.Snapshot]) throws {
        let location = mutation.location
        guard let base = location.base, let payload = location.directory else { throw HermesPluginStorageError.recoveryRequired }
        try location.validate()
        let expectedConfiguration = restored[mutation.configURL]?.readFingerprint ?? mutation.intent.configuration
        guard try ManagedConfigFile.snapshotIfExists(at: mutation.configURL)?.readFingerprint == expectedConfiguration,
              try base.snapshot(HermesPluginStorageLocation.journalName,
                maximum: HermesPluginStorageMigration.maximumJournalBytes)?.readFingerprint == mutation.pendingJournal.readFingerprint else {
            throw HermesPluginStorageError.recoveryRequired
        }
        let cache = mutation.intent.cacheDirectory != nil ? try payload.child("__pycache__", privateDirectory: false) : nil
        guard cache?.identity == mutation.intent.cacheDirectory else { throw HermesPluginStorageError.recoveryRequired }
        let expectedTop = Set(mutation.intent.files.filter { !$0.name.contains("/") }.map(\.name))
            .union(cache == nil ? [] : ["__pycache__"])
        let cacheNames = try cache?.names() ?? []
        let expectedCacheNames = mutation.intent.files.filter { $0.name.hasPrefix("__pycache__/") }
            .map { String($0.name.dropFirst("__pycache__/".count)) }.sorted()
        guard Set(try payload.names()) == expectedTop, cacheNames == expectedCacheNames else {
            throw HermesPluginStorageError.recoveryRequired
        }
        for file in mutation.intent.files {
            let parent = file.name.hasPrefix("__pycache__/") ? cache! : payload
            let leaf = URL(fileURLWithPath: file.name).lastPathComponent
            let url = parent.url.appendingPathComponent(leaf)
            let expected = restored[url]?.readFingerprint ?? file.fingerprint
            guard try parent.snapshot(leaf, maximum: maximum(file.name))?.readFingerprint == expected else {
                throw HermesPluginStorageError.recoveryRequired
            }
        }
        _ = try base.write(mutation.originalJournal.data, name: HermesPluginStorageLocation.journalName,
            expecting: mutation.pendingJournal, maximum: HermesPluginStorageMigration.maximumJournalBytes)
    }

    static func complete(_ mutation: Mutation) throws {
        guard let base = mutation.location.base else { throw HermesPluginStorageError.recoveryRequired }
        let (journal, snapshot) = try HermesPluginStorageMigration.readJournal(base)
        guard snapshot.readFingerprint == mutation.pendingJournal.readFingerprint else {
            throw HermesPluginStorageError.configurationChanged
        }
        try finish(journal, journalSnapshot: snapshot, base: base, configURL: mutation.configURL,
                   volumeInspector: mutation.location.volumeInspector)
    }

    static func validateConfiguration(journal: HermesPluginStorageMigration.Journal,
                                      base: HermesPluginStorageDirectory, configURL: URL) throws {
        let intent = try validatedIntent(journal)
        let current = try ManagedConfigFile.snapshotIfExists(at: configURL)
        if current?.readFingerprint == journal.configuration || current?.readFingerprint == intent.configuration { return }
        if let current, let restored = intent.restorations["configuration"],
           restored.staged.matchesRenamed(current.readFingerprint) { return }
        // The planned replacement may have committed immediately before a
        // crash. It is retained as-is; only an exact original is ever edited.
        guard intent.configurationChanges, let current,
              current.permissions == intent.configurationPermissions,
              Data(SHA256.hash(data: current.data)) == intent.updatedConfigurationDigest else {
            throw HermesPluginStorageError.configurationChanged
        }
    }

    private static func validatedIntent(_ journal: HermesPluginStorageMigration.Journal) throws -> Intent {
        guard journal.removing, !journal.completed, let intent = journal.removalIntent,
              intent.schema == 1, intent.files.count <= 11,
              Set(intent.files.map(\.name)).count == intent.files.count,
              Set(intent.restorations.keys).isSubset(of: Set(intent.files.map(\.name) + ["configuration"])),
              intent.restorations.allSatisfy({ name, restoration in
                  let leaf = URL(fileURLWithPath: name).lastPathComponent
                  // The actual configuration leaf is checked against configURL before use.
                  return HermesPluginStorageDirectory.isLeaf(restoration.temporaryName)
                    && restoration.temporaryName.hasPrefix(name == "configuration" ? "." : "." + leaf + ".dev-island.")
                    && restoration.temporaryName.contains(".dev-island.")
                    && restoration.temporaryName.hasSuffix(".tmp")
              }),
              intent.files.allSatisfy({ file in
                  if HermesNativePlugin.fileNames.contains(file.name) { return true }
                  guard file.name.hasPrefix("__pycache__/") else { return false }
                  return validCacheName(String(file.name.dropFirst("__pycache__/".count)))
              }) else {
            throw HermesPluginStorageError.recoveryRequired
        }
        return intent
    }

    private static func validCacheName(_ name: String) -> Bool {
        name.range(of: "^__init__\\.cpython-31[1-4](\\.opt-[012])?\\.pyc$", options: .regularExpression) != nil
    }
    private static func maximum(_ name: String) -> Int {
        name.hasPrefix("__pycache__/") ? 512 * 1_024 : HermesPluginInstaller.maximumFileBytes
    }

    static func finish(_ initialJournal: HermesPluginStorageMigration.Journal, journalSnapshot initialSnapshot: ManagedConfigFile.Snapshot,
                       base: HermesPluginStorageDirectory, configURL: URL,
                       volumeInspector: HermesPluginStorageVolumeInspector) throws {
        var journal = initialJournal
        var journalSnapshot = initialSnapshot
        let intent = try validatedIntent(journal)
        let payloadURL = base.url.appendingPathComponent("dev-island", isDirectory: true)
        let plugins = try HermesPluginStorageDirectory(URL(fileURLWithPath: journal.profile).appendingPathComponent("plugins"))
        guard let link = journal.binding.link else { throw HermesPluginStorageError.recoveryRequired }
        func validate() throws {
            try base.validatePath()
            try plugins.validatePath()
            let volume = try volumeInspector(base.url)
            try volume.requireUsable(for: base.url)
            try HermesPluginStorageMigration.validateJournal(journal, base: base, configURL: configURL, volume: volume)
            guard try base.snapshot(HermesPluginStorageLocation.journalName,
                maximum: HermesPluginStorageMigration.maximumJournalBytes)?.readFingerprint == journalSnapshot.readFingerprint else {
                throw HermesPluginStorageError.configurationChanged
            }
            if let record = try base.snapshot(HermesPluginStorageLocation.recordName,
                                              maximum: HermesPluginStorageLocation.maximumRecordBytes) {
                guard record.readFingerprint == journal.recordFingerprint else { throw HermesPluginStorageError.configurationChanged }
            }
            let linkNames = ["dev-island", HermesPluginStorageMigration.linkQuarantineName("dev-island", identity: link)]
            var existingLinks = 0
            for name in linkNames where ManagedConfigFile.pathEntryExists(at: plugins.url.appendingPathComponent(name)) {
                var information = stat()
                guard fstatat(plugins.descriptor, name, &information, AT_SYMLINK_NOFOLLOW) == 0,
                      information.st_mode & S_IFMT == S_IFLNK, information.st_uid == geteuid(),
                      HermesPluginStorageIdentity(information) == link,
                      try HermesPluginStorageLocation.readLink(in: plugins, name: name) == payloadURL else {
                    throw HermesPluginStorageError.configurationChanged
                }
                existingLinks += 1
            }
            guard existingLinks <= 1 else { throw HermesPluginStorageError.configurationChanged }
        }
        try validate()
        if let restoration = intent.restorations["configuration"] {
            guard restoration.temporaryName.hasPrefix("." + configURL.lastPathComponent + ".dev-island.") else {
                throw HermesPluginStorageError.recoveryRequired
            }
            let temporaryURL = configURL.deletingLastPathComponent().appendingPathComponent(restoration.temporaryName)
            if let snapshot = try ManagedConfigFile.snapshotIfExists(at: temporaryURL) {
                guard restoration.staged.matchesRenamed(snapshot.readFingerprint)
                    || restoration.displaced?.matchesRenamed(snapshot.readFingerprint) == true else {
                    throw HermesPluginStorageError.configurationChanged
                }
                try validate()
                try ManagedConfigFile.remove(at: temporaryURL, expecting: snapshot)
            }
        }
        if ManagedConfigFile.pathEntryExists(at: payloadURL) {
            let payload = try base.child("dev-island")
            guard payload.identity == journal.binding.payload else { throw HermesPluginStorageError.configurationChanged }
            let payloadTemporaries = intent.restorations.filter { $0.key != "configuration" && !$0.key.contains("/") }
                .map { $0.value.temporaryName }
            var allowedTop = Set(intent.files.filter { !$0.name.contains("/") }.map(\.name) + payloadTemporaries)
            if let cacheIdentity = intent.cacheDirectory {
                allowedTop.formUnion(["__pycache__", HermesPluginStorageMigration.directoryQuarantineName("__pycache__", identity: cacheIdentity)])
            }
            guard Set(try payload.names()).isSubset(of: allowedTop) else { throw HermesPluginStorageError.recoveryRequired }
            if ManagedConfigFile.pathEntryExists(at: payload.url.appendingPathComponent("__pycache__")) {
                let cache = try payload.child("__pycache__", privateDirectory: false)
                let cacheNames = intent.files.filter { $0.name.hasPrefix("__pycache__/") }
                    .map { URL(fileURLWithPath: $0.name).lastPathComponent }
                let cacheTemporaries = intent.restorations.filter { $0.key.hasPrefix("__pycache__/") }
                    .map { $0.value.temporaryName }
                guard cache.identity == intent.cacheDirectory,
                      Set(try cache.names()).isSubset(of: Set(cacheNames + cacheTemporaries)) else {
                    throw HermesPluginStorageError.recoveryRequired
                }
            }
            for (name, restoration) in intent.restorations where name != "configuration" {
                let parent: HermesPluginStorageDirectory
                if name.hasPrefix("__pycache__/") {
                    guard ManagedConfigFile.pathEntryExists(at: payload.url.appendingPathComponent("__pycache__")) else { continue }
                    parent = try payload.child("__pycache__", privateDirectory: false)
                    guard parent.identity == intent.cacheDirectory else { throw HermesPluginStorageError.configurationChanged }
                } else { parent = payload }
                if let snapshot = try parent.snapshot(restoration.temporaryName, maximum: maximum(name)) {
                    guard restoration.staged.matchesRenamed(snapshot.readFingerprint)
                        || restoration.displaced?.matchesRenamed(snapshot.readFingerprint) == true else {
                        throw HermesPluginStorageError.configurationChanged
                    }
                    try validate()
                    try parent.remove(restoration.temporaryName, expecting: snapshot, maximum: maximum(name))
                }
            }
            func remove(_ file: File) throws {
                try validate()
                let parent: HermesPluginStorageDirectory
                if file.name.hasPrefix("__pycache__/") {
                    guard ManagedConfigFile.pathEntryExists(at: payload.url.appendingPathComponent("__pycache__")) else { return }
                    parent = try payload.child("__pycache__", privateDirectory: false)
                    guard parent.identity == intent.cacheDirectory else { throw HermesPluginStorageError.configurationChanged }
                } else { parent = payload }
                let name = URL(fileURLWithPath: file.name).lastPathComponent
                if let snapshot = try parent.snapshot(name, maximum: maximum(file.name)) {
                    guard snapshot.readFingerprint == file.fingerprint
                        || intent.restorations[file.name]?.staged.matchesRenamed(snapshot.readFingerprint) == true
                    else { throw HermesPluginStorageError.configurationChanged }
                    try parent.remove(name, expecting: snapshot, maximum: maximum(file.name))
                }
            }
            for file in intent.files where file.name == HermesPluginInstaller.activeFile { try remove(file) }
            try validate()
            try finishConfiguration(intent, configURL: configURL)
            for file in intent.files where file.name != HermesPluginInstaller.activeFile { try remove(file) }
            if ManagedConfigFile.pathEntryExists(at: payload.url.appendingPathComponent("__pycache__")) {
                let cache = try payload.child("__pycache__", privateDirectory: false)
                guard cache.identity == intent.cacheDirectory, try cache.names().isEmpty else { throw HermesPluginStorageError.recoveryRequired }
            }
            if let cacheIdentity = intent.cacheDirectory {
                try validate()
                try HermesPluginStorageMigration.removeDirectory("__pycache__", parent: payload, expecting: cacheIdentity)
            }
            guard try payload.names().isEmpty else { throw HermesPluginStorageError.recoveryRequired }
        }
        try validate()
        try HermesPluginStorageMigration.removeDirectory("dev-island", parent: base, expecting: journal.binding.payload)
        try validate()
        try finishConfiguration(intent, configURL: configURL)
        try validate()
        let configuration = try ManagedConfigFile.snapshotIfExists(at: configURL)?.readFingerprint
        if configuration != journal.configuration {
            journal.configuration = configuration
            journalSnapshot = try base.write(JSONEncoder().encode(journal), name: HermesPluginStorageLocation.journalName,
                expecting: journalSnapshot, maximum: HermesPluginStorageMigration.maximumJournalBytes)
        }
        try validate()
        try HermesPluginStorageMigration.removeLink("dev-island", parent: plugins, expecting: link, target: payloadURL)
        try validate()
        if ManagedConfigFile.pathEntryExists(at: base.url.appendingPathComponent("archive")) {
            let archive = try base.child("archive")
            guard archive.identity == journal.archiveDirectory,
                  Set(try archive.names()).isSubset(of: Set(journal.files.map(\.archiveName))) else {
                throw HermesPluginStorageError.recoveryRequired
            }
            for file in journal.files {
                if let snapshot = try archive.snapshot(file.archiveName, maximum: 512 * 1_024) {
                    guard snapshot.readFingerprint == file.archiveFingerprint else { throw HermesPluginStorageError.recoveryRequired }
                    try validate()
                    try archive.remove(file.archiveName, expecting: snapshot, maximum: 512 * 1_024)
                }
            }
        }
        try validate()
        try HermesPluginStorageMigration.removeDirectory("archive", parent: base, expecting: journal.archiveDirectory)
        try validate()
        if let record = try base.snapshot(HermesPluginStorageLocation.recordName, maximum: HermesPluginStorageLocation.maximumRecordBytes) {
            guard record.readFingerprint == journal.recordFingerprint else { throw HermesPluginStorageError.recoveryRequired }
            try base.remove(HermesPluginStorageLocation.recordName, expecting: record, maximum: HermesPluginStorageLocation.maximumRecordBytes)
        }
        try HermesPluginStorageCleanup.finalize(base: base, journal: journal, journalSnapshot: journalSnapshot,
            configURL: configURL, volumeInspector: volumeInspector, result: .removed)
    }

    private static func finishConfiguration(_ intent: Intent, configURL: URL) throws {
        guard intent.configurationChanges else { return }
        guard let current = try ManagedConfigFile.snapshotIfExists(at: configURL) else {
            throw HermesPluginStorageError.configurationChanged
        }
        if current.permissions == intent.configurationPermissions,
           Data(SHA256.hash(data: current.data)) == intent.updatedConfigurationDigest { return }
        guard current.readFingerprint == intent.configuration
            || intent.restorations["configuration"]?.staged.matchesRenamed(current.readFingerprint) == true
        else { throw HermesPluginStorageError.configurationChanged }
        let legacyRemoved = try YamlHookConfigEditor.preparedUninstall(from: current.data, at: configURL,
            marker: HermesPluginInstaller.legacyMarker) ?? current.data
        let updated = try HermesPluginConfigEditor.removingPluginID(from: legacyRemoved)
        guard Data(SHA256.hash(data: updated)) == intent.updatedConfigurationDigest else {
            throw HermesPluginStorageError.configurationChanged
        }
        _ = try HookConfigEditor.writeData(updated, to: configURL, expecting: .snapshot(current),
            permissions: current.permissions, maximumBytes: ManagedConfigFile.maximumConfigBytes)
    }
}
