import CryptoKit
import Foundation

/// Persists uninstall authority before the shared multi-Agent transaction.
/// Recovery finishes that removal rather than reviving an old source archive.
enum OpenClawPluginStorageRemoval {
    struct Restoration: Codable, Sendable {
        let temporaryName: String
        let staged: ManagedConfigFile.ReadFingerprint
        let displaced: ManagedConfigFile.ReadFingerprint?
    }
    struct Intent: Codable, Sendable {
        let configuration: ManagedConfigFile.ReadFingerprint
        let updatedDigest: Data
        let permissions: Int
        let files: [String: ManagedConfigFile.ReadFingerprint]
        var restorations: [String: Restoration] = [:]
    }
    final class Mutation {
        let location: OpenClawPluginStorageLocation
        let originalJournal: ManagedConfigFile.Snapshot
        var pendingJournal: ManagedConfigFile.Snapshot
        var intent: Intent
        init(location: OpenClawPluginStorageLocation, original: ManagedConfigFile.Snapshot,
             pending: ManagedConfigFile.Snapshot, intent: Intent) {
            self.location = location; originalJournal = original; pendingJournal = pending; self.intent = intent
        }
    }
    static func begin(location: OpenClawPluginStorageLocation, configuration: ManagedConfigFile.Snapshot,
                      updatedConfiguration: Data) throws -> Mutation {
        try location.validateReady()
        guard let base = location.base, let binding = location.binding, let record = location.record,
              configuration.readFingerprint == location.configuration?.readFingerprint else { throw OpenClawPluginStorageError.configurationChanged }
        var (journal, snapshot) = try OpenClawPluginStorageMigration.readJournal(base)
        guard OpenClawPluginStorageMigration.matchesCompleted(snapshot, binding: binding, record: record.readFingerprint) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        try OpenClawPluginStorageMigration.requireArchive(journal, base: base)
        guard try base.names() == ["archive", "hooks", "location.json", "transaction.json"] else {
            throw OpenClawPluginStorageError.configurationChanged
        }
        let intent = Intent(configuration: configuration.readFingerprint, updatedDigest: Data(SHA256.hash(data: updatedConfiguration)),
            permissions: configuration.permissions, files: location.files.mapValues(\.readFingerprint))
        journal.removing = true; journal.completed = false; journal.configuration = configuration.readFingerprint
        journal.removalIntent = intent
        let pending = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
        return Mutation(location: location, original: snapshot, pending: pending, intent: intent)
    }
    static func validatePending(_ mutation: Mutation) throws {
        try mutation.location.validateLocation()
        guard let base = mutation.location.base else { throw OpenClawPluginStorageError.recoveryRequired }
        try ManagedPluginStorageFiles.requireControl(in: base, name: OpenClawPluginStorageLocation.journalName,
            expected: mutation.pendingJournal.readFingerprint, maximumBytes: OpenClawPluginStorageMigration.maximumJournalBytes)
    }
    static func restore(_ mutation: Mutation, at url: URL, data: Data, expecting: ManagedConfigFile.Snapshot?,
                        permissions: Int?, maximumBytes: Int, directory: ManagedPluginDirectory?) throws -> ManagedConfigFile.Snapshot {
        try validatePending(mutation)
        let name = url == mutation.location.configURL ? "configuration" : url.lastPathComponent
        guard name == "configuration" || mutation.intent.files[name] != nil else { throw OpenClawPluginStorageError.recoveryRequired }
        let capture: (String, ManagedConfigFile.Snapshot) throws -> Void = { temporary, staged in
            try validatePending(mutation)
            guard let base = mutation.location.base else { throw OpenClawPluginStorageError.recoveryRequired }
            var (journal, snapshot) = try OpenClawPluginStorageMigration.readJournal(base)
            guard snapshot.readFingerprint == mutation.pendingJournal.readFingerprint,
                  mutation.intent.restorations[name] == nil else { throw OpenClawPluginStorageError.configurationChanged }
            var intent = mutation.intent
            intent.restorations[name] = Restoration(temporaryName: temporary, staged: staged.readFingerprint, displaced: expecting?.readFingerprint)
            journal.removalIntent = intent
            mutation.pendingJournal = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
                expecting: snapshot, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
            mutation.intent = intent
        }
        let expected = expecting.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent
        if let directory {
            return try ManagedConfigFile.replace(data, in: directory.descriptor, name: url.lastPathComponent, url: url,
                expecting: expected, permissions: permissions, maximumBytes: maximumBytes, stagedForCommit: capture)
        }
        return try ManagedConfigFile.replace(data, at: url, expecting: expected, permissions: permissions,
            maximumBytes: maximumBytes, stagedForCommit: capture)
    }
    static func cancel(_ mutation: Mutation, restored: [URL: ManagedConfigFile.Snapshot]) throws {
        try validatePending(mutation)
        let location = mutation.location
        guard let base = location.base,
              try location.payload.names() == mutation.intent.files.keys.sorted(),
              try ManagedConfigFile.snapshotIfExists(at: location.configURL)?.readFingerprint
                == (restored[location.configURL]?.readFingerprint ?? mutation.intent.configuration) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        for (name, original) in mutation.intent.files {
            let expected = restored[location.payload.url.appendingPathComponent(name)]?.readFingerprint ?? original
            guard try location.payload.snapshot(name)?.readFingerprint == expected else { throw OpenClawPluginStorageError.recoveryRequired }
        }
        var journal = try JSONDecoder().decode(OpenClawPluginStorageMigration.Journal.self, from: mutation.originalJournal.data)
        journal.configuration = restored[location.configURL]?.readFingerprint ?? mutation.intent.configuration
        journal.payloadFiles = Dictionary(uniqueKeysWithValues: mutation.intent.files.map { name, original in
            (name, restored[location.payload.url.appendingPathComponent(name)]?.readFingerprint ?? original)
        })
        _ = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: mutation.pendingJournal, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
    }
    static func complete(_ mutation: Mutation) throws {
        guard let base = mutation.location.base else { throw OpenClawPluginStorageError.recoveryRequired }
        let (journal, snapshot) = try OpenClawPluginStorageMigration.readJournal(base)
        guard snapshot.readFingerprint == mutation.pendingJournal.readFingerprint else { throw OpenClawPluginStorageError.configurationChanged }
        try finish(journal, snapshot: snapshot, base: base, configURL: mutation.location.configURL,
            volumeInspector: mutation.location.volumeInspector)
    }
    static func validateConfiguration(_ journal: OpenClawPluginStorageMigration.Journal, configURL: URL) throws {
        let intent = try validatedIntent(journal)
        guard let current = try ManagedConfigFile.snapshotIfExists(at: configURL) else { throw OpenClawPluginStorageError.configurationChanged }
        if current.readFingerprint == journal.configuration || current.readFingerprint == intent.configuration
            || intent.restorations["configuration"]?.staged.matchesRenamed(current.readFingerprint) == true { return }
        guard current.permissions == intent.permissions, Data(SHA256.hash(data: current.data)) == intent.updatedDigest else {
            throw OpenClawPluginStorageError.configurationChanged
        }
    }
    private static func validatedIntent(_ journal: OpenClawPluginStorageMigration.Journal) throws -> Intent {
        guard journal.removing, !journal.updating, !journal.completed, let intent = journal.removalIntent,
              Set(intent.files.keys) == Set(OpenClawPluginStorageLocation.fileNames),
              Set(intent.restorations.keys).isSubset(of: Set(OpenClawPluginStorageLocation.fileNames + ["configuration"])),
              intent.restorations.values.allSatisfy({ ManagedPluginDirectory.isLeaf($0.temporaryName)
                && $0.temporaryName.hasPrefix(".") && $0.temporaryName.contains(".dev-island.") && $0.temporaryName.hasSuffix(".tmp") }) else {
            throw OpenClawPluginStorageError.recoveryRequired
        }
        return intent
    }
    static func finish(_ initial: OpenClawPluginStorageMigration.Journal, snapshot initialSnapshot: ManagedConfigFile.Snapshot,
                       base: ManagedPluginDirectory, configURL: URL, volumeInspector: ManagedPluginVolumeInspector) throws {
        var journal = initial, snapshot = initialSnapshot
        let intent = try validatedIntent(journal)
        func validate() throws { try OpenClawPluginStorageMigration.requireControl(journal, snapshot: snapshot,
            base: base, configURL: configURL, inspector: volumeInspector) }
        try validate()
        if let restoration = intent.restorations["configuration"] {
            guard restoration.temporaryName.hasPrefix("." + configURL.lastPathComponent + ".dev-island.") else {
                throw OpenClawPluginStorageError.recoveryRequired
            }
            let temporary = configURL.deletingLastPathComponent().appendingPathComponent(restoration.temporaryName)
            if let file = try ManagedConfigFile.snapshotIfExists(at: temporary) {
                guard restoration.staged.matchesRenamed(file.readFingerprint)
                    || restoration.displaced?.matchesRenamed(file.readFingerprint) == true else { throw OpenClawPluginStorageError.configurationChanged }
                try ManagedConfigFile.remove(at: temporary, expecting: file)
            }
        }
        guard let config = try ManagedConfigFile.snapshotIfExists(at: configURL) else { throw OpenClawPluginStorageError.configurationChanged }
        if Data(SHA256.hash(data: config.data)) != intent.updatedDigest {
            guard config.readFingerprint == intent.configuration
                || intent.restorations["configuration"]?.staged.matchesRenamed(config.readFingerprint) == true else {
                throw OpenClawPluginStorageError.configurationChanged
            }
            let updated = try OpenClawPluginPathEditor.prepareRemoval(from: config.data, configURL: configURL, paths: journal.binding.paths)
            guard Data(SHA256.hash(data: updated)) == intent.updatedDigest else { throw OpenClawPluginStorageError.configurationChanged }
            _ = try ManagedConfigFile.replace(updated, at: configURL, expecting: .snapshot(config), permissions: config.permissions)
        }
        try validate()
        guard let current = try ManagedConfigFile.snapshotIfExists(at: configURL) else { throw OpenClawPluginStorageError.configurationChanged }
        journal.configuration = current.readFingerprint
        snapshot = try base.write(OpenClawPluginStorageLocation.encoded(journal), name: OpenClawPluginStorageLocation.journalName,
            expecting: snapshot, maximum: OpenClawPluginStorageMigration.maximumJournalBytes)
        try clearExternalFiles(journal, payloadFiles: intent.files, restorations: intent.restorations, base: base, validate: validate)
        try OpenClawPluginStorageCleanup.finalize(journal: journal, snapshot: snapshot, base: base,
            configURL: configURL, volumeInspector: volumeInspector, result: .removed)
    }

    static func clearExternalFiles(_ journal: OpenClawPluginStorageMigration.Journal,
        payloadFiles: [String: ManagedConfigFile.ReadFingerprint], restorations: [String: Restoration] = [:],
        base: ManagedPluginDirectory, validate: () throws -> Void) throws {
        func validateRecord() throws {
            if let current = try base.snapshot(OpenClawPluginStorageLocation.recordName, maximum: OpenClawPluginStorageLocation.maximumRecordBytes) {
                guard current.readFingerprint == journal.recordFingerprint else { throw OpenClawPluginStorageError.configurationChanged }
            } else {
                guard try base.names() == [OpenClawPluginStorageLocation.journalName] else { throw OpenClawPluginStorageError.configurationChanged }
            }
        }
        try validate(); try validateRecord()
        if ManagedConfigFile.pathEntryExists(at: base.url.appendingPathComponent("hooks", isDirectory: true)) {
            let scanner = try base.child("hooks")
            guard scanner.identity == journal.binding.scanner else { throw OpenClawPluginStorageError.configurationChanged }
            if ManagedConfigFile.pathEntryExists(at: scanner.url.appendingPathComponent("dev-island", isDirectory: true)) {
                let payload = try scanner.child("dev-island")
                let temporaryNames = restorations.filter { $0.key != "configuration" }.map { $0.value.temporaryName }
                guard payload.identity == journal.binding.payload,
                      Set(try payload.names()).isSubset(of: Set(Array(payloadFiles.keys) + temporaryNames)) else {
                    throw OpenClawPluginStorageError.recoveryRequired
                }
                for (name, restoration) in restorations where name != "configuration" {
                    guard restoration.temporaryName.hasPrefix("." + name + ".dev-island.") else { throw OpenClawPluginStorageError.recoveryRequired }
                    if let file = try payload.snapshot(restoration.temporaryName) {
                        guard restoration.staged.matchesRenamed(file.readFingerprint)
                            || restoration.displaced?.matchesRenamed(file.readFingerprint) == true else { throw OpenClawPluginStorageError.configurationChanged }
                        try validate(); try validateRecord(); try payload.remove(restoration.temporaryName, expecting: file)
                    }
                }
                for name in ["observer.mjs"] + payloadFiles.keys.filter({ $0 != "observer.mjs" }).sorted() {
                    try validate(); try validateRecord()
                    if let file = try payload.snapshot(name) {
                        guard file.readFingerprint == payloadFiles[name]
                            || restorations[name]?.staged.matchesRenamed(file.readFingerprint) == true else { throw OpenClawPluginStorageError.configurationChanged }
                        try payload.remove(name, expecting: file)
                    }
                }
            }
            try validate(); try validateRecord()
            try ManagedPluginStorageFiles.removeDirectory("dev-island", parent: scanner, expecting: journal.binding.payload)
        }
        try validate(); try validateRecord()
        try ManagedPluginStorageFiles.removeDirectory("hooks", parent: base, expecting: journal.binding.scanner)
        if ManagedConfigFile.pathEntryExists(at: base.url.appendingPathComponent("archive", isDirectory: true)) {
            let archive = try base.child("archive")
            guard archive.identity == journal.archiveDirectory,
                  Set(try archive.names()).isSubset(of: Set(journal.files.map(\.name))) else { throw OpenClawPluginStorageError.recoveryRequired }
            for file in journal.files {
                try validate(); try validateRecord()
                if let saved = try archive.snapshot(file.name) {
                    guard saved.readFingerprint == file.archive else { throw OpenClawPluginStorageError.configurationChanged }
                    try archive.remove(file.name, expecting: saved)
                }
            }
        }
        try validate(); try validateRecord()
        try ManagedPluginStorageFiles.removeDirectory("archive", parent: base, expecting: journal.archiveDirectory)
        if let record = try base.snapshot(OpenClawPluginStorageLocation.recordName, maximum: OpenClawPluginStorageLocation.maximumRecordBytes) {
            guard record.readFingerprint == journal.recordFingerprint else { throw OpenClawPluginStorageError.configurationChanged }
            try base.remove(OpenClawPluginStorageLocation.recordName, expecting: record, maximum: OpenClawPluginStorageLocation.maximumRecordBytes)
        }
    }
}
