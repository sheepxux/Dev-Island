import Darwin
import Foundation
import XCTest
@testable import IslandCore

/// The private authorization header keeps other local users from forging a
/// hook, not from opening a socket and never finishing the request. A read
/// deadline closes that connection and leaves the listener serving.
final class LocalHookServerIdleTimeoutTests: XCTestCase {
    func testProductionListenersCloseIdleConnectionsAfterTenSeconds() {
        XCTAssertEqual(LocalHookServer.defaultIdleTimeoutMilliseconds, 10_000)
        XCTAssertEqual(WebhookServer.idleTimeoutMilliseconds, 10_000)
    }

    func testHalfSentRequestIsClosedAndTheListenerKeepsServing() async throws {
        let port = try unusedPort()
        let server = LocalHookServer(
            port: port,
            retryPolicy: .production,
            authorization: localHookTestAuthorization,
            idleTimeoutMilliseconds: 300
        )
        await server.start(agents: [.codex], onEvent: { _, _ in })
        do {
            try await waitUntil { await server.statusSnapshot() == .listening }

            let descriptor = try connect(port: port)
            defer { Darwin.close(descriptor) }
            // Headers promise a body that never arrives.
            let partial = "POST /hooks/codex HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/json\r\nContent-Length: 64\r\n"
            try write(Data(partial.utf8), to: descriptor)

            let started = Date()
            let outcome = try await Task.detached { Self.awaitPeerClose(descriptor, timeoutSeconds: 3) }.value
            XCTAssertEqual(outcome, .closedByPeer, "the listener must drop the stalled connection")
            XCTAssertLessThan(Date().timeIntervalSince(started), 3)

            let liveState = await LocalHookListenerReadinessProbe(port: port).probe()
            XCTAssertEqual(liveState, .listening)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    // MARK: - Raw socket helpers

    private enum PeerOutcome: Equatable {
        case closedByPeer
        case stillOpen
        case readFailed(Int32)
    }

    /// Blocks on a bounded `recv`; a zero-length read or a reset is the
    /// server closing its side, a timeout means it kept the socket open.
    nonisolated private static func awaitPeerClose(_ descriptor: Int32, timeoutSeconds: Int) -> PeerOutcome {
        var timeout = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var bytes = [UInt8](repeating: 0, count: 1_024)
        while true {
            let count = recv(descriptor, &bytes, bytes.count, 0)
            if count == 0 { return .closedByPeer }
            if count < 0 {
                switch errno {
                case EINTR: continue
                case ECONNRESET: return .closedByPeer
                case EAGAIN, EWOULDBLOCK: return .stillOpen
                default: return .readFailed(errno)
                }
            }
            // A response before the close is unexpected here but harmless;
            // keep reading until the peer actually closes.
        }
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Condition was not met within 2 seconds")
        throw POSIXError(.ETIMEDOUT)
    }

    private func unusedPort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(descriptor) }
        var address = loopbackAddress(port: 0)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else { throw POSIXError(.EIO) }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private func connect(port: Int) throws -> Int32 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var noSignal: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = loopbackAddress(port: UInt16(port))
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            Darwin.close(descriptor)
            throw POSIXError(.ECONNREFUSED)
        }
        return descriptor
    }

    private func write(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = send(descriptor, buffer.baseAddress! + offset, buffer.count - offset, 0)
                guard written > 0 else { throw POSIXError(.EIO) }
                offset += written
            }
        }
    }

    private func loopbackAddress(port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return address
    }
}
