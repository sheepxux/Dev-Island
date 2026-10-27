import Foundation

protocol HermesNativeApprovalRPCConnection: Sendable {
    func exchange(method: String, params: Data, permit: HermesApprovalPermit,
                  decision: (id: String, attempt: HermesNativeApprovalTransport.Attempt)?,
                  validate: @Sendable () throws -> Void) async throws -> Data
}

/// One short-lived, serial RPC connection. It never advertises client
/// capabilities, takes session ownership, follows redirects or retries sends.
enum HermesNativeApprovalTransport {
    static let maximumFrameBytes = 262_144
    static let maximumTotalBytes = 4_194_304

    final class Attempt: @unchecked Sendable {
        private let lock = NSLock()
        private var enqueued = false
        var didEnqueue: Bool { lock.lock(); defer { lock.unlock() }; return enqueued }
        func mark() { lock.lock(); enqueued = true; lock.unlock() }
    }

    final class Connection: HermesNativeApprovalRPCConnection, @unchecked Sendable {
        private let lifetime: HermesDesktopRuntimeTransport.Lifetime
        private let socket: URLSessionWebSocketTask
        private var receivedBytes = 0

        init(lifetime: HermesDesktopRuntimeTransport.Lifetime, socket: URLSessionWebSocketTask) {
            self.lifetime = lifetime; self.socket = socket
        }

        func exchange(method: String, params: Data, permit: HermesApprovalPermit,
                      decision: (id: String, attempt: Attempt)? = nil,
                      validate: @Sendable () throws -> Void) async throws -> Data {
            try permit.check(); try Task.checkCancellation()
            let id = UUID().uuidString
            let body = try HermesNativeApprovalWire.request(id: id, method: method, params: params)
            guard let text = String(data: body, encoding: .utf8) else {
                throw HermesNativeApprovalFailure.invalidResponse
            }
            let _: Void = try await lifetime.wait { completion in
                do {
                    try validate()
                    if let decision {
                        try permit.enqueueOnce(requestID: decision.id) {
                            decision.attempt.mark()
                            socket.send(.string(text)) { error in
                                if let error { completion(.failure(error)) } else { completion(.success(())) }
                            }
                        }
                    } else {
                        try permit.enqueueRead {
                            socket.send(.string(text)) { error in
                                if let error { completion(.failure(error)) } else { completion(.success(())) }
                            }
                        }
                    }
                } catch { completion(.failure(error)) }
            }
            for _ in 0..<8 {
                try permit.check(); try Task.checkCancellation()
                let frame = try await lifetime.wait { completion in socket.receive(completionHandler: completion) }
                let data: Data
                switch frame {
                case .data(let bytes): data = bytes
                case .string(let string): data = Data(string.utf8)
                @unknown default: throw HermesNativeApprovalFailure.invalidResponse
                }
                receivedBytes += data.count
                guard data.count <= Self.maximumFrameBytes, receivedBytes <= Self.maximumTotalBytes else {
                    throw HermesNativeApprovalFailure.invalidResponse
                }
                if let result = try HermesNativeApprovalWire.result(data, id: id) { return result }
            }
            throw HermesNativeApprovalFailure.invalidResponse
        }

        private static let maximumFrameBytes = HermesNativeApprovalTransport.maximumFrameBytes
        private static let maximumTotalBytes = HermesNativeApprovalTransport.maximumTotalBytes
    }

    static func perform<T: Sendable>(backend: HermesDesktopRuntimeProbe.Backend,
        permit: HermesApprovalPermit,
        operation: @Sendable (Connection) async throws -> T) async throws -> T {
        try permit.check()
        guard (1...65_535).contains(backend.port) else { throw HermesNativeApprovalFailure.unavailable }
        let session = URLSession(configuration: HermesDesktopRuntimeTransport.configuration(),
            delegate: HermesDesktopRuntimeTransport.NoRedirects(), delegateQueue: nil)
        let lifetime = HermesDesktopRuntimeTransport.Lifetime(session: session)
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            lifetime.cancel()
        }
        let outcome: Result<T, Error>
        do {
            outcome = .success(try await withTaskCancellationHandler {
                try permit.check()
                let root = URL(string: "http://127.0.0.1:\(backend.port)/")!
                let (stream, response) = try await session.bytes(from: root)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == root,
                      http.expectedContentLength <= maximumFrameBytes else {
                    throw HermesNativeApprovalFailure.invalidResponse
                }
                var data = Data()
                for try await byte in stream {
                    guard data.count < maximumFrameBytes else { throw HermesNativeApprovalFailure.invalidResponse }
                    data.append(byte)
                }
                guard let token = HermesDesktopRuntimeTransport.token(from: data) else {
                    throw HermesNativeApprovalFailure.unavailable
                }
                try permit.check()
                var url = URLComponents(string: "ws://127.0.0.1:\(backend.port)/api/ws")!
                url.queryItems = [.init(name: "token", value: token)]
                let socket = session.webSocketTask(with: url.url!)
                try lifetime.install(socket)
                socket.maximumMessageSize = maximumFrameBytes
                socket.resume()
                return try await operation(Connection(lifetime: lifetime, socket: socket))
            } onCancel: { lifetime.cancel() })
        } catch { outcome = .failure(error) }
        deadline.cancel(); lifetime.cancel(); await deadline.value
        return try outcome.get()
    }
}

enum HermesNativeApprovalWire {
    static let emptyParams = Data(#"{"profile":"default"}"#.utf8)

    static func sessionParams(_ identity: HermesApprovalIdentity, request: HermesNativeApprovalRequest? = nil,
                              choice: HermesNativeApprovalChoice? = nil) throws -> Data {
        var values: [String: Any] = ["session_id": identity.runtimeID, "profile": "default"]
        if let request, let choice {
            values["request_id"] = request.requestID; values["choice"] = choice.rawValue; values["all"] = false
        }
        return try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
    }

    static func request(id: String, method: String, params: Data) throws -> Data {
        guard ["session.active_list", "approval.pending", "approval.respond"].contains(method),
              let object = try JSONSerialization.jsonObject(with: params) as? [String: Any] else {
            throw HermesNativeApprovalFailure.invalidResponse
        }
        return try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id,
            "method": method, "params": object], options: [.sortedKeys])
    }

    /// Unsolicited event frames are discarded without retaining their contents.
    static func result(_ bytes: Data, id: String) throws -> Data? {
        guard bytes.count <= HermesNativeApprovalTransport.maximumFrameBytes,
              let envelope = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              envelope["jsonrpc"] as? String == "2.0" else { throw HermesNativeApprovalFailure.invalidResponse }
        guard envelope["id"] as? String == id else { return nil }
        guard envelope["error"] == nil, let result = envelope["result"] as? [String: Any] else {
            throw HermesNativeApprovalFailure.invalidResponse
        }
        return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    }

    static func waiting(_ bytes: Data, candidates: [HermesApprovalIdentity]) throws -> [HermesApprovalIdentity] {
        struct Rows: Decodable { let sessions: [HermesDesktopRuntimeProbe.RuntimeRow] }
        let rows = try HermesDesktopRuntimeProbe.decoder().decode(Rows.self, from: bytes).sessions
        guard rows.count <= 256, Set(rows.map(\.id)).count == rows.count,
              Set(rows.map(\.sessionKey)).count == rows.count else { throw HermesNativeApprovalFailure.invalidResponse }
        return candidates.filter { candidate in
            rows.contains { $0.id == candidate.runtimeID && $0.sessionKey == candidate.sessionID && $0.status == .waiting }
        }
    }

    static func pending(_ bytes: Data, identity: HermesApprovalIdentity) throws -> [HermesNativeApprovalRequest] {
        guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let approvals = root["approvals"] as? [[String: Any]], approvals.count <= 64 else {
            throw HermesNativeApprovalFailure.invalidResponse
        }
        let values = try approvals.map { try HermesNativeApprovalRequest.decode($0, identity: identity) }
        guard Set(values.map(\.requestID)).count == values.count else { throw HermesNativeApprovalFailure.invalidResponse }
        return values
    }

    static func resolved(_ bytes: Data) throws -> Int {
        struct Result: Decodable { let resolved: Int }
        let count = try JSONDecoder().decode(Result.self, from: bytes).resolved
        guard count == 0 || count == 1 else { throw HermesNativeApprovalFailure.invalidResponse }
        return count
    }
}
