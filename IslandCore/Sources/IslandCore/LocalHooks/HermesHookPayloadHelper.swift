import Darwin
import Foundation

/// The Hermes stdin filter is copied from the current app bundle, never found
/// through PATH. Vendor hook definitions continue to point at the stable shell
/// launcher, so installing a new filter does not change native consent hashes.
enum HermesHookPayloadHelper {
    static let fileName = "dev-island-hermes-payload"
    static let maximumBytes = 4 * 1_024 * 1_024
    static let permissions = 0o700
    static let shellPath = "\"${HOME}/\(LocalHookLauncher.relativeDirectoryPath)/\(fileName)\""

    enum InstallError: Error { case unavailableBundledHelper, unsafeHelper }

    static var bundledURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/IslandHookPayload")
    }

    static func url(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        homeDirectory.appendingPathComponent(LocalHookLauncher.relativeDirectoryPath)
            .appendingPathComponent(fileName)
    }

    @discardableResult
    static func ensureInstalled(sourceURL: URL? = nil, at destinationURL: URL? = nil) throws -> LocalHookLauncher.State {
        let source = sourceURL ?? bundledURL
        guard let expected = bundledBytes(at: source) else { throw InstallError.unavailableBundledHelper }
        let destination = destinationURL ?? url()
        let existing = try snapshot(at: destination)
        if existing?.data == expected { return .current }
        try ManagedConfigFile.replace(
            expected, at: destination,
            expecting: existing.map { .snapshot($0) } ?? .absent,
            permissions: permissions, maximumBytes: maximumBytes
        )
        guard try snapshot(at: destination)?.data == expected else { throw InstallError.unsafeHelper }
        return .current
    }

    /// An unsafe existing destination is never treated as merely stale.
    private static func snapshot(at url: URL) throws -> ManagedConfigFile.Snapshot? {
        var info = stat()
        if url.path.withCString({ lstat($0, &info) }) != 0 {
            if errno == ENOENT { return nil }
            throw InstallError.unsafeHelper
        }
        guard (info.st_mode & S_IFMT) == S_IFREG,
              info.st_nlink == 1, info.st_uid == geteuid(),
              (info.st_mode & 0o777) == mode_t(permissions),
              info.st_size > 0, info.st_size <= maximumBytes else { throw InstallError.unsafeHelper }
        let snapshot = try ManagedConfigFile.snapshotIfExists(at: url, maximumBytes: maximumBytes)
        guard snapshot?.permissions == permissions else { throw InstallError.unsafeHelper }
        return snapshot
    }

    /// Bundle code may be owned by root after a system-wide installation.
    /// Read one bounded regular executable without following its final link.
    private static func bundledBytes(at url: URL) -> Data? {
        let descriptor = url.path.withCString { open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid() || info.st_uid == 0,
              (info.st_mode & 0o022) == 0, (info.st_mode & 0o111) != 0,
              info.st_size > 0, info.st_size <= maximumBytes else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeMutableBytes {
                pread(descriptor, $0.baseAddress!.advanced(by: offset), $0.count - offset, off_t(offset))
            }
            if count == -1 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            offset += count
        }
        // Reject a bundle file that changed while it was read.
        var after = stat()
        guard fstat(descriptor, &after) == 0, after.st_size == info.st_size,
              after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
              after.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              after.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec else { return nil }
        return Data(bytes)
    }
}
