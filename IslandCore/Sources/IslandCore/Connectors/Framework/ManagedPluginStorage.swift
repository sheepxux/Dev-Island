import Darwin
import Foundation

/// Storage failures deliberately exclude paths and vendor configuration text.
public enum ManagedPluginStorageError: Error, Equatable, Sendable {
    case volumeUnavailable
    case ownershipNotEnforced
    case unsafeLocation
    case unsupportedInstallation
    case destinationInUse
    case configurationChanged
    case recoveryRequired
    case operationFailed
}

struct ManagedPluginStorageVolume: Equatable, Hashable, Codable, Sendable {
    let identifier: String
    let mountURL: URL
    let enforcesOwnership: Bool
    let isLocal: Bool
    let isExternal: Bool
    let fileSystemID: [Int32]

    init(identifier: String, mountURL: URL, enforcesOwnership: Bool, isLocal: Bool, isExternal: Bool = true, fileSystemID: [Int32] = [0, 0]) {
        self.identifier = identifier
        self.mountURL = mountURL.standardizedFileURL
        self.enforcesOwnership = enforcesOwnership
        self.isLocal = isLocal
        self.fileSystemID = fileSystemID
        self.isExternal = isExternal
    }

    static let live: ManagedPluginVolumeInspector = { url in
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ManagedPluginStorageError.volumeUnavailable }
        defer { close(fd) }
        var info = statfs()
        guard Darwin.fstatfs(fd, &info) == 0 else { throw ManagedPluginStorageError.volumeUnavailable }
        let mount = withUnsafePointer(to: &info.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1_024) { String(cString: $0) }
        }
        guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeIsInternalKey]),
              let identifier = values.volumeUUIDString, !identifier.isEmpty,
              let internalVolume = values.volumeIsInternal else { throw ManagedPluginStorageError.volumeUnavailable }
        return ManagedPluginStorageVolume(identifier: identifier, mountURL: URL(fileURLWithPath: mount),
            enforcesOwnership: info.f_flags & UInt32(MNT_IGNORE_OWNERSHIP) == 0,
            isLocal: info.f_flags & UInt32(MNT_LOCAL) != 0, isExternal: !internalVolume,
            fileSystemID: [info.f_fsid.val.0, info.f_fsid.val.1])
    }

    func requireUsable(for url: URL) throws {
        guard isLocal, isExternal, !identifier.isEmpty,
              url.standardizedFileURL.path.hasPrefix(mountURL.path + "/") || url.standardizedFileURL == mountURL
        else { throw ManagedPluginStorageError.volumeUnavailable }
        guard enforcesOwnership else { throw ManagedPluginStorageError.ownershipNotEnforced }
    }

    /// `fileSystemID` embeds the mount-time device number, which macOS
    /// reassigns after a restart or remount. The volume UUID is the durable
    /// identity, so a stored binding still matches the same drive.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identifier == rhs.identifier && lhs.mountURL == rhs.mountURL
            && lhs.enforcesOwnership == rhs.enforcesOwnership
            && lhs.isLocal == rhs.isLocal && lhs.isExternal == rhs.isExternal
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
        hasher.combine(mountURL)
        hasher.combine(enforcesOwnership)
        hasher.combine(isLocal)
        hasher.combine(isExternal)
    }
}

typealias ManagedPluginVolumeInspector = @Sendable (URL) throws -> ManagedPluginStorageVolume

/// A directory or link recorded in a storage binding. `device` is kept for
/// the on-disk format but is not part of identity: macOS renumbers devices
/// across restarts, so a binding written before one would otherwise never
/// match again. Callers pin the volume separately (by UUID and mount path,
/// or by opening the entry inside a known parent), and APFS does not reuse
/// inode numbers within a volume.
struct ManagedPluginStorageIdentity: Codable, Hashable, Sendable {
    let device: Int64
    let inode: UInt64
    init(_ info: stat) { device = Int64(info.st_dev); inode = UInt64(info.st_ino) }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.inode == rhs.inode }
    func hash(into hasher: inout Hasher) { hasher.combine(inode) }
}

/// An opened real directory; all leaves are accessed through this descriptor.
/// The object is immutable and may cross the prepare/commit queue boundary.
final class ManagedPluginDirectory: @unchecked Sendable {
    let url: URL
    let physicalPath: String
    let descriptor: Int32
    let identity: ManagedPluginStorageIdentity
    let privateDirectory: Bool
    private let systemAlias: SystemAlias?

    /// Foundation retains /var and /tmp even when resolving their macOS
    /// system aliases. Admit only these root-owned links to exact, root-owned
    /// /private directories; the rest of the descriptor walk stays no-follow.
    private struct SystemAlias: Equatable {
        let name: String
        let link: ManagedPluginStorageIdentity
        let container: ManagedPluginStorageIdentity
        let target: ManagedPluginStorageIdentity

        static func capture(_ name: String, root: Int32) throws -> Self? {
            guard name == "var" || name == "tmp" else { return nil }
            var link = stat()
            guard fstatat(root, name, &link, AT_SYMLINK_NOFOLLOW) == 0,
                  link.st_mode & S_IFMT == S_IFLNK, link.st_uid == 0 else {
                throw ManagedPluginStorageError.unsafeLocation
            }
            var bytes = [UInt8](repeating: 0, count: 64)
            let count = bytes.withUnsafeMutableBytes { readlinkat(root, name, $0.baseAddress!, 63) }
            guard count > 0, count < 63,
                  String(bytes: bytes.prefix(count), encoding: .utf8) == "private/" + name else {
                throw ManagedPluginStorageError.unsafeLocation
            }
            let containerFD = openat(root, "private", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard containerFD >= 0 else { throw ManagedPluginStorageError.unsafeLocation }
            defer { close(containerFD) }
            var container = stat(), target = stat()
            guard fstat(containerFD, &container) == 0,
                  container.st_mode & S_IFMT == S_IFDIR, container.st_uid == 0, container.st_mode & 0o022 == 0,
                  fstatat(containerFD, name, &target, AT_SYMLINK_NOFOLLOW) == 0,
                  target.st_mode & S_IFMT == S_IFDIR, target.st_uid == 0,
                  (name == "tmp" ? target.st_mode & 0o1000 != 0 : target.st_mode & 0o022 == 0) else {
                throw ManagedPluginStorageError.unsafeLocation
            }
            return Self(name: name, link: .init(link), container: .init(container), target: .init(target))
        }

        func validate() throws {
            let root = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard root >= 0 else { throw ManagedPluginStorageError.unsafeLocation }
            defer { close(root) }
            guard try Self.capture(name, root: root) == self else { throw ManagedPluginStorageError.configurationChanged }
        }
    }

    init(_ url: URL, privateDirectory: Bool = false) throws {
        self.url = url.standardizedFileURL
        self.privateDirectory = privateDirectory
        // Walk from an opened root. System/mount ancestors need not be private.
        // Only the verified macOS root aliases are mapped before this walk.
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw ManagedPluginStorageError.unsafeLocation }
        let components = Array(self.url.pathComponents.dropFirst())
        do { systemAlias = try components.first.flatMap { try SystemAlias.capture($0, root: fd) } }
        catch { close(fd); throw error }
        let walkedComponents = systemAlias == nil ? components : ["private"] + components
        physicalPath = "/" + walkedComponents.joined(separator: "/")
        for (index, component) in walkedComponents.enumerated() {
            let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(fd)
            guard next >= 0 else { throw ManagedPluginStorageError.unsafeLocation }
            fd = next
            if let systemAlias, index <= 1 {
                var opened = stat()
                let expected = index == 0 ? systemAlias.container : systemAlias.target
                guard fstat(fd, &opened) == 0, ManagedPluginStorageIdentity(opened) == expected else {
                    close(fd); throw ManagedPluginStorageError.configurationChanged
                }
            }
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & (privateDirectory ? 0o077 : 0o022) == 0
        else { close(fd); throw ManagedPluginStorageError.unsafeLocation }
        descriptor = fd
        identity = .init(info)
    }

    deinit { close(descriptor) }

    func validatePath() throws {
        try systemAlias?.validate()
        var byPath = stat(), byFD = stat()
        guard lstat(physicalPath, &byPath) == 0, fstat(descriptor, &byFD) == 0,
              byPath.st_mode & S_IFMT == S_IFDIR, byFD.st_mode & S_IFMT == S_IFDIR,
              byPath.st_uid == geteuid(), byFD.st_uid == geteuid(),
              byPath.st_mode & (privateDirectory ? 0o077 : 0o022) == 0,
              byFD.st_mode & (privateDirectory ? 0o077 : 0o022) == 0,
              ManagedPluginStorageIdentity(byPath) == identity, ManagedPluginStorageIdentity(byFD) == identity
        else { throw ManagedPluginStorageError.configurationChanged }
    }

    /// Locators use physical paths so Python's realpath and readlink agree.
    /// Compare them with the existing logical URL only for the same verified
    /// root aliases; arbitrary link destinations are never canonicalized here.
    static func logicalLinkTarget(_ value: String) throws -> URL {
        for name in ["var", "tmp"] {
            let prefix = "/private/" + name
            if value == prefix || value.hasPrefix(prefix + "/") {
                let root = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard root >= 0 else { throw ManagedPluginStorageError.unsafeLocation }
                defer { close(root) }
                guard try SystemAlias.capture(name, root: root) != nil else { throw ManagedPluginStorageError.unsafeLocation }
                return URL(fileURLWithPath: String(value.dropFirst("/private".count)), isDirectory: true)
            }
        }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    func snapshot(_ name: String, maximum: Int = StandalonePluginFileEditor.maximumPluginBytes) throws -> ManagedConfigFile.Snapshot? {
        try validatePath()
        return try ManagedConfigFile.snapshotIfExists(in: descriptor, name: name,
            url: url.appendingPathComponent(name), maximumBytes: maximum)
    }

    @discardableResult
    func write(_ data: Data, name: String, expecting: ManagedConfigFile.Snapshot? = nil,
               permissions: Int = 0o600, maximum: Int = StandalonePluginFileEditor.maximumPluginBytes) throws -> ManagedConfigFile.Snapshot {
        try validatePath()
        return try ManagedConfigFile.replace(data, in: descriptor, name: name, url: url.appendingPathComponent(name),
            expecting: expecting.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent,
            permissions: permissions, maximumBytes: maximum)
    }

    func remove(_ name: String, expecting: ManagedConfigFile.Snapshot,
                maximum: Int = StandalonePluginFileEditor.maximumPluginBytes) throws {
        try validatePath()
        try ManagedConfigFile.remove(in: descriptor, name: name, url: url.appendingPathComponent(name),
            expecting: expecting, maximumBytes: maximum)
    }

    func names() throws -> [String] {
        try validatePath()
        let copy = dup(descriptor)
        guard copy >= 0, let directory = fdopendir(copy) else {
            if copy >= 0 { close(copy) }
            throw ManagedPluginStorageError.unsafeLocation
        }
        defer { closedir(directory) }
        var result: [String] = []
        rewinddir(directory)
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            result.append(name)
            guard result.count <= 32 else { throw ManagedPluginStorageError.unsupportedInstallation }
        }
        return result.sorted()
    }

    func child(_ name: String, create: Bool = false, privateDirectory: Bool = true) throws -> ManagedPluginDirectory {
        guard Self.isLeaf(name) else { throw ManagedPluginStorageError.unsafeLocation }
        try validatePath()
        if create {
            guard mkdirat(descriptor, name, 0o700) == 0 else { throw ManagedPluginStorageError.destinationInUse }
            guard fsync(descriptor) == 0 else { throw ManagedPluginStorageError.operationFailed }
        }
        let child = try ManagedPluginDirectory(url.appendingPathComponent(name), privateDirectory: privateDirectory)
        var anchored = stat()
        guard fstatat(descriptor, name, &anchored, AT_SYMLINK_NOFOLLOW) == 0,
              ManagedPluginStorageIdentity(anchored) == child.identity else { throw ManagedPluginStorageError.configurationChanged }
        return child
    }

    static func isLeaf(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
}

