import Darwin
import Foundation
import CryptoKit

/// No network endpoint or token is accepted from a peer. The installed plugin
/// runs inside the local Gateway; this boundary trusts only the current UID.
enum OpenClawApprovalEndpoint {
    struct Identity: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let mode: UInt16
        init(_ info: stat) {
            device = Int32(info.st_dev); inode = UInt64(info.st_ino); mode = UInt16(info.st_mode)
        }
    }

    static func open(home: URL,
                     volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live) throws -> OpenClawApprovalSocket {
        let storage = try OpenClawStorageAdmission.capture(
            configURL: home.appendingPathComponent(".openclaw/openclaw.json"), volumeInspector: volumeInspector)
        let path = home.appendingPathComponent(".openclaw/hooks/dev-island/runtime/approvals.sock").path
        let identity = try inspect(home: home, expectedFiles: [:])
        let installation = try gatewayInstallation(home: home)
        var address = sockaddr_un()
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw OpenClawApprovalFailure.unsupported
        }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw OpenClawApprovalFailure.unavailable }
        do {
            guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
                  fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else { throw OpenClawApprovalFailure.unavailable }
            address.sun_family = sa_family_t(AF_UNIX)
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if result != 0 {
                guard errno == EINPROGRESS else { throw OpenClawApprovalFailure.unavailable }
                var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                guard poll(&pollFD, 1, 1_500) > 0 else { throw OpenClawApprovalFailure.unavailable }
                var failure: Int32 = 0, length = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0, failure == 0 else {
                    throw OpenClawApprovalFailure.unavailable
                }
            }
            let peer = try peerIdentity(descriptor, installation: installation)
            guard try inspect(home: home, expectedFiles: [:]) == identity else {
                throw OpenClawApprovalFailure.unavailable
            }
            try storage.validate()
            return try OpenClawApprovalSocket(descriptor: descriptor, peerPID: peer.pid,
                                             expectedLoadedStorage: storage.loaded, verify: {
                try storage.validate()
                guard try gatewayInstallation(home: home) == installation,
                      try peerIdentity(descriptor, installation: installation) == peer,
                      try inspect(home: home, expectedFiles: [:]) == identity else {
                    throw OpenClawApprovalFailure.unavailable
                }
            })
        } catch { Darwin.close(descriptor); throw error }
    }

    /// The configured profile may be an alias, but its private children may not.
    /// Bind both the alias and destination identities so a retargeted profile
    /// cannot authorize writes on a connection opened against the previous root.
    static func inspect(home: URL, expectedFiles: [String: Data],
                        profileMountFlags: (Int32) throws -> UInt32 = mountedFlags) throws -> [Identity] {
        var descriptors: [Int32] = []
        defer { descriptors.forEach { Darwin.close($0) } }
        let root = Darwin.open(home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw OpenClawApprovalFailure.unavailable }
        descriptors.append(root)
        var profileEntry = stat()
        guard fstatat(root, ".openclaw", &profileEntry, AT_SYMLINK_NOFOLLOW) == 0,
              profileEntry.st_uid == geteuid(),
              profileEntry.st_mode & S_IFMT == S_IFDIR || profileEntry.st_mode & S_IFMT == S_IFLNK,
              let profileURL = canonical(home.appendingPathComponent(".openclaw")) else {
            throw OpenClawApprovalFailure.unavailable
        }
        let profile = Darwin.open(profileURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard profile >= 0 else { throw OpenClawApprovalFailure.unavailable }
        descriptors.append(profile)
        var profileInfo = stat()
        guard fstat(profile, &profileInfo) == 0, profileInfo.st_uid == geteuid(),
              profileInfo.st_mode & S_IFMT == S_IFDIR, profileInfo.st_mode & 0o077 == 0 else {
            throw OpenClawApprovalFailure.unavailable
        }
        let mountFlags = try profileMountFlags(profile)
        guard mountFlags & UInt32(MNT_LOCAL) != 0, mountFlags & UInt32(MNT_IGNORE_OWNERSHIP) == 0 else {
            throw OpenClawApprovalFailure.unavailable
        }
        var identities = profileEntry.st_mode & S_IFMT == S_IFLNK ? [Identity(profileEntry)] : []
        identities.append(Identity(profileInfo))
        var parent = profile, plugin: Int32 = -1
        for component in ["hooks", "dev-island", "runtime"] {
            let fd = openat(parent, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw OpenClawApprovalFailure.unavailable }
            descriptors.append(fd)
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
                  info.st_mode & 0o077 == 0 else { throw OpenClawApprovalFailure.unavailable }
            identities.append(Identity(info)); parent = fd
            if component == "dev-island" { plugin = fd }
        }
        var socket = stat()
        guard fstatat(parent, "approvals.sock", &socket, AT_SYMLINK_NOFOLLOW) == 0,
              socket.st_uid == geteuid(), socket.st_mode & S_IFMT == S_IFSOCK,
              socket.st_mode & 0o077 == 0 else { throw OpenClawApprovalFailure.unavailable }
        identities.append(Identity(socket))
        for (name, expected) in expectedFiles {
            let fd = openat(plugin, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw OpenClawApprovalFailure.unsupported }
            defer { Darwin.close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG,
                  info.st_mode & 0o077 == 0, info.st_size == expected.count, expected.count <= 262_144 else {
                throw OpenClawApprovalFailure.unsupported
            }
            var data = Data(count: expected.count), received = 0
            try data.withUnsafeMutableBytes { buffer in
                while received < buffer.count {
                    let count = Darwin.read(fd, buffer.baseAddress!.advanced(by: received), buffer.count - received)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw OpenClawApprovalFailure.unsupported }
                    received += count
                }
            }
            var after = stat()
            guard data == expected, fstat(fd, &after) == 0, Identity(after) == Identity(info),
                  after.st_size == info.st_size else { throw OpenClawApprovalFailure.unsupported }
        }
        var currentEntry = stat(), currentProfile = stat()
        guard fstatat(root, ".openclaw", &currentEntry, AT_SYMLINK_NOFOLLOW) == 0,
              currentEntry.st_uid == geteuid(), Identity(currentEntry) == Identity(profileEntry),
              fstatat(root, ".openclaw", &currentProfile, 0) == 0,
              currentProfile.st_uid == geteuid(), Identity(currentProfile) == Identity(profileInfo) else {
            throw OpenClawApprovalFailure.unavailable
        }
        return identities
    }

    private static func mountedFlags(_ descriptor: Int32) throws -> UInt32 {
        var volume = statfs()
        guard Darwin.fstatfs(descriptor, &volume) == 0 else { throw OpenClawApprovalFailure.unavailable }
        return volume.f_flags
    }

    struct GatewayLaunch: Equatable, Sendable { let executable: String; let arguments: [String] }
    private struct GatewayInstallation: Equatable, Sendable { let node: URL; let package: URL }
    private struct Peer: Equatable, Sendable { let pid: Int32; let seconds: UInt64; let micros: UInt64 }
    private static let entryHashes = [
        "dist/index.js": "ecdb5acddb928451b672d9910ea2f6d566c70ded5f7ea95bf7b6b5752502d4f7",
        "openclaw.mjs": "ea04d15e53edc9ea4a1e7761b809703ffbc345e41defb8c6d7d69aa8c0969d1c",
    ]

    private static func peerIdentity(_ descriptor: Int32, installation: GatewayInstallation) throws -> Peer {
        var uid: uid_t = 0, gid: gid_t = 0, pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size), info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard getpeereid(descriptor, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0,
              proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == uid, info.pbi_ruid == uid else { throw OpenClawApprovalFailure.unavailable }
        var executable = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &executable, UInt32(executable.count)) > 0,
              canonical(URL(fileURLWithPath: String(cString: executable))) == installation.node,
              let launch = kernelLaunch(pid),
              isGatewayLaunch(launch, node: installation.node, package: installation.package) else {
            throw OpenClawApprovalFailure.unsupported
        }
        let started = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
        for (relative, hash) in entryHashes {
            let url = installation.package.appendingPathComponent(relative)
            guard let metadata = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modified = metadata.contentModificationDate, modified.timeIntervalSince1970 <= started,
                  let bytes = try? ManagedConfigFile.snapshotIfExists(at: url, maximumBytes: 1_048_576)?.data,
                  SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == hash else {
                throw OpenClawApprovalFailure.unsupported
            }
        }
        return Peer(pid: pid, seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
    }

    /// The kernel's peer PID must actually run the selected official Gateway
    /// entry. A same-user Python/Node peer cannot self-attest via ready.pid.
    static func isGatewayLaunch(_ value: GatewayLaunch, node: URL, package: URL) -> Bool {
        let expectedNode = node.resolvingSymlinksInPath().path
        guard URL(fileURLWithPath: value.executable).resolvingSymlinksInPath().path == expectedNode,
              value.arguments.count >= 3,
              URL(fileURLWithPath: value.arguments[0]).resolvingSymlinksInPath().path == expectedNode else { return false }
        let script = URL(fileURLWithPath: value.arguments[1]).resolvingSymlinksInPath().path
        guard entryHashes.keys.contains(where: {
            package.appendingPathComponent($0).resolvingSymlinksInPath().path == script
        }) else { return false }
        var args = Array(value.arguments.dropFirst(2))
        guard args.first == "gateway" else { return false }
        args.removeFirst()
        if args.first == "run" { args.removeFirst() }
        if args.isEmpty { return true }
        return args.count == 2 && args[0] == "--port" && !args[1].isEmpty
            && args[1].utf8.allSatisfy({ (48...57).contains($0) })
            && Int(args[1]).map({ (1...65_535).contains($0) }) == true
    }

    static func parseGatewayLaunch(_ data: Data) -> GatewayLaunch? {
        guard data.count >= 8, data.count <= 1_048_576 else { return nil }
        let count = data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard (3...16).contains(count) else { return nil }
        let bytes = Array(data); var cursor = 4
        func take() -> String? {
            let start = cursor
            while cursor < bytes.count, bytes[cursor] != 0 { cursor += 1 }
            guard cursor < bytes.count, cursor - start <= 4_096,
                  let value = String(bytes: bytes[start..<cursor], encoding: .utf8) else { return nil }
            cursor += 1; return value
        }
        guard let executable = take(), executable.hasPrefix("/") else { return nil }
        while cursor < bytes.count, bytes[cursor] == 0 { cursor += 1 }
        var arguments: [String] = []
        for _ in 0..<count { guard let value = take() else { return nil }; arguments.append(value) }
        // Do not decode or retain the environment which follows argv.
        return GatewayLaunch(executable: executable, arguments: arguments)
    }

    private static func kernelLaunch(_ pid: Int32) -> GatewayLaunch? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], count = 0
        guard sysctl(&mib, 3, nil, &count, nil, 0) == 0, (8...1_048_576).contains(count) else { return nil }
        var data = Data(count: count)
        guard data.withUnsafeMutableBytes({ sysctl(&mib, 3, $0.baseAddress, &count, nil, 0) }) == 0,
              count <= data.count else { return nil }
        data.count = count; return parseGatewayLaunch(data)
    }

    private static func gatewayInstallation(home: URL) throws -> GatewayInstallation {
        let bins = [".local/npm/bin", ".npm-global/bin", ".local/bin"].map { home.appendingPathComponent($0) }
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].map { URL(fileURLWithPath: $0) }
        guard let candidate = bins.map({ $0.appendingPathComponent("openclaw") })
            .first(where: { ManagedConfigFile.pathEntryExists(at: $0) }),
              let launcher = canonical(candidate), launcher.lastPathComponent == "openclaw.mjs",
              safeExecutable(launcher),
              let bytes = try? ManagedConfigFile.snapshotIfExists(
                at: launcher.deletingLastPathComponent().appendingPathComponent("package.json"), maximumBytes: 512 * 1_024)?.data,
              let package = (try? HookPackConfigEditor.strictJSONObject(bytes)) as? [String: Any],
              package["name"] as? String == "openclaw", package["version"] as? String == OpenClawHookPack.pinnedVersion,
              (package["bin"] as? [String: String])?["openclaw"] == "openclaw.mjs" else {
            throw OpenClawApprovalFailure.unsupported
        }
        let nodeBins = [".local/node/bin", ".local/bin"].map { home.appendingPathComponent($0) }
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].map { URL(fileURLWithPath: $0) }
        guard let nodeCandidate = nodeBins.map({ $0.appendingPathComponent("node") })
            .first(where: { ManagedConfigFile.pathEntryExists(at: $0) }),
              let node = canonical(nodeCandidate), node.lastPathComponent == "node", safeExecutable(node) else {
            throw OpenClawApprovalFailure.unsupported
        }
        return GatewayInstallation(node: node, package: launcher.deletingLastPathComponent())
    }

    private static func safeExecutable(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            && (info.st_uid == 0 || info.st_uid == geteuid())
            && info.st_mode & 0o022 == 0 && info.st_mode & 0o111 != 0
    }
    private static func canonical(_ url: URL) -> URL? {
        guard let value = realpath(url.path, nil) else { return nil }
        defer { free(value) }; return URL(fileURLWithPath: String(cString: value))
    }
}

struct OpenClawApprovalFrameCodec {
    static let maximum = 262_144
    private var pending = Data()
    mutating func append(_ data: Data) throws -> [Data] {
        guard pending.count + data.count <= Self.maximum + 65_540 else { throw OpenClawApprovalFailure.invalidResponse }
        pending.append(data)
        var frames: [Data] = []
        while pending.count >= 4 {
            let length = pending.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard (2...Self.maximum).contains(length) else { throw OpenClawApprovalFailure.invalidResponse }
            guard pending.count >= length + 4 else { break }
            frames.append(Data(pending[4..<(length + 4)])); pending = Data(pending.dropFirst(length + 4))
        }
        return frames
    }
    static func encode(_ body: Data) throws -> Data {
        guard (2...maximum).contains(body.count) else { throw OpenClawApprovalFailure.invalidResponse }
        var length = UInt32(body.count).bigEndian
        var frame = withUnsafeBytes(of: &length) { Data($0) }; frame.append(body); return frame
    }
}

final class OpenClawApprovalWriteFence: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var wrote = false
    private let deadline = DispatchTime.now().uptimeNanoseconds + 3_000_000_000
    var didWrite: Bool { lock.lock(); defer { lock.unlock() }; return wrote }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func send(permit: OpenClawApprovalPermit, _ operation: () -> Int) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled, DispatchTime.now().uptimeNanoseconds < deadline else { throw CancellationError() }
        return try permit.whileValid {
            let count = operation(); if count > 0 { wrote = true }; return count
        }
    }
}

/// Nonblocking descriptor operations on one utility queue. A bounded stream
/// applies backpressure by closing rather than dropping an approval frame.
final class OpenClawApprovalSocket: @unchecked Sendable {
    let frames: AsyncThrowingStream<Data, Error>
    let peerPID: Int32
    let expectedLoadedStorage: OpenClawLoadedStorageIdentity?
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private let queue = DispatchQueue(label: "dev.island.openclaw-approval", qos: .utility)
    private let descriptor: Int32
    private let verify: @Sendable () throws -> Void
    private let group = DispatchGroup()
    private var source: DispatchSourceRead?
    private var codec = OpenClawApprovalFrameCodec()
    private var finished = false

    init(descriptor: Int32, peerPID: Int32, expectedLoadedStorage: OpenClawLoadedStorageIdentity? = nil,
         verify: @escaping @Sendable () throws -> Void) throws {
        self.descriptor = descriptor; self.peerPID = peerPID; self.verify = verify
        self.expectedLoadedStorage = expectedLoadedStorage
        var enabled: Int32 = 1
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0, fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0
        else { throw OpenClawApprovalFailure.unavailable }
        let stream = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(16))
        frames = stream.stream; continuation = stream.continuation
        let read = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source = read; group.enter()
        let group = group
        read.setCancelHandler { Darwin.close(descriptor); group.leave() }
        read.setEventHandler { [weak self] in self?.readAvailable() }
        read.resume()
    }

    deinit { source?.cancel(); continuation.finish() }

    /// All path/volume reads share the actual write queue. A revoked source
    /// closes the stream before any later frame or partial-write retry proceeds.
    func validate(permit: OpenClawApprovalPermit) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do { try verifyCurrent(permit: permit); done.resume() }
                catch { done.resume(throwing: error) }
            }
        }
    }

    private func verifyCurrent(permit: OpenClawApprovalPermit) throws {
        guard !finished else { throw OpenClawApprovalFailure.unavailable }
        do { try permit.check(); try verify(); try permit.check() }
        catch { permit.revoke(); finish(error); throw error }
    }

    func write(_ body: Data, permit: OpenClawApprovalPermit,
               fence: OpenClawApprovalWriteFence = .init()) async throws {
        let frame = try OpenClawApprovalFrameCodec.encode(body)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !finished else { done.resume(throwing: OpenClawApprovalFailure.unavailable); return }
                    var sent = 0
                    do {
                        try verifyCurrent(permit: permit)
                        try frame.withUnsafeBytes { bytes in
                            while sent < bytes.count {
                                try verifyCurrent(permit: permit)
                                let count = try fence.send(permit: permit) {
                                    Darwin.send(descriptor, bytes.baseAddress!.advanced(by: sent), bytes.count - sent, 0)
                                }
                                if count > 0 { sent += count; continue }
                                if count < 0 && errno == EINTR { continue }
                                if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                                    var pollFD = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                                    if poll(&pollFD, 1, 25) >= 0 || errno == EINTR { continue }
                                }
                                throw OpenClawApprovalFailure.unavailable
                            }
                        }
                        done.resume()
                    } catch {
                        if sent > 0 { finish(error) }
                        done.resume(throwing: error)
                    }
                }
            }
        } onCancel: { fence.cancel() }
    }

    func closeSoon() { queue.async { [self] in finish(nil) } }
    func close() async {
        await withCheckedContinuation { done in
            queue.async { [self] in finish(nil); group.notify(queue: queue) { done.resume() } }
        }
    }
    private func readAvailable() {
        guard !finished else { return }
        var bytes = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.recv(descriptor, &bytes, bytes.count, 0)
            if count < 0 && errno == EINTR { continue }
            if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { return }
            guard count > 0 else { finish(OpenClawApprovalFailure.unavailable); return }
            do {
                for frame in try codec.append(Data(bytes.prefix(count))) {
                    switch continuation.yield(frame) {
                    case .enqueued: break
                    default: finish(OpenClawApprovalFailure.invalidResponse); return
                    }
                }
            } catch { finish(error); return }
        }
    }
    private func finish(_ error: Error?) {
        guard !finished else { return }; finished = true
        shutdown(descriptor, SHUT_RDWR); continuation.finish(throwing: error); source?.cancel()
    }
}
