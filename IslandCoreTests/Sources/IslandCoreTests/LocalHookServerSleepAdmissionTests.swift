import Darwin
import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class LocalHookServerSleepAdmissionTests: XCTestCase {
    func testPartialHTTPBodyCannotCarryAdmissionAcrossSleepWake() async throws {
        let store = TaskStore.mock(tasks: [])
        let probe = SleepAdmissionRouteProbe()
        let port = try unusedPort()
        let server = makeLocalHookServer(port: port)
        await start(server, store: store, probe: probe)
        do {
            try await waitUntil { await server.statusSnapshot() == .listening }
            let body = payload()
            let descriptor = try connect(port: port)
            defer { Darwin.close(descriptor) }
            let headers = "POST /hooks/codex HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\(LocalHooksInstaller.requestHeaderName): \(LocalHooksInstaller.requestHeaderValue)\r\n\(LocalHookAuthorization.headerName): \(localHookTestAuthorization.headerValue)\r\n\r\n"
            try write(Data(headers.utf8), to: descriptor)
            // Proves the real router captured before its body-read suspension.
            try await waitUntil { store.localActionAdmission.issuedTicketCountForTesting == 1 }
            store.handleSystemWillSleep()
            await store.handleSystemDidWake()
            try write(body, to: descriptor)
            let response = try await Task.detached { try Self.readResponse(descriptor) }.value
            XCTAssertTrue(response.contains("200"))
            XCTAssertTrue(response.contains("{}"))
            let oldCount = await probe.actionCount
            XCTAssertEqual(oldCount, 0)
            let fresh = try await post(port: port)
            XCTAssertEqual(fresh, CodexPermissionHook.response(for: .deny))
            let freshCount = await probe.actionCount
            XCTAssertEqual(freshCount, 1)
        } catch {
            await server.stop()
            _ = await store.shutdown()
            throw error
        }
        await server.stop()
        _ = await store.shutdown()
    }

    func testQueuedActionBarrierCannotCarryAdmissionAcrossSleepWake() async throws {
        let store = TaskStore.mock(tasks: [])
        let probe = SleepAdmissionRouteProbe(holdsFirstEvent: true)
        let port = try unusedPort()
        let server = makeLocalHookServer(port: port)
        await start(server, store: store, probe: probe)
        do {
            try await waitUntil { await server.statusSnapshot() == .listening }
            let oldRequest = Task { try await post(port: port) }
            try await waitUntil { await probe.eventHeld }
            store.handleSystemWillSleep()
            await store.handleSystemDidWake()
            await probe.release()
            let oldResponse = try await oldRequest.value
            XCTAssertEqual(oldResponse, "{}")
            let oldCount = await probe.actionCount
            XCTAssertEqual(oldCount, 0)
            let freshResponse = try await post(port: port)
            XCTAssertEqual(freshResponse, CodexPermissionHook.response(for: .deny))
            let freshCount = await probe.actionCount
            XCTAssertEqual(freshCount, 1)
        } catch {
            await probe.release()
            await server.stop()
            _ = await store.shutdown()
            throw error
        }
        await server.stop()
        _ = await store.shutdown()
    }

    func testSleepingRouteCannotForgeTicketInJSONAndStopRevokesCapturedTicket() async throws {
        let store = TaskStore.mock(tasks: [])
        let probe = SleepAdmissionRouteProbe()
        let port = try unusedPort()
        let server = makeLocalHookServer(port: port)
        await start(server, store: store, probe: probe)
        do {
            try await waitUntil { await server.statusSnapshot() == .listening }
            store.handleSystemWillSleep()
            let response = try await post(port: port)
            XCTAssertEqual(response, "{}")
            let count = await probe.actionCount
            XCTAssertEqual(count, 0)
            await store.handleSystemDidWake()
            let ticket = try XCTUnwrap(store.localActionAdmission.capture())
            await server.stop()
            XCTAssertFalse(store.localActionAdmission.permits(ticket))
        } catch {
            await server.stop()
            _ = await store.shutdown()
            throw error
        }
        _ = await store.shutdown()
    }

    private func start(_ server: LocalHookServer, store: TaskStore, probe: SleepAdmissionRouteProbe) async {
        await server.start(agents: [.codex], actionAdmission: store.localActionAdmission,
            onActionRequest: { _, _ in await probe.recordAction(); return .permission(.deny) },
            onEvent: { _, _ in await probe.holdFirstEvent() })
    }

    private func payload() -> Data {
        // Wire fields cannot construct or replace the separate internal ticket.
        Data(#"{"hook_event_name":"PermissionRequest","session_id":"sleep-route-fixture","tool_name":"Bash","tool_input":{"command":"pwd"},"admissionTicket":"forged","epoch":"forged"}"#.utf8)
    }

    private func post(port: Int) async throws -> String {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/hooks/codex")))
        request.httpMethod = "POST"
        request.timeoutInterval = 3
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(LocalHooksInstaller.requestHeaderValue, forHTTPHeaderField: LocalHooksInstaller.requestHeaderName)
        request.setValue(localHookTestAuthorization.headerValue, forHTTPHeaderField: LocalHookAuthorization.headerName)
        request.httpBody = payload()
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return String(decoding: data, as: UTF8.self)
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw SleepAdmissionSocketFailure.timeout
    }

    private func unusedPort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(descriptor) }
        var address = loopback(port: 0)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard named == 0 else { throw POSIXError(.EIO) }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private func connect(port: Int) throws -> Int32 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var noSignal: Int32 = 1
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = loopback(port: port)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { Darwin.close(descriptor); throw POSIXError(.ECONNREFUSED) }
        return descriptor
    }

    private func loopback(port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return address
    }

    private func write(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.send(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, 0)
                guard count > 0 else { throw POSIXError(.EIO) }
                offset += count
            }
        }
    }

    nonisolated private static func readResponse(_ descriptor: Int32) throws -> String {
        var result = Data()
        var bytes = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = Darwin.recv(descriptor, &bytes, bytes.count, 0)
            if count == 0 { break }
            guard count > 0, result.count + count <= 16_384 else { throw POSIXError(.EIO) }
            result.append(contentsOf: bytes.prefix(count))
        }
        return String(decoding: result, as: UTF8.self)
    }
}

private enum SleepAdmissionSocketFailure: Error { case timeout }

private actor SleepAdmissionRouteProbe {
    private let holdsFirstEvent: Bool
    private var firstEvent = true
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var eventHeld = false
    private(set) var actionCount = 0

    init(holdsFirstEvent: Bool = false) { self.holdsFirstEvent = holdsFirstEvent }

    func holdFirstEvent() async {
        guard holdsFirstEvent, firstEvent else { return }
        firstEvent = false
        eventHeld = true
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }

    func recordAction() { actionCount += 1 }
}
