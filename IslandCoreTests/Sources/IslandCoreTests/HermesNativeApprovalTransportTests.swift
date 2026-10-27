import CryptoKit
import Foundation
import Network
import XCTest
@testable import IslandCore

final class HermesNativeApprovalTransportTests: XCTestCase {
    func testNativeReadsAndExactDecisionUseTextWebSocketFrames() async throws {
        let peer = try await HermesApprovalWebSocketFixture.start()
        defer { peer.stop() }
        let permit = HermesApprovalPermit(), attempt = HermesNativeApprovalTransport.Attempt()
        let request = try HermesApprovalFixture.request()
        let params = try HermesNativeApprovalWire.sessionParams(request.identity, request: request, choice: .deny)
        let result = try await HermesNativeApprovalTransport.perform(
            backend: .init(pid: 1, startedAt: 1, port: peer.port), permit: permit) { connection in
            _ = try await connection.exchange(method: "session.active_list",
                params: HermesNativeApprovalWire.emptyParams, permit: permit, validate: {})
            return try await connection.exchange(method: "approval.respond", params: params,
                permit: permit, decision: (request.id, attempt), validate: {})
        }
        XCTAssertEqual(try HermesNativeApprovalWire.resolved(result), 1)
        XCTAssertTrue(attempt.didEnqueue)
        XCTAssertEqual(peer.opcodes, [1, 1], "Hermes receive_text() rejects binary JSON frames")
        XCTAssertEqual(peer.methods, ["session.active_list", "approval.respond"])
        XCTAssertEqual(peer.decisionRequestID, request.requestID)
        XCTAssertEqual(peer.decisionSessionID, request.identity.runtimeID)
        XCTAssertEqual(peer.decisionChoice, "deny")
        XCTAssertEqual(peer.decisionAll, false)
    }

    func testLostDecisionResponseTimesOutWithoutRetrying() async throws {
        let peer = try await HermesApprovalWebSocketFixture.start(stallDecision: true)
        defer { peer.stop() }
        let permit = HermesApprovalPermit(), attempt = HermesNativeApprovalTransport.Attempt()
        let request = try HermesApprovalFixture.request()
        let params = try HermesNativeApprovalWire.sessionParams(request.identity, request: request, choice: .once)
        let started = Date()
        do {
            _ = try await HermesNativeApprovalTransport.perform(
                backend: .init(pid: 1, startedAt: 1, port: peer.port), permit: permit) { connection in
                try await connection.exchange(method: "approval.respond", params: params,
                    permit: permit, decision: (request.id, attempt), validate: {})
            }
            XCTFail("A peer that drops the receipt must not fabricate success")
        } catch {}
        XCTAssertTrue(attempt.didEnqueue)
        XCTAssertEqual(peer.methods, ["approval.respond"])
        XCTAssertLessThan(Date().timeIntervalSince(started), 4.5)
    }
}

/// A loopback-only peer with synthetic payloads, not a Hermes session. Parsing
/// raw frames is intentional: this catches text-vs-binary wire incompatibility.
private final class HermesApprovalWebSocketFixture: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "hermes-approval-test-ws")
    private var connections: [NWConnection] = []
    private let stallDecision: Bool
    private var recordedOpcodes: [UInt8] = []
    private var recordedMethods: [String] = []
    private var decision: [String: Any] = [:]
    var port: Int { Int(listener.port!.rawValue) }
    var opcodes: [UInt8] { queue.sync { recordedOpcodes } }
    var methods: [String] { queue.sync { recordedMethods } }
    var decisionRequestID: String? { queue.sync { decision["request_id"] as? String } }
    var decisionSessionID: String? { queue.sync { decision["session_id"] as? String } }
    var decisionChoice: String? { queue.sync { decision["choice"] as? String } }
    var decisionAll: Bool? { queue.sync { decision["all"] as? Bool } }

    private init(stallDecision: Bool) throws {
        self.stallDecision = stallDecision
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start(stallDecision: Bool = false) async throws -> HermesApprovalWebSocketFixture {
        let fixture = try HermesApprovalWebSocketFixture(stallDecision: stallDecision)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            fixture.listener.stateUpdateHandler = { state in
                switch state {
                case .ready: fixture.listener.stateUpdateHandler = nil; continuation.resume()
                case .failed(let error): fixture.listener.stateUpdateHandler = nil; continuation.resume(throwing: error)
                default: break
                }
            }
            fixture.listener.newConnectionHandler = { [weak fixture] connection in
                guard let fixture else { connection.cancel(); return }
                fixture.connections.append(connection)
                connection.start(queue: fixture.queue)
                fixture.receiveHTTP(connection, previous: Data())
            }
            fixture.listener.start(queue: fixture.queue)
        }
        return fixture
    }

    private func receiveHTTP(_ connection: NWConnection, previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self, error == nil, !done, let data, previous.count + data.count <= 8192 else {
                connection.cancel(); return
            }
            let all = previous + data
            guard let boundary = all.range(of: Data("\r\n\r\n".utf8)),
                  let request = String(data: all[..<boundary.upperBound], encoding: .utf8) else {
                self.receiveHTTP(connection, previous: all); return
            }
            if request.hasPrefix("GET /api/ws?") {
                guard let header = request.components(separatedBy: "\r\n").first(where: {
                    $0.lowercased().hasPrefix("sec-websocket-key:")
                }) else { connection.cancel(); return }
                let key = header.dropFirst("sec-websocket-key:".count).trimmingCharacters(in: .whitespaces)
                let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
                let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(Data(digest).base64EncodedString())\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in })
                self.consumeFrames(connection, data: Data(all[boundary.upperBound...]))
            } else {
                let body = "<script>window.__HERMES_SESSION_TOKEN__ = \"fixture_token_01234567890123456789\";</script>"
                let response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func consumeFrames(_ connection: NWConnection, data: Data) {
        var bytes = Array(data)
        while bytes.count >= 2 {
            let opcode = bytes[0] & 0x0f
            guard bytes[0] & 0x80 != 0, bytes[1] & 0x80 != 0 else { connection.cancel(); return }
            var length = Int(bytes[1] & 0x7f), header = 2
            if length == 126 {
                guard bytes.count >= 4 else { break }
                length = Int(bytes[2]) << 8 | Int(bytes[3]); header = 4
            } else if length == 127 { connection.cancel(); return }
            guard bytes.count >= header + 4 + length else { break }
            let mask = Array(bytes[header..<(header + 4)])
            let payload = Data((0..<length).map { bytes[header + 4 + $0] ^ mask[$0 % 4] })
            bytes.removeFirst(header + 4 + length)
            if opcode == 8 { connection.cancel(); return }
            guard opcode == 1 || opcode == 2,
                  let body = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let id = body["id"] as? String, let method = body["method"] as? String else {
                connection.cancel(); return
            }
            recordedOpcodes.append(opcode); recordedMethods.append(method)
            if method == "approval.respond" {
                decision = body["params"] as? [String: Any] ?? [:]
                if stallDecision { continue }
            }
            let result: [String: Any] = method == "approval.respond" ? ["resolved": 1] : ["sessions": []]
            guard let response = try? JSONSerialization.data(withJSONObject:
                ["jsonrpc": "2.0", "id": id, "result": result]) else { connection.cancel(); return }
            var frame = Data([0x81])
            if response.count < 126 { frame.append(UInt8(response.count)) }
            else { frame.append(contentsOf: [126, UInt8(response.count >> 8), UInt8(response.count & 0xff)]) }
            frame.append(response)
            connection.send(content: frame, completion: .contentProcessed { _ in })
        }
        let remainder = Data(bytes)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] more, _, done, error in
            guard let self, error == nil, !done, let more, remainder.count + more.count <= 65_536 else {
                connection.cancel(); return
            }
            self.consumeFrames(connection, data: remainder + more)
        }
    }

    func stop() {
        queue.sync {
            listener.cancel(); connections.forEach { $0.cancel() }; connections.removeAll()
        }
    }
}
