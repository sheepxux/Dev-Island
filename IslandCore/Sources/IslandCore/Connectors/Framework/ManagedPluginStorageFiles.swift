import Darwin
import Foundation

/// Schema-free file operations shared by connector-owned transactions.
enum ManagedPluginStorageFiles {
    /// Caller has durably written its connector-specific cleanup tombstone.
    /// Only the exact control file and then the known empty directory retire.
    static func removeControlledDirectory(_ name: String, parent: ManagedPluginDirectory,
        identity: ManagedPluginStorageIdentity, controlName: String,
        control: ManagedConfigFile.ReadFingerprint, maximumBytes: Int) throws {
        if ManagedConfigFile.pathEntryExists(at: parent.url.appendingPathComponent(name)) {
            let base = try parent.child(name)
            guard base.identity == identity, Set(try base.names()).isSubset(of: [controlName]) else {
                throw ManagedPluginStorageError.recoveryRequired
            }
            if let snapshot = try base.snapshot(controlName, maximum: maximumBytes) {
                guard snapshot.readFingerprint == control else { throw ManagedPluginStorageError.recoveryRequired }
                try base.remove(controlName, expecting: snapshot, maximum: maximumBytes)
            }
        }
        try removeDirectory(name, parent: parent, expecting: identity)
    }

    static func requireControl(in directory: ManagedPluginDirectory, name: String,
                               expected: ManagedConfigFile.ReadFingerprint, maximumBytes: Int) throws {
        guard try directory.snapshot(name, maximum: maximumBytes)?.readFingerprint == expected else {
            throw ManagedPluginStorageError.configurationChanged
        }
    }

    static func readLink(in directory: ManagedPluginDirectory, name: String) throws -> URL {
        guard ManagedPluginDirectory.isLeaf(name) else { throw ManagedPluginStorageError.unsafeLocation }
        var bytes = [UInt8](repeating: 0, count: 4_097)
        let count = bytes.withUnsafeMutableBytes { readlinkat(directory.descriptor, name, $0.baseAddress!, 4_096) }
        guard count > 0, count < 4_096, let value = String(bytes: bytes.prefix(count), encoding: .utf8),
              !value.contains("\0"), value.hasPrefix("/") else { throw ManagedPluginStorageError.unsafeLocation }
        return try ManagedPluginDirectory.logicalLinkTarget(value)
    }

    static func renameDirectory(_ name: String, to destination: String, parent: ManagedPluginDirectory,
                                expecting identity: ManagedPluginStorageIdentity) throws {
        try parent.validatePath()
        guard renameatx_np(parent.descriptor, name, parent.descriptor, destination, UInt32(RENAME_EXCL)) == 0 else {
            throw ManagedPluginStorageError.configurationChanged
        }
        var info = stat()
        guard fstatat(parent.descriptor, destination, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFDIR, ManagedPluginStorageIdentity(info) == identity else {
            _ = renameatx_np(parent.descriptor, destination, parent.descriptor, name, UInt32(RENAME_EXCL))
            throw ManagedPluginStorageError.recoveryRequired
        }
        guard fsync(parent.descriptor) == 0 else { throw ManagedPluginStorageError.operationFailed }
    }

    static func directoryQuarantineName(_ name: String, identity: ManagedPluginStorageIdentity) -> String {
        ".remove-\(identity.device)-\(identity.inode)-\(name)"
    }

    static func removeDirectory(_ name: String, parent: ManagedPluginDirectory,
                                expecting identity: ManagedPluginStorageIdentity) throws {
        try parent.validatePath()
        guard ManagedPluginDirectory.isLeaf(name) else { throw ManagedPluginStorageError.unsafeLocation }
        let quarantine = directoryQuarantineName(name, identity: identity)
        var original = stat(), held = stat()
        let hasOriginal = fstatat(parent.descriptor, name, &original, AT_SYMLINK_NOFOLLOW) == 0
        let hasHeld = fstatat(parent.descriptor, quarantine, &held, AT_SYMLINK_NOFOLLOW) == 0
        if hasOriginal {
            guard !hasHeld else { throw ManagedPluginStorageError.recoveryRequired }
            try renameDirectory(name, to: quarantine, parent: parent, expecting: identity)
        } else if hasHeld {
            guard held.st_mode & S_IFMT == S_IFDIR, ManagedPluginStorageIdentity(held) == identity else {
                throw ManagedPluginStorageError.recoveryRequired
            }
        } else { return }
        guard unlinkat(parent.descriptor, quarantine, AT_REMOVEDIR) == 0 else {
            _ = renameatx_np(parent.descriptor, quarantine, parent.descriptor, name, UInt32(RENAME_EXCL))
            throw ManagedPluginStorageError.recoveryRequired
        }
        guard fsync(parent.descriptor) == 0 else { throw ManagedPluginStorageError.operationFailed }
    }

    static func removeLink(_ name: String, parent: ManagedPluginDirectory,
                           expecting identity: ManagedPluginStorageIdentity, target: URL) throws {
        try parent.validatePath()
        guard ManagedPluginDirectory.isLeaf(name) else { throw ManagedPluginStorageError.unsafeLocation }
        let quarantine = linkQuarantineName(name, identity: identity)
        var original = stat(), held = stat()
        let hasOriginal = fstatat(parent.descriptor, name, &original, AT_SYMLINK_NOFOLLOW) == 0
        let hasHeld = fstatat(parent.descriptor, quarantine, &held, AT_SYMLINK_NOFOLLOW) == 0
        if hasOriginal {
            guard !hasHeld, original.st_mode & S_IFMT == S_IFLNK,
                  ManagedPluginStorageIdentity(original) == identity,
                  (try? readLink(in: parent, name: name)) == target,
                  renameatx_np(parent.descriptor, name, parent.descriptor, quarantine, UInt32(RENAME_EXCL)) == 0 else {
                throw ManagedPluginStorageError.configurationChanged
            }
        } else if !hasHeld {
            return
        }
        var info = stat()
        guard fstatat(parent.descriptor, quarantine, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFLNK, ManagedPluginStorageIdentity(info) == identity,
              (try? readLink(in: parent, name: quarantine)) == target else {
            _ = renameatx_np(parent.descriptor, quarantine, parent.descriptor, name, UInt32(RENAME_EXCL))
            throw ManagedPluginStorageError.recoveryRequired
        }
        guard unlinkat(parent.descriptor, quarantine, 0) == 0, fsync(parent.descriptor) == 0 else {
            throw ManagedPluginStorageError.recoveryRequired
        }
    }

    static func linkQuarantineName(_ name: String, identity: ManagedPluginStorageIdentity) -> String {
        ".link-\(identity.device)-\(identity.inode)-\(name)"
    }
}
