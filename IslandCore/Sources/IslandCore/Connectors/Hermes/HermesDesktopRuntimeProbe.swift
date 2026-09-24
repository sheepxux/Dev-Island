import Darwin
import Foundation

public struct HermesDesktopRuntimeSession: Equatable, Sendable {
    public enum Status: String, Decodable, Sendable {
        case working, starting, waiting, idle
    }

    public let sessionId: String
    public let status: Status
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

    struct Backend: Sendable {
        let pid: Int32
        let startedAt: Double
        let port: Int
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
    }

    private struct Lease: Decodable {
        struct Metadata: Decodable { let liveSessionId: String }
        let leaseId: String
        let sessionId: String
        let surface: String
        let pid: Int32
        let processStartTime: Double
        let trackLiveness: Bool?
        let metadata: Metadata?
    }

    private struct Leases: Decodable { let entries: [Lease] }
    private struct Approvals: Decodable {
        struct Approval: Decodable { let event: String; let command: String }
        let approvals: [Approval]
    }

    private let homeDirectory: URL
    private let inspectProcess: @Sendable (Int32) -> ProcessIdentity?
    private let fetchRuntime: @Sendable (Backend) async throws -> [RuntimeRow]

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(homeDirectory: homeDirectory, inspectProcess: { Self.processIdentity($0) },
                  fetchRuntime: { try await HermesDesktopRuntimeTransport.fetch($0) })
    }

    init(homeDirectory: URL, inspectProcess: @escaping @Sendable (Int32) -> ProcessIdentity?,
         fetchRuntime: @escaping @Sendable (Backend) async throws -> [RuntimeRow]) {
        self.homeDirectory = homeDirectory
        self.inspectProcess = inspectProcess
        self.fetchRuntime = fetchRuntime
    }

    /// nil means unavailable or unconsented; an empty array is a successful
    /// snapshot with no matching sessions. No credential or message is retained.
    public func snapshot() async -> [HermesDesktopRuntimeSession]? {
        guard !Task.isCancelled, hasConsentedHooks(),
              let ledger: [LedgerEntry] = decodeFile("spawn-ledger.json"),
              ledger.count <= Self.maximumEntries,
              let leases = readLeases() else { return nil }

        // Exactly one backend is contacted. A stale/newly replaced backend
        // fails closed until a later explicit recovery attempt.
        let candidates = ledger.compactMap { entry -> (backend: Backend, registeredAt: Double)? in
            guard let pid = entry.pid, let port = entry.port, let startedAt = entry.createTime,
                  let host = entry.host, let purpose = entry.purpose, let registeredAt = entry.registeredAt,
                  pid > 0 && (1...65_535).contains(port)
                && ["serve", "dashboard"].contains(purpose)
                && ["", "0.0.0.0", "127.0.0.1", "::", "::1", "localhost"].contains(host.lowercased())
                && startedAt.isFinite && startedAt > 0 && registeredAt.isFinite
                && leases.contains(where: { validLease($0, pid: pid, startedAt: startedAt) })
                && validProcess(pid: pid, startedAt: startedAt) else { return nil }
            return (Backend(pid: pid, startedAt: startedAt, port: port), registeredAt)
        }
        guard let entry = candidates.max(by: { $0.registeredAt < $1.registeredAt }) else { return nil }
        let backend = entry.backend
        do {
            let rows = try await fetchRuntime(backend)
            guard !Task.isCancelled, rows.count <= Self.maximumEntries,
                  validProcess(pid: backend.pid, startedAt: backend.startedAt), hasConsentedHooks(),
                  let currentLeases = readLeases() else { return nil }
            var seen = Set<String>()
            var result: [HermesDesktopRuntimeSession] = []
            for row in rows {
                guard let sessionId = LocalAgentEvent.validSessionId(row.sessionKey),
                      LocalAgentEvent.validSessionId(row.id) != nil,
                      currentLeases.contains(where: {
                          validLease($0, pid: backend.pid, startedAt: backend.startedAt)
                              && $0.sessionId == row.sessionKey && $0.metadata?.liveSessionId == row.id
                      }) else { continue }
                guard seen.insert(sessionId).inserted else { return nil }
                result.append(HermesDesktopRuntimeSession(sessionId: sessionId, status: row.status))
            }
            return result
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

    private func hasConsentedHooks() -> Bool {
        let configURL = root.appendingPathComponent("config.yaml")
        guard let before = readFile("config.yaml"),
              LocalHooksInstaller(.hermes).isInstalled(configURL: configURL),
              readFile("config.yaml") == before,
              let consent: Approvals = decodeFile("shell-hooks-allowlist.json"),
              consent.approvals.count <= Self.maximumEntries else { return false }
        let installer = LocalHooksInstaller(.hermes)
        return LocalAgentDescriptor.hermes.hookEvents.allSatisfy { event in
            let command = installer.hookCommand(for: event)
                .replacingOccurrences(of: "${HOME}", with: homeDirectory.path)
            return consent.approvals.contains { $0.event == event && $0.command == command }
        }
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
    private final class Lifetime: @unchecked Sendable {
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
