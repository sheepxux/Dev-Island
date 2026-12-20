import Darwin
import Foundation

public struct HermesDesktopRuntimeSession: Equatable, Sendable {
    public enum Status: String, Decodable, Sendable {
        case working, starting, waiting, idle
    }

    public let sessionId: String
    public let status: Status

    public init(sessionId: String, status: Status) {
        self.sessionId = sessionId
        self.status = status
    }
}

/// One bounded, read-only native runtime snapshot for restart recovery. Neither
/// persisted conversation history nor file modification times prove a live turn.
/// Only the default profile's live Desktop leases may join this native response.
public struct HermesDesktopRuntimeProbe: Sendable {
    static let maximumBytes = 1_024 * 1_024
    static let maximumEntries = 256

    struct ProcessIdentity: Equatable, Sendable {
        let uid: uid_t
        let startedAt: Double
        let isHermesDesktopBackend: Bool
    }

    struct Backend: Equatable, Sendable {
        let pid: Int32
        let startedAt: Double
        let port: Int
    }

    struct ApprovalRuntime: Sendable {
        let backend: Backend
        let candidates: [HermesApprovalIdentity]
        let observerFingerprint: HermesPluginInstaller.ReadCompatibleObserverFingerprint
    }

    struct RuntimeRow: Decodable, Sendable {
        let id: String
        let sessionKey: String
        let status: HermesDesktopRuntimeSession.Status
    }

    private struct LedgerEntry: Decodable {
        let pid: Int32?
        let createTime: Double?
        let host: String?
        let port: Int?
        let purpose: String?
        let registeredAt: Double?
        let profile: String?
        let hermesHome: String?
        let isolated: Bool?
    }

    private struct Lease: Decodable, Equatable {
        struct Metadata: Decodable, Equatable { let liveSessionId: String }
        let leaseId: String
        let sessionId: String
        let surface: String
        let pid: Int32
        let processStartTime: Double
        let trackLiveness: Bool?
        let metadata: Metadata?
    }

    private struct Leases: Decodable { let entries: [Lease] }

    private let homeDirectory: URL
    private let inspectProcess: @Sendable (Int32) -> ProcessIdentity?
    private let fetchRuntime: @Sendable (Backend) async throws -> [RuntimeRow]
    private let hookReconciliationCompatible: @Sendable (Backend) -> Bool
    private let volumeInspector: HermesPluginStorageVolumeInspector

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(homeDirectory: homeDirectory, inspectProcess: { Self.processIdentity($0) },
                  fetchRuntime: { try await HermesDesktopRuntimeTransport.fetch($0) },
                  hookReconciliationCompatible: {
                      HermesNativeApprovalCompatibility.supports($0, home: homeDirectory)
                  })
    }

    init(homeDirectory: URL, inspectProcess: @escaping @Sendable (Int32) -> ProcessIdentity?,
         fetchRuntime: @escaping @Sendable (Backend) async throws -> [RuntimeRow],
         hookReconciliationCompatible: @escaping @Sendable (Backend) -> Bool = { _ in false },
         volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live) {
        self.homeDirectory = homeDirectory
        self.inspectProcess = inspectProcess
        self.fetchRuntime = fetchRuntime
        self.hookReconciliationCompatible = hookReconciliationCompatible
        self.volumeInspector = volumeInspector
    }

    /// nil means unavailable or unconsented; an empty array is a successful
    /// snapshot with no matching sessions. No credential or message is retained.
    public func snapshot() async -> [HermesDesktopRuntimeSession]? {
        await sample()?.recoverySessions
    }

    /// A single response supplies the legacy recovery projection and an exact
    /// stable-lease subset. Compatibility never grants native write consent.
    public func sample() async -> HermesRuntimeSample? {
        guard !Task.isCancelled,
              let consent = observerFingerprint(),
              let ledger: [LedgerEntry] = decodeFile("spawn-ledger.json"),
              ledger.count <= Self.maximumEntries,
              let leases = readLeases(),
              let selected = selectedBackend(ledger, leases: leases) else { return nil }
        let backend = selected.backend
        guard let microseconds = LocalAgentRuntimeOrigin.microseconds(backend.startedAt) else { return nil }
        let identity = HermesRuntimeBackendIdentity(pid: backend.pid, processStartMicroseconds: microseconds,
                                                   port: backend.port)
        guard let before = leaseIdentities(leases, backend: backend, identity: identity) else { return nil }
        let strictBefore = strictDefaultOwner(selected.entry) && hookReconciliationCompatible(backend)
        guard !Task.isCancelled,
              observerFingerprint() == consent else { return nil }
        do {
            let rows = try await fetchRuntime(backend)
            guard !Task.isCancelled, rows.count <= Self.maximumEntries,
                  validProcess(pid: backend.pid, startedAt: backend.startedAt),
                  observerFingerprint() == consent,
                  let currentLeases = readLeases(),
                  let after = leaseIdentities(currentLeases, backend: backend, identity: identity),
                  let currentLedger: [LedgerEntry] = decodeFile("spawn-ledger.json"),
                  currentLedger.count <= Self.maximumEntries else { return nil }

            // Keep the known owner eligible for comparison even when its last
            // lease ended during the RPC. An absent lease never proves idle.
            let current = selectedBackend(currentLedger, leases: leases + currentLeases)
            let strictAfter = current.map {
                $0.backend == backend && strictDefaultOwner($0.entry) && hookReconciliationCompatible(backend)
            } ?? false
            let stable = before.intersection(after)
            let bySession = Dictionary(uniqueKeysWithValues: after.map { ($0.sessionID, $0) })
            var seenSessions = Set<String>(), seenRuntimes = Set<String>()
            var recoveredSessions = Set<String>()
            var strictRowsUnambiguous = true
            var recovered: [HermesDesktopRuntimeSession] = []
            var observations: [HermesRuntimeObservation] = []
            for row in rows {
                guard row.sessionKey == LocalAgentEvent.validSessionId(row.sessionKey),
                      row.id == LocalAgentEvent.validSessionId(row.id) else {
                    strictRowsUnambiguous = false
                    continue
                }
                if !seenSessions.insert(row.sessionKey).inserted || !seenRuntimes.insert(row.id).inserted {
                    strictRowsUnambiguous = false
                }
                guard let rowIdentity = bySession[row.sessionKey], rowIdentity.runtimeID == row.id else { continue }
                guard recoveredSessions.insert(row.sessionKey).inserted else { return nil }
                recovered.append(.init(sessionId: row.sessionKey, status: row.status))
                if stable.contains(rowIdentity) {
                    observations.append(.init(identity: rowIdentity, status: row.status))
                }
            }
            guard !Task.isCancelled, validProcess(pid: backend.pid, startedAt: backend.startedAt),
                  readLeases() == currentLeases,
                  observerFingerprint() == consent else { return nil }
            return HermesRuntimeSample(backend: identity, rows: observations, stableLeaseIdentities: stable,
                supportsHookReconciliation: strictBefore && strictAfter && strictRowsUnambiguous,
                recoverySessions: recovered)
        } catch { return nil }
    }

    private func selectedBackend(_ ledger: [LedgerEntry], leases: [Lease]) -> (entry: LedgerEntry, backend: Backend)? {
        let candidates = ledger.compactMap { entry -> (entry: LedgerEntry, backend: Backend, registeredAt: Double)? in
            guard let pid = entry.pid, let port = entry.port, let startedAt = entry.createTime,
                  let host = entry.host, let purpose = entry.purpose, let registeredAt = entry.registeredAt,
                  pid > 0 && (1...65_535).contains(port)
                && ["serve", "dashboard"].contains(purpose)
                && ["", "0.0.0.0", "127.0.0.1", "::", "::1", "localhost"].contains(host.lowercased())
                && startedAt.isFinite && startedAt > 0 && registeredAt.isFinite
                && leases.contains(where: { validLease($0, pid: pid, startedAt: startedAt) }),
                  let process = inspectProcess(pid), process.uid == geteuid(), process.isHermesDesktopBackend,
                  process.startedAt.isFinite, abs(process.startedAt - startedAt) < 0.001 else { return nil }
            return (entry, Backend(pid: pid, startedAt: process.startedAt, port: port), registeredAt)
        }
        guard let entry = candidates.max(by: { $0.registeredAt < $1.registeredAt }) else { return nil }
        return (entry.entry, entry.backend)
    }

    private func strictDefaultOwner(_ entry: LedgerEntry) -> Bool {
        let isDefault = entry.profile == "default" || (entry.profile == "" && entry.hermesHome == root.path)
        return isDefault && entry.isolated != true
            && (entry.hermesHome == nil || entry.hermesHome == root.path)
            && entry.host == "127.0.0.1" && entry.purpose == "serve"
    }

    private func leaseIdentities(_ leases: [Lease], backend: Backend,
                                 identity: HermesRuntimeBackendIdentity) -> Set<HermesRuntimeIdentity>? {
        var result: Set<HermesRuntimeIdentity> = []
        var sessions = Set<String>(), runtimes = Set<String>(), leaseIDs = Set<String>()
        for lease in leases where validLease(lease, pid: backend.pid, startedAt: backend.startedAt) {
            guard let runtime = lease.metadata?.liveSessionId,
                  lease.sessionId == LocalAgentEvent.validSessionId(lease.sessionId),
                  runtime == LocalAgentEvent.validSessionId(runtime),
                  sessions.insert(lease.sessionId).inserted, runtimes.insert(runtime).inserted,
                  leaseIDs.insert(lease.leaseId).inserted else { return nil }
            result.insert(.init(backend: identity, leaseID: lease.leaseId, runtimeID: runtime,
                                sessionID: lease.sessionId))
        }
        return result
    }

    /// Narrower than observer recovery: writes require an explicitly named
    /// default profile and retain the exact runtime lease identity. This read
    /// never calls RPC and is repeated around every native approval exchange.
    func approvalCandidates() -> [HermesApprovalIdentity]? {
        approvalRuntime()?.candidates
    }

    /// Backend identity does not require an active conversation. A verified
    /// runtime with no current lease is idle, not a broken approval connection.
    func approvalRuntime() -> ApprovalRuntime? {
        guard !Task.isCancelled, let consent = observerFingerprint(),
              let ledger: [LedgerEntry] = decodeFile("spawn-ledger.json"),
              ledger.count <= Self.maximumEntries, let leases = readApprovalLeases() else { return nil }
        let candidates = ledger.filter { entry in
            // Native web_server registers initial_profile (a UI selector),
            // which is empty for `--profile default serve`. The recorded home
            // plus the later exact launch gate establish the default owner.
            let isDefault = entry.profile == "default"
                || (entry.profile == "" && entry.hermesHome == root.path)
            guard isDefault, entry.isolated != true,
                  entry.hermesHome == nil || entry.hermesHome == root.path,
                  let pid = entry.pid, let started = entry.createTime,
                  let port = entry.port, let host = entry.host, let purpose = entry.purpose,
                  let registered = entry.registeredAt, registered.isFinite,
                  pid > 0, started.isFinite, started > 0, (1...65_535).contains(port),
                  host == "127.0.0.1", purpose == "serve",
                  validProcess(pid: pid, startedAt: started) else { return false }
            return true
        }
        guard let backend = candidates.max(by: { ($0.registeredAt ?? 0) < ($1.registeredAt ?? 0) }),
              let pid = backend.pid, let start = backend.createTime, let port = backend.port else { return nil }
        var result: [HermesApprovalIdentity] = []
        var sessions = Set<String>(), runtimes = Set<String>(), leaseIDs = Set<String>()
        for lease in leases where validLease(lease, pid: pid, startedAt: start) {
            guard let runtime = lease.metadata?.liveSessionId,
                  lease.sessionId == LocalAgentEvent.validSessionId(lease.sessionId),
                  runtime == LocalAgentEvent.validSessionId(runtime),
                  sessions.insert(lease.sessionId).inserted, runtimes.insert(runtime).inserted,
                  leaseIDs.insert(lease.leaseId).inserted else { return nil }
            result.append(.init(pid: pid, startedAt: start, port: port, leaseID: lease.leaseId,
                                runtimeID: runtime, sessionID: lease.sessionId, observerFingerprint: consent))
        }
        // A valid replacement is still a different authority snapshot. Do not
        // bind leases read under one installation to another location/payload.
        guard !Task.isCancelled, observerFingerprint() == consent else { return nil }
        return ApprovalRuntime(backend: Backend(pid: pid, startedAt: start, port: port), candidates: result,
                               observerFingerprint: consent)
    }

    private func readApprovalLeases() -> [Lease]? {
        do {
            guard let snapshot = try ManagedConfigFile.snapshotIfExists(
                at: root.appendingPathComponent("runtime/active_sessions.json"),
                maximumBytes: Self.maximumBytes) else { return [] }
            let document = try Self.decoder().decode(Leases.self, from: snapshot.data)
            return document.entries.count <= Self.maximumEntries ? document.entries : nil
        } catch { return nil }
    }

    private func readLeases() -> [Lease]? {
        guard let document: Leases = decodeFile("runtime/active_sessions.json"),
              document.entries.count <= Self.maximumEntries else { return nil }
        return document.entries
    }

    private func validLease(_ lease: Lease, pid: Int32, startedAt: Double) -> Bool {
        lease.surface == "desktop" && lease.trackLiveness == true && lease.pid == pid
            && lease.processStartTime.isFinite && abs(lease.processStartTime - startedAt) < 0.001
            && !lease.leaseId.isEmpty && lease.leaseId.utf8.count <= 256
            && LocalAgentEvent.validSessionId(lease.sessionId) != nil
            && lease.metadata.map { LocalAgentEvent.validSessionId($0.liveSessionId) != nil } == true
    }

    private func validProcess(pid: Int32, startedAt: Double) -> Bool {
        guard let process = inspectProcess(pid) else { return false }
        return process.uid == geteuid() && process.isHermesDesktopBackend
            && process.startedAt.isFinite && abs(process.startedAt - startedAt) < 0.001
    }

    private func observerFingerprint() -> HermesPluginInstaller.ReadCompatibleObserverFingerprint? {
        HermesPluginInstaller.readCompatibleEnabledFingerprint(
            configURL: root.appendingPathComponent("config.yaml"), volumeInspector: volumeInspector)
    }

    private var root: URL { homeDirectory.appendingPathComponent(".hermes", isDirectory: true) }

    private func readFile(_ relative: String) -> Data? {
        // ManagedConfigFile uses opened same-user parent descriptors, O_NOFOLLOW,
        // regular-file/UID checks, and a bounded descriptor read.
        try? ManagedConfigFile.snapshotIfExists(at: root.appendingPathComponent(relative),
                                               maximumBytes: Self.maximumBytes)?.data
    }

    private func decodeFile<T: Decodable>(_ relative: String) -> T? {
        guard let bytes = readFile(relative) else { return nil }
        return try? Self.decoder().decode(T.self, from: bytes)
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func processIdentity(_ pid: Int32) -> ProcessIdentity? {
        func information(_ target: Int32) -> proc_bsdinfo? {
            var value = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(target, PROC_PIDTBSDINFO, 0, &value, size) == size else { return nil }
            return value
        }
        func path(_ target: Int32) -> String? {
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath(target, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            return String(cString: buffer)
        }
        guard let info = information(pid), info.pbi_uid == geteuid(), info.pbi_ruid == geteuid(),
              let executable = path(pid),
              URL(fileURLWithPath: executable).lastPathComponent.lowercased().hasPrefix("python"),
              let parent = information(Int32(info.pbi_ppid)), parent.pbi_uid == geteuid(),
              let parentPath = path(Int32(info.pbi_ppid)),
              parentPath.hasSuffix("/Hermes.app/Contents/MacOS/Hermes") else { return nil }
        return ProcessIdentity(uid: info.pbi_uid,
            startedAt: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000,
            isHermesDesktopBackend: true)
    }
}

/// Native loopback protocol only. GET / and one session.active_list RPC;
/// never activate/resume a session, advertise approval handling, or run a prompt.
enum HermesDesktopRuntimeTransport {
    enum Failure: Error { case invalidResponse, oversized, tokenUnavailable }

    final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    /// Cancellation can race HTTP completion and WebSocket creation. The lock
    /// ensures a socket installed after cancellation is also closed immediately.
    final class Lifetime: @unchecked Sendable {
        let session: URLSession
        private let lock = NSLock()
        private var socket: URLSessionWebSocketTask?
        private var cancelled = false
        private var cancelPending: (@Sendable () -> Void)?

        init(session: URLSession) { self.session = session }

        /// Foundation may leave a WebSocket callback pending after an aborted
        /// peer. The lifetime owns the continuation and settles it exactly once
        /// on cancellation; a late native callback becomes a no-op.
        func wait<T: Sendable>(_ start: (@escaping @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
            try await withCheckedThrowingContinuation { continuation in
                let pending = Pending(continuation)
                lock.lock()
                let cancelled = self.cancelled
                if !cancelled { cancelPending = { pending.finish(.failure(CancellationError())) } }
                lock.unlock()
                if cancelled { pending.finish(.failure(CancellationError())); return }
                start { pending.finish($0) }
            }
        }

        func install(_ socket: URLSessionWebSocketTask) throws {
            lock.lock()
            let cancelled = self.cancelled
            if !cancelled { self.socket = socket }
            lock.unlock()
            if cancelled {
                socket.cancel()
                throw CancellationError()
            }
        }

        func cancel() {
            lock.lock()
            guard !cancelled else { lock.unlock(); return }
            cancelled = true
            let socket = self.socket
            self.socket = nil
            let cancelPending = self.cancelPending
            self.cancelPending = nil
            lock.unlock()
            cancelPending?()
            socket?.cancel()
            session.invalidateAndCancel()
        }
    }

    private final class Pending<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

        func finish(_ result: Result<T, Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 3
        config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
                                           "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0]
        return config
    }

    static func fetch(_ backend: HermesDesktopRuntimeProbe.Backend) async throws
        -> [HermesDesktopRuntimeProbe.RuntimeRow] {
        let session = URLSession(configuration: configuration(), delegate: NoRedirects(), delegateQueue: nil)
        let lifetime = Lifetime(session: session)
        // A transport-wide deadline also cancels a WebSocket receive that has
        // no frame forthcoming. Cancellation never leaves a connection alive.
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            lifetime.cancel()
        }
        let result: Result<[HermesDesktopRuntimeProbe.RuntimeRow], Error>
        do {
            result = .success(try await withTaskCancellationHandler {
                try await readSnapshot(backend, lifetime: lifetime)
            } onCancel: { lifetime.cancel() })
        } catch { result = .failure(error) }
        deadline.cancel()
        lifetime.cancel()
        await deadline.value
        return try result.get()
    }

    private static func readSnapshot(_ backend: HermesDesktopRuntimeProbe.Backend, lifetime: Lifetime) async throws
        -> [HermesDesktopRuntimeProbe.RuntimeRow] {
            let session = lifetime.session
            try Task.checkCancellation()
            let root = URL(string: "http://127.0.0.1:\(backend.port)/")!
            let (stream, response) = try await session.bytes(from: root)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == root,
                  http.expectedContentLength <= HermesDesktopRuntimeProbe.maximumBytes else {
                throw Failure.invalidResponse
            }
            var data = Data()
            for try await byte in stream {
                guard data.count < HermesDesktopRuntimeProbe.maximumBytes else { throw Failure.oversized }
                data.append(byte)
            }
            guard let token = token(from: data) else { throw Failure.tokenUnavailable }
            // This native legacy-loopback endpoint only accepts ?token=; it
            // does not implement Authorization headers. Never log the URL.
            var url = URLComponents(string: "ws://127.0.0.1:\(backend.port)/api/ws")!
            url.queryItems = [URLQueryItem(name: "token", value: token)]
            let socket = session.webSocketTask(with: url.url!)
            try lifetime.install(socket)
            socket.maximumMessageSize = HermesDesktopRuntimeProbe.maximumBytes
            socket.resume()
            let request = "{\"jsonrpc\":\"2.0\",\"id\":\"dev-island-runtime\",\"method\":\"session.active_list\",\"params\":{}}"
            let _: Void = try await lifetime.wait { completion in
                socket.send(.string(request)) { error in
                    if let error { completion(.failure(error)) }
                    else { completion(.success(())) }
                }
            }
            for _ in 0..<8 {
                try Task.checkCancellation()
                let message = try await lifetime.wait { completion in socket.receive(completionHandler: completion) }
                let bytes: Data
                switch message {
                case .data(let value): bytes = value
                case .string(let value): bytes = Data(value.utf8)
                @unknown default: throw Failure.invalidResponse
                }
                if let rows = try decodeResponse(bytes) { return rows }
            }
            throw Failure.invalidResponse
    }

    static func token(from data: Data) -> String? {
        guard data.count <= HermesDesktopRuntimeProbe.maximumBytes,
              let html = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(
                pattern: #"window\.__HERMES_SESSION_TOKEN__\s*=\s*\"([A-Za-z0-9_-]{16,256})\""#),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[range])
    }

    static func decodeResponse(_ bytes: Data) throws -> [HermesDesktopRuntimeProbe.RuntimeRow]? {
        guard bytes.count <= HermesDesktopRuntimeProbe.maximumBytes else { throw Failure.oversized }
        struct Envelope: Decodable {
            struct Result: Decodable { let sessions: [HermesDesktopRuntimeProbe.RuntimeRow] }
            let jsonrpc: String?
            let id: String?
            let result: Result?
        }
        let message = try HermesDesktopRuntimeProbe.decoder().decode(Envelope.self, from: bytes)
        guard message.id == "dev-island-runtime" else { return nil }
        guard message.jsonrpc == "2.0", let rows = message.result?.sessions,
              rows.count <= HermesDesktopRuntimeProbe.maximumEntries else { throw Failure.invalidResponse }
        return rows
    }
}
