import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class OpenClawApprovalTransportTests: XCTestCase {
    func testLengthCodecHandlesPartialAndMultipleFramesAndRejectsOversize() throws {
        let a = Data(#"{"type":"one"}"#.utf8), b = Data(#"{"type":"two"}"#.utf8)
        let frames = try OpenClawApprovalFrameCodec.encode(a) + OpenClawApprovalFrameCodec.encode(b)
        var codec = OpenClawApprovalFrameCodec()
        XCTAssertEqual(try codec.append(Data(frames.prefix(3))), [])
        XCTAssertEqual(try codec.append(Data(frames.dropFirst(3))), [a, b])
        XCTAssertEqual(try codec.append(OpenClawApprovalFrameCodec.encode(a)), [a])
        var invalid = OpenClawApprovalFrameCodec()
        XCTAssertThrowsError(try invalid.append(Data([0, 4, 0, 1])))
        XCTAssertThrowsError(try OpenClawApprovalFrameCodec.encode(Data(repeating: 0, count: 262_145)))
    }

    func testGatewayLaunchRequiresOfficialEntryAndDoesNotRetainKernelEnvironment() throws {
        let node = URL(fileURLWithPath: "/fixture/node"), package = URL(fileURLWithPath: "/fixture/openclaw")
        let args = [node.path, package.appendingPathComponent("dist/index.js").path, "gateway", "--port", "18789"]
        let valid = OpenClawApprovalEndpoint.GatewayLaunch(executable: node.path, arguments: args)
        XCTAssertTrue(OpenClawApprovalEndpoint.isGatewayLaunch(valid, node: node, package: package))
        var count = Int32(args.count)
        var bytes = withUnsafeBytes(of: &count) { Data($0) }
        bytes.append(Data((node.path + "\0\0" + args.joined(separator: "\0") + "\0PRIVATE_TOKEN=secret-fixture\0\0").utf8))
        let parsed = try XCTUnwrap(OpenClawApprovalEndpoint.parseGatewayLaunch(bytes))
        XCTAssertEqual(parsed, valid)
        XCTAssertFalse(String(describing: parsed).contains("secret-fixture"))
        let invalid = [
            OpenClawApprovalEndpoint.GatewayLaunch(executable: "/fixture/python", arguments: args),
            .init(executable: node.path, arguments: [node.path, "/fixture/other.js", "gateway"]),
            .init(executable: node.path, arguments: [node.path, args[1], "gateway", "--token", "fixture-token"]),
            .init(executable: node.path, arguments: [node.path, args[1], "gateway", "--port", "65536"]),
            .init(executable: node.path, arguments: [node.path, args[1], "agent"]),
        ]
        for value in invalid { XCTAssertFalse(OpenClawApprovalEndpoint.isGatewayLaunch(value, node: node, package: package)) }
    }

    func testDecisionUsesDisplayedIdentityAndCannotReplayAfterReceipt() async throws {
        let fixture = try ApprovalSocketFixture()
        let recorder = ApprovalEventRecorder()
        let connection = OpenClawApprovalConnection(openEndpoint: { fixture.client })
        let permit = OpenClawApprovalPermit()
        await fixture.peer.start()
        let run = Task { try await connection.run(permit: permit) { await recorder.receive($0) } }
        let request = try await recorder.waitForRequest()
        let first = await connection.respond(request, submissionID: UUID().uuidString, choice: .deny, permit: permit)
        XCTAssertEqual(String(describing: first), "confirmed")
        let second = await connection.respond(request, submissionID: UUID().uuidString, choice: .once, permit: permit)
        XCTAssertEqual(String(describing: second), "unconfirmed")
        let decisions = await fixture.peer.decisions
        XCTAssertEqual(decisions.count, 1)
        XCTAssertEqual(decisions.first?.requestID, request.id)
        XCTAssertEqual(decisions.first?.revision, request.revision)
        XCTAssertEqual(decisions.first?.choice, "deny")
        run.cancel(); await connection.stopAndWait(); _ = try? await run.value
        await fixture.peer.stop()
    }

    func testRevokedPermitAndWrongBridgeInstanceNeverEnqueueDecision() async throws {
        let fixture = try ApprovalSocketFixture(), recorder = ApprovalEventRecorder()
        let connection = OpenClawApprovalConnection(openEndpoint: { fixture.client })
        let permit = OpenClawApprovalPermit()
        await fixture.peer.start()
        let run = Task { try await connection.run(permit: permit) { await recorder.receive($0) } }
        let request = try await recorder.waitForRequest()
        let wrong = await connection.respond(request.binding(to: UUID().uuidString), submissionID: UUID().uuidString,
                                             choice: .once, permit: permit)
        XCTAssertEqual(String(describing: wrong), "unavailable")
        permit.revoke()
        let revoked = await connection.respond(request, submissionID: UUID().uuidString, choice: .once, permit: permit)
        XCTAssertEqual(String(describing: revoked), "unavailable")
        let count = await fixture.peer.decisions.count; XCTAssertEqual(count, 0)
        run.cancel(); await connection.stopAndWait(); _ = try? await run.value
        await fixture.peer.stop()
    }

    func testDisconnectAfterDecisionIsUnknownAndNeverRetries() async throws {
        let fixture = try ApprovalSocketFixture(mode: .dropReceipt), recorder = ApprovalEventRecorder()
        let connection = OpenClawApprovalConnection(openEndpoint: { fixture.client })
        let permit = OpenClawApprovalPermit()
        await fixture.peer.start()
        let run = Task { try await connection.run(permit: permit) { await recorder.receive($0) } }
        let request = try await recorder.waitForRequest()
        let result = await connection.respond(request, submissionID: UUID().uuidString, choice: .once, permit: permit)
        XCTAssertEqual(String(describing: result), "unconfirmed")
        _ = try? await run.value
        let count = await fixture.peer.decisions.count; XCTAssertEqual(count, 1)
        await connection.stopAndWait(); await fixture.peer.stop()
    }

    func testRefreshCheckingUsesFreshDeadlineAfterLongLivedConnection() async throws {
        let fixture = try ApprovalSocketFixture(mode: .refreshChecking), recorder = ApprovalEventRecorder()
        let clock = ApprovalTestClock()
        let connection = OpenClawApprovalConnection(openEndpoint: { fixture.client },
                                                    clock: { clock.now }, watchdogInterval: 20_000_000)
        let permit = OpenClawApprovalPermit()
        await fixture.peer.start()
        let run = Task { try await connection.run(permit: permit) { await recorder.receive($0) } }
        defer { run.cancel(); fixture.client.closeSoon() }
        _ = try await recorder.waitForRequest()
        clock.set(20_000_000_000)
        try await connection.refresh(permit: permit)
        try await recorder.waitForChecking()
        let pingsBefore = await fixture.peer.pings
        clock.set(26_000_000_000)
        try await fixture.peer.waitForPing(after: pingsBefore)
        try await fixture.peer.finishRefresh()
        _ = try await recorder.waitForRequest(sequence: 2)
        run.cancel(); await connection.stopAndWait(); _ = try? await run.value
        await fixture.peer.stop()
    }

    func testUnsupportedStatusExitsAndSilentHandshakeHasDeadline() async throws {
        for mode in [ApprovalSocketPeer.Mode.unsupported, .wrongPID, .silent] {
            let fixture = try ApprovalSocketFixture(mode: mode)
            let connection = OpenClawApprovalConnection(openEndpoint: { fixture.client })
            await fixture.peer.start()
            let start = Date()
            do {
                try await connection.run(permit: OpenClawApprovalPermit()) { _ in }
                XCTFail("The non-ready peer must not become available")
            } catch {
                if mode != .silent {
                    XCTAssertEqual(String(describing: error), "unsupported")
                }
            }
            XCTAssertLessThan(Date().timeIntervalSince(start), 4.5)
            await connection.stopAndWait(); await fixture.peer.stop()
        }
    }

    func testEndpointRequiresPrivateRealDirectoriesAndExactOwnedInstall() throws {
        let home = URL(fileURLWithPath: "/tmp/oc-" + UUID().uuidString.prefix(8))
        let manager = FileManager.default
        try manager.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: home) }
        let plugin = home.appendingPathComponent(".openclaw/hooks/dev-island")
        let runtime = plugin.appendingPathComponent("runtime")
        try manager.createDirectory(at: runtime, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = Data("fixture-owned".utf8), source = plugin.appendingPathComponent("fixture.mjs")
        try data.write(to: source); chmod(source.path, 0o600)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0); defer { Darwin.close(fd) }
        let path = runtime.appendingPathComponent("approvals.sock").path
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8) + [0]
        XCTAssertLessThanOrEqual(bytes.count, MemoryLayout.size(ofValue: address.sun_path))
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(bound, 0); chmod(path, 0o600)
        let expected = ["fixture.mjs": data]
        XCTAssertEqual(try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: expected).count, 5)
        chmod(runtime.path, 0o755)
        XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: expected))
        chmod(runtime.path, 0o700)
        try Data("changed-owned".utf8).write(to: source)
        XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: expected))
        try data.write(to: source)
        let moved = plugin.appendingPathComponent("original-runtime")
        try manager.moveItem(at: runtime, to: moved)
        try manager.createSymbolicLink(at: runtime, withDestinationURL: moved)
        XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: expected))
    }

    func testReadyCannotReuseAnOlderGenerationBuildProfileOrLegacyProtocol() async throws {
        for mode in [ApprovalSocketPeer.Mode.oldGeneration, .wrongBuild, .wrongProfile, .legacyProtocol, .missingLoadedStorage] {
            let fixture = try ApprovalSocketFixture(mode: mode)
            let recorder = ApprovalEventRecorder()
            let connection = OpenClawApprovalConnection(openEndpoint: { fixture.client })
            await fixture.peer.start()
            do {
                try await connection.run(permit: OpenClawApprovalPermit()) { await recorder.receive($0) }
                XCTFail("An incompatible loaded identity cannot enter the ready state: \(mode)")
            } catch {}
            let decisions = await fixture.peer.decisions
            XCTAssertTrue(decisions.isEmpty)
            let ready = await recorder.isReady
            XCTAssertFalse(ready)
            await connection.stopAndWait(); await fixture.peer.stop()
        }
    }
}

private struct ApprovalSocketFixture: Sendable {
    let client: OpenClawApprovalSocket
    let peer: ApprovalSocketPeer
    init(mode: ApprovalSocketPeer.Mode = .confirm) throws {
        var descriptors: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw OpenClawApprovalFailure.unavailable }
        client = try OpenClawApprovalSocket(descriptor: descriptors[0], peerPID: getpid(),
            expectedLoadedStorage: ApprovalSocketPeer.loaded, verify: {})
        let server = try OpenClawApprovalSocket(descriptor: descriptors[1], peerPID: getpid(), verify: {})
        peer = ApprovalSocketPeer(socket: server, mode: mode)
    }
}

private actor ApprovalEventRecorder {
    private var request: OpenClawApprovalWireRequest?
    private var ready = false
    private var sequence: UInt64 = 0
    private var sawChecking = false
    var isReady: Bool { ready }
    func receive(_ event: OpenClawApprovalEvent) {
        switch event {
        case .snapshot(_, let sequence, let entries): self.sequence = sequence; request = entries.first
        case .state(.connecting): ready = false; sawChecking = true
        case .state(.ready): ready = true
        default: break
        }
    }
    func waitForRequest(sequence minimum: UInt64 = 1) async throws -> OpenClawApprovalWireRequest {
        for _ in 0..<200 {
            if ready, sequence >= minimum, let request { return request }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw OpenClawApprovalFailure.unavailable
    }
    func waitForChecking() async throws {
        for _ in 0..<200 {
            if sawChecking { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw OpenClawApprovalFailure.unavailable
    }
}

private final class ApprovalTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 1_000_000_000
    var now: UInt64 { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ value: UInt64) { lock.lock(); self.value = value; lock.unlock() }
}

private actor ApprovalSocketPeer {
    struct Decision: Sendable { let requestID: String?; let revision: String?; let choice: String? }
    enum Mode: Sendable {
        case confirm, dropReceipt, unsupported, wrongPID, silent, refreshChecking
        case oldGeneration, wrongBuild, wrongProfile, legacyProtocol, missingLoadedStorage
    }
    static let loaded = OpenClawLoadedStorageIdentity(buildIdentifier: String(repeating: "a", count: 64),
        profileKey: String(repeating: "b", count: 24), generation: UUID(uuidString: "A0000000-0000-0000-0000-000000000001")!)
    let socket: OpenClawApprovalSocket
    let mode: Mode
    let instance = UUID().uuidString
    private var task: Task<Void, Never>?
    private(set) var decisions: [Decision] = []
    private(set) var pings = 0
    init(socket: OpenClawApprovalSocket, mode: Mode) { self.socket = socket; self.mode = mode }
    func start() {
        task = Task { [weak self, socket] in
            do { for try await frame in socket.frames { try await self?.handle(frame) } } catch {}
        }
    }
    func stop() async { task?.cancel(); await socket.close(); await task?.value; task = nil }
    private func send(_ value: [String: Any]) async throws {
        try await socket.write(JSONSerialization.data(withJSONObject: value), permit: OpenClawApprovalPermit())
    }
    func waitForPing(after previous: Int) async throws {
        for _ in 0..<200 {
            if pings > previous { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw OpenClawApprovalFailure.unavailable
    }
    func finishRefresh() async throws { try await sendSnapshot(sequence: 2) }
    private func sendSnapshot(sequence: UInt64) async throws {
        let now = (Date().timeIntervalSince1970 * 1_000).rounded(.down)
        try await send(["type": "snapshot", "instance": instance, "sequence": sequence, "entries": [[
            "kind": "execution", "id": "fixture-request", "revision": String(repeating: "a", count: 64),
            "createdAtMs": now, "expiresAtMs": now + 60_000, "choices": ["allow-once", "deny"],
            "command": "printf fixture", "host": "gateway"]]])
        try await send(["type": "status", "state": "ready"])
    }
    private func handle(_ bytes: Data) async throws {
        guard let value = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return }
        switch value["type"] as? String {
        case "hello":
            if mode == .silent { return }
            var loaded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.loaded)) as! [String: Any]
            if mode == .oldGeneration { loaded["generation"] = "A0000000-0000-0000-0000-000000000002" }
            if mode == .wrongBuild { loaded["buildIdentifier"] = String(repeating: "c", count: 64) }
            if mode == .wrongProfile { loaded["profileKey"] = String(repeating: "d", count: 24) }
            var ready: [String: Any] = ["type": "ready", "protocol": mode == .legacyProtocol ? 1 : 2,
                "instance": instance, "pid": mode == .wrongPID ? getpid() + 1 : getpid(),
                "version": "2026.9.8", "commit": "fc23bc8"]
            if mode != .missingLoadedStorage { ready["loadedStorage"] = loaded }
            try await send(ready)
            if mode == .unsupported { try await send(["type": "status", "state": "unsupported"]); return }
            try await sendSnapshot(sequence: 1)
        case "refresh":
            if mode == .refreshChecking { try await send(["type": "status", "state": "checking"]) }
        case "decision":
            decisions.append(Decision(requestID: value["requestID"] as? String,
                                      revision: value["revision"] as? String, choice: value["choice"] as? String))
            if mode == .dropReceipt { await socket.close(); return }
            try await send(["type": "receipt", "id": value["id"]!, "instance": instance, "status": "confirmed"])
        case "ping":
            pings += 1
            try await send(["type": "pong", "id": value["id"]!])
        default: break
        }
    }
}
