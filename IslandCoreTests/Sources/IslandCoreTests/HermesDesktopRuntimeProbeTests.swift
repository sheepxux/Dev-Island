import Darwin
import CryptoKit
import Foundation
import Network
import XCTest
@testable import IslandCore

final class HermesDesktopRuntimeProbeTests: XCTestCase {
    private var home: URL!
    private let processStart = 1_790_000_000.125
    private let pid: Int32 = 1234
    private var root: URL { home.appendingPathComponent(".hermes") }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-runtime-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("runtime"),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try LocalHooksInstaller(.hermes).install(configURL: root.appendingPathComponent("config.yaml"))
        try writeEnabledPlugin()
        try writeLedger()
        try writeLeases([lease()])
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func write(_ value: Any, _ path: String) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: root.appendingPathComponent(path))
    }

    private func writeEnabledPlugin(disabled: Bool = false) throws {
        let config = "plugins:\n  enabled: [dev-island]\n  disabled: \(disabled ? "[dev-island]" : "[]")\n"
        try Data(config.utf8).write(to: root.appendingPathComponent("config.yaml"))
    }

    private func ledger(host: String = "127.0.0.1", port: Int = 65266,
                        start: Double? = nil, registration: Double = 2) -> [String: Any] {
        ["pid": pid, "create_time": start ?? processStart, "host": host, "port": port,
         "purpose": "serve", "registered_at": registration, "profile": "default"]
    }

    private func writeLedger(_ entries: [[String: Any]]? = nil) throws {
        try write(entries ?? [ledger()], "spawn-ledger.json")
    }

    private func lease(session: String = "fixture-session", runtime: String = "fixture-runtime",
                       surface: String = "desktop", start: Double? = nil) -> [String: Any] {
        ["lease_id": "fixture-lease-\(runtime)", "session_id": session, "surface": surface,
         "pid": pid, "process_start_time": start ?? processStart, "track_liveness": true,
         "metadata": ["live_session_id": runtime]]
    }

    private func writeLeases(_ entries: [[String: Any]]) throws {
        try write(["entries": entries], "runtime/active_sessions.json")
    }

    private func row(_ session: String = "fixture-session", runtime: String = "fixture-runtime",
                     status: HermesDesktopRuntimeSession.Status = .working) -> HermesDesktopRuntimeProbe.RuntimeRow {
        .init(id: runtime, sessionKey: session, status: status)
    }

    private func probe(rows: [HermesDesktopRuntimeProbe.RuntimeRow]? = nil,
                       identity: HermesDesktopRuntimeProbe.ProcessIdentity? = nil,
                       strict: Bool = false) -> HermesDesktopRuntimeProbe {
        let response = rows ?? [row()]
        let process = identity ?? .init(uid: geteuid(), startedAt: processStart, isHermesDesktopBackend: true)
        return .init(homeDirectory: home, inspectProcess: { _ in process }, fetchRuntime: { _ in response },
                     hookReconciliationCompatible: { _ in strict })
    }

    private func expectUnavailable(_ probe: HermesDesktopRuntimeProbe, file: StaticString = #filePath,
                                   line: UInt = #line) async {
        let value = await probe.snapshot()
        XCTAssertNil(value, file: file, line: line)
    }

    func testOnlyExactDefaultProfileLeasePairIsRecovered() async throws {
        let value = await probe(rows: [row(), row("other-profile", runtime: "foreign-runtime"),
                                      row(runtime: "different-runtime")]).snapshot()
        XCTAssertEqual(value, [.init(sessionId: "fixture-session", status: .working)])
    }

    func testStatusesRemainCategoricalWithoutHistoryOrMessages() async throws {
        let statuses: [HermesDesktopRuntimeSession.Status] = [.working, .starting, .waiting, .idle]
        try writeLeases(statuses.map { lease(session: $0.rawValue, runtime: "ui-\($0.rawValue)") })
        let value = await probe(rows: statuses.map {
            row($0.rawValue, runtime: "ui-\($0.rawValue)", status: $0)
        }).snapshot()
        XCTAssertEqual(value?.map(\.status), statuses)
    }

    func testRichSampleRetainsExactStableIdentityWithIndependentRecoveryProjection() async throws {
        let optional = await probe(strict: true).sample()
        let sample = try XCTUnwrap(optional)
        XCTAssertTrue(sample.supportsHookReconciliation)
        XCTAssertEqual(sample.backend.pid, pid)
        XCTAssertEqual(sample.backend.processStartMicroseconds, 1_790_000_000_125_000)
        let identity = try XCTUnwrap(sample.rows.first?.identity)
        XCTAssertEqual(identity.backend, sample.backend)
        XCTAssertEqual(identity.sessionID, "fixture-session")
        XCTAssertEqual(identity.runtimeID, "fixture-runtime")
        XCTAssertEqual(identity.leaseID, "fixture-lease-fixture-runtime")
        XCTAssertEqual(sample.stableLeaseIdentities, [identity])
        XCTAssertEqual(sample.recoverySessions, [.init(sessionId: "fixture-session", status: .working)])
        let unavailableCompatibility = await probe().sample()
        XCTAssertEqual(unavailableCompatibility?.supportsHookReconciliation, false)
        XCTAssertEqual(unavailableCompatibility?.recoverySessions, sample.recoverySessions)
    }

    func testEmptyNativeRowsKeepOwnerAndStableLeaseButDoNotInventIdle() async throws {
        let optional = await probe(rows: [], strict: true).sample()
        let sample = try XCTUnwrap(optional)
        XCTAssertTrue(sample.supportsHookReconciliation)
        XCTAssertEqual(sample.stableLeaseIdentities.count, 1)
        XCTAssertTrue(sample.rows.isEmpty)
        XCTAssertTrue(sample.recoverySessions.isEmpty)
    }

    func testLegacyObserverStillSupportsRecoveryAndExistingApprovalRuntime() async throws {
        for (name, bytes) in HermesNativePluginReviewedObserverV1.render(port: LocalHooksInstaller.defaultPort) {
            try bytes.write(to: HermesPluginInstaller.fileURL(name, configURL: root.appendingPathComponent("config.yaml")))
        }
        XCTAssertFalse(HermesPluginInstaller.isInstalled(configURL: root.appendingPathComponent("config.yaml")))
        let sample = await probe(strict: true).sample()
        XCTAssertEqual(sample?.recoverySessions.count, 1)
        XCTAssertEqual(probe().approvalRuntime()?.candidates.count, 1)
        let event = try XCTUnwrap(LocalAgentDescriptor.hermes.decodeEvent(Data(
            #"{"hook_event_name":"pre_llm_call","session_id":"fixture-session","turn_id":"turn-1"}"#.utf8)))
        XCTAssertNil(event.runtimeOrigin, "A readable V1 installation does not grant new Hook reconciliation provenance")
    }

    func testChangedLeaseCannotAttachPriorResponseToReplacement() async throws {
        let leaseFile = root.appendingPathComponent("runtime/active_sessions.json")
        var replacement = lease(); replacement["lease_id"] = "replacement-lease"
        let replacementBytes = try JSONSerialization.data(withJSONObject: ["entries": [replacement]])
        let response = [row(status: .idle)], start = processStart
        let probe = HermesDesktopRuntimeProbe(homeDirectory: home,
            inspectProcess: { _ in .init(uid: geteuid(), startedAt: start, isHermesDesktopBackend: true) },
            fetchRuntime: { _ in try replacementBytes.write(to: leaseFile); return response },
            hookReconciliationCompatible: { _ in true })
        let optional = await probe.sample()
        let sample = try XCTUnwrap(optional)
        XCTAssertTrue(sample.rows.isEmpty)
        XCTAssertTrue(sample.stableLeaseIdentities.isEmpty)
        XCTAssertEqual(sample.recoverySessions, [.init(sessionId: "fixture-session", status: .idle)])
    }

    func testDifferentSelectedBackendDuringReadDisablesOnlyStrictSubset() async throws {
        let ledgerFile = root.appendingPathComponent("spawn-ledger.json")
        let replacement = try JSONSerialization.data(withJSONObject: [ledger(port: 41001)])
        let response = [row()], start = processStart
        let probe = HermesDesktopRuntimeProbe(homeDirectory: home,
            inspectProcess: { _ in .init(uid: geteuid(), startedAt: start, isHermesDesktopBackend: true) },
            fetchRuntime: { _ in try replacement.write(to: ledgerFile); return response },
            hookReconciliationCompatible: { _ in true })
        let sample = await probe.sample()
        XCTAssertEqual(sample?.supportsHookReconciliation, false)
        XCTAssertEqual(sample?.recoverySessions.count, 1)
    }

    func testRecoveryCompatibleOwnerShapesNeverBecomeStrictHookOwner() async throws {
        var dashboard = ledger(); dashboard["purpose"] = "dashboard"
        var otherProfile = ledger(); otherProfile["profile"] = "other"
        var isolated = ledger(); isolated["isolated"] = true
        for entry in [ledger(host: "localhost"), dashboard, otherProfile, isolated] {
            try writeLedger([entry])
            let sample = await probe(strict: true).sample()
            XCTAssertEqual(sample?.supportsHookReconciliation, false)
            XCTAssertEqual(sample?.recoverySessions.count, 1)
        }
    }

    func testIdenticalByteMarkerReplacementDuringReadInvalidatesWholeSample() async throws {
        let marker = HermesPluginInstaller.fileURL(HermesNativePlugin.activationFileName,
                                                   configURL: root.appendingPathComponent("config.yaml"))
        let bytes = try Data(contentsOf: marker), response = [row()], start = processStart
        let probe = HermesDesktopRuntimeProbe(homeDirectory: home,
            inspectProcess: { _ in .init(uid: geteuid(), startedAt: start, isHermesDesktopBackend: true) },
            fetchRuntime: { _ in
                try bytes.write(to: marker, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
                return response
            }, hookReconciliationCompatible: { _ in true })
        let sample = await probe.sample()
        XCTAssertNil(sample)
    }

    func testSuccessfulEmptySnapshotDiffersFromUnavailable() async {
        let value = await probe(rows: []).snapshot()
        XCTAssertEqual(value, [])
    }

    func testApprovalRuntimeKeepsVerifiedBackendWhenNoCurrentLeaseExists() throws {
        try writeLeases([lease(start: processStart - 1)])
        let runtime = try XCTUnwrap(probe().approvalRuntime())
        XCTAssertEqual(runtime.backend.pid, pid)
        XCTAssertTrue(runtime.candidates.isEmpty)
        try FileManager.default.removeItem(at: root.appendingPathComponent("runtime/active_sessions.json"))
        XCTAssertEqual(probe().approvalRuntime()?.candidates, [])
        try Data("broken".utf8).write(to: root.appendingPathComponent("runtime/active_sessions.json"))
        XCTAssertNil(probe().approvalRuntime(), "Corrupt state is not an idle runtime")
    }

    func testNativeEmptyProfileRequiresExactRecordedDefaultHomeAndNonIsolatedBackend() throws {
        var native = ledger(); native["profile"] = ""; native["hermes_home"] = root.path
        native["isolated"] = false
        try writeLedger([native])
        XCTAssertEqual(probe().approvalCandidates()?.count, 1)
        for key in ["hermes_home", "profile", "isolated"] {
            var rejected = native
            rejected[key] = key == "isolated" ? true : "other"
            try writeLedger([rejected])
            XCTAssertNil(probe().approvalRuntime())
        }
        native.removeValue(forKey: "hermes_home"); try writeLedger([native])
        XCTAssertNil(probe().approvalRuntime())
    }

    func testDisabledOrUnactivatedPluginNeverContactsBackend() async throws {
        let denied = HermesDesktopRuntimeProbe(homeDirectory: home, inspectProcess: { _ in
            XCTFail("Unactivated probes must not reach process discovery"); return nil
        }, fetchRuntime: { _ in XCTFail("Unactivated probes must not connect"); return [] })
        try writeEnabledPlugin(disabled: true)
        await expectUnavailable(denied)
        try Data("plugins: {enabled: []}\n".utf8).write(to: root.appendingPathComponent("config.yaml"))
        await expectUnavailable(denied)
    }

    func testPluginRevokedDuringProbeCannotResurrectSession() async throws {
        let config = root.appendingPathComponent("config.yaml")
        let response = [row()]
        let start = processStart
        let probe = HermesDesktopRuntimeProbe(homeDirectory: home,
            inspectProcess: { _ in .init(uid: geteuid(), startedAt: start, isHermesDesktopBackend: true) },
            fetchRuntime: { _ in
                try Data("plugins: {enabled: []}\n".utf8).write(to: config)
                return response
            })
        await expectUnavailable(probe)
    }

    func testDisconnectedHooksNeverContactBackend() async throws {
        try Data("model: fixture\n".utf8).write(to: root.appendingPathComponent("config.yaml"))
        await expectUnavailable(probe())
    }

    func testRemoteHostInvalidPortWrongPIDStartAndWrongUIDAreRejected() async throws {
        for record in [ledger(host: "example.invalid"), ledger(port: 0), ledger(port: 65536),
                       ledger(start: processStart + 1)] {
            try writeLedger([record])
            await expectUnavailable(probe())
        }
        try writeLedger()
        await expectUnavailable(probe(identity: .init(uid: geteuid() + 1, startedAt: processStart,
                                                     isHermesDesktopBackend: true)))
        await expectUnavailable(probe(identity: .init(uid: geteuid(), startedAt: processStart,
                                                     isHermesDesktopBackend: false)))
    }

    func testOnlyDesktopLivenessTrackedLeasesCanAuthorizeDiscovery() async throws {
        try writeLeases([lease(surface: "cli")])
        await expectUnavailable(probe())
        var noLiveness = lease()
        noLiveness["track_liveness"] = false
        try writeLeases([noLiveness])
        await expectUnavailable(probe())
    }

    func testNonBackendLedgerRecordsDoNotHideMatchingBackend() async throws {
        try writeLedger([["pid": 12, "purpose": "gateway", "registered_at": 3], ledger()])
        let value = await probe().snapshot()
        XCTAssertEqual(value?.count, 1)
    }

    func testOnlyNewestValidatedBackendIsContacted() async throws {
        try writeLedger([ledger(port: 41001, registration: 1), ledger(port: 41002, registration: 2)])
        let start = processStart
        let probe = HermesDesktopRuntimeProbe(homeDirectory: home,
            inspectProcess: { _ in .init(uid: geteuid(), startedAt: start, isHermesDesktopBackend: true) },
            fetchRuntime: { backend in XCTAssertEqual(backend.port, 41002); return [] })
        let value = await probe.snapshot()
        XCTAssertEqual(value, [])
    }

    func testLeaseRemovalDuringProbeCannotResurrectSession() async throws {
        let leaseFile = root.appendingPathComponent("runtime/active_sessions.json")
        let response = [row()]
        let start = processStart
        let probe = HermesDesktopRuntimeProbe(homeDirectory: home,
            inspectProcess: { _ in .init(uid: geteuid(), startedAt: start, isHermesDesktopBackend: true) },
            fetchRuntime: { _ in
                try Data(#"{"entries":[]}"#.utf8).write(to: leaseFile)
                return response
            })
        let value = await probe.snapshot()
        XCTAssertEqual(value, [])
    }

    func testDuplicateLiveRowsAreAmbiguous() async {
        await expectUnavailable(probe(rows: [row(), row(status: .idle)]))
    }

    func testSymlinkPluginConfigLedgerAndLeaseFilesAreRejected() async throws {
        for relative in ["config.yaml", "plugins/dev-island/.dev-island-active", "spawn-ledger.json", "runtime/active_sessions.json"] {
            let file = root.appendingPathComponent(relative)
            let outside = home.appendingPathComponent("outside-\(UUID()).json")
            try FileManager.default.moveItem(at: file, to: outside)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
            await expectUnavailable(probe())
            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: outside, to: file)
        }
    }

    func testOversizedAndExcessEntryFilesAreRejected() async throws {
        try Data(repeating: 32, count: HermesDesktopRuntimeProbe.maximumBytes + 1)
            .write(to: root.appendingPathComponent("spawn-ledger.json"))
        await expectUnavailable(probe())
        try writeLedger(Array(repeating: ledger(), count: HermesDesktopRuntimeProbe.maximumEntries + 1))
        await expectUnavailable(probe())
        try writeLedger()
        try writeLeases(Array(repeating: lease(), count: HermesDesktopRuntimeProbe.maximumEntries + 1))
        await expectUnavailable(probe())
    }

    func testResponseDecoderDropsContentAndRequiresExactProtocolAndStatus() throws {
        let data = Data(#"{"jsonrpc":"2.0","id":"dev-island-runtime","result":{"sessions":[{"id":"ui","session_key":"stored","status":"working","title":"private","preview":"private","message_count":999}]}}"#.utf8)
        let rows = try XCTUnwrap(HermesDesktopRuntimeTransport.decodeResponse(data))
        XCTAssertEqual(rows.first?.sessionKey, "stored")
        XCTAssertEqual(rows.first?.status, .working)
        XCTAssertEqual(Mirror(reflecting: rows[0]).children.compactMap(\.label).sorted(), ["id", "sessionKey", "status"])
        XCTAssertThrowsError(try HermesDesktopRuntimeTransport.decodeResponse(
            Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "working", with: "unknown").utf8)))
        XCTAssertThrowsError(try HermesDesktopRuntimeTransport.decodeResponse(
            Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "2.0", with: "1.0").utf8)))
        XCTAssertNil(try HermesDesktopRuntimeTransport.decodeResponse(Data(#"{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready"}}"#.utf8)))
    }

    func testTokenExtractorRejectsEscapesUnicodeAndUnboundedTokens() {
        let valid = String(repeating: "a", count: 32)
        XCTAssertEqual(HermesDesktopRuntimeTransport.token(from:
            Data("<script>window.__HERMES_SESSION_TOKEN__ = \"\(valid)\";</script>".utf8)), valid)
        for token in ["short", String(repeating: "x", count: 257), "abcdefghijklmnop/", "abcdefghijklmnopé", "abcd\\u0065fghijklmnop"] {
            XCTAssertNil(HermesDesktopRuntimeTransport.token(from:
                Data("window.__HERMES_SESSION_TOKEN__ = \"\(token)\"".utf8)))
        }
    }

    func testTransportHasNoCookiesCacheOrProxiesAndRejectsOwnNonBackendProcess() {
        let config = HermesDesktopRuntimeTransport.configuration()
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertFalse(config.waitsForConnectivity)
        XCTAssertEqual(config.connectionProxyDictionary?["ProxyAutoConfigEnable"] as? Int, 0)
        XCTAssertNil(HermesDesktopRuntimeProbe.processIdentity(getpid()))
    }

    func testStalledLocalHTTPTransportHasBoundedDeadline() async throws {
        let server = try await HermesStalledHTTPFixture.start()
        defer { server.stop() }
        let start = Date()
        do {
            _ = try await HermesDesktopRuntimeTransport.fetch(.init(pid: 1, startedAt: 1, port: server.port))
            XCTFail("A server that never answers must time out")
        } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 4.5)
    }

    func testCancellingLocalHTTPTransportClosesPromptly() async throws {
        let server = try await HermesStalledHTTPFixture.start()
        defer { server.stop() }
        let operation = Task {
            try await HermesDesktopRuntimeTransport.fetch(.init(pid: 1, startedAt: 1, port: server.port))
        }
        try await Task.sleep(for: .milliseconds(100))
        let start = Date()
        operation.cancel()
        do { _ = try await operation.value; XCTFail("Cancelled transport succeeded") } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testStalledWebSocketReceiveHasTransportWideDeadline() async throws {
        let server = try await HermesStalledHTTPFixture.start(mode: .webSocket)
        defer { server.stop() }
        let start = Date()
        do {
            _ = try await HermesDesktopRuntimeTransport.fetch(.init(pid: 1, startedAt: 1, port: server.port))
            XCTFail("A WebSocket with no response must time out")
        } catch {}
        XCTAssertTrue(server.didUpgrade)
        XCTAssertLessThan(Date().timeIntervalSince(start), 4.5)
    }

    func testWebSocketCancellationDoesNotWaitForDeadline() async throws {
        let server = try await HermesStalledHTTPFixture.start(mode: .webSocket)
        defer { server.stop() }
        let operation = Task {
            try await HermesDesktopRuntimeTransport.fetch(.init(pid: 1, startedAt: 1, port: server.port))
        }
        for _ in 0..<100 {
            if server.didUpgrade { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(server.didUpgrade)
        let start = Date()
        operation.cancel()
        do { _ = try await operation.value; XCTFail("Cancelled WebSocket succeeded") } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testHTTPRedirectIsNotFollowed() async throws {
        let server = try await HermesStalledHTTPFixture.start(mode: .redirect)
        defer { server.stop() }
        do {
            _ = try await HermesDesktopRuntimeTransport.fetch(.init(pid: 1, startedAt: 1, port: server.port))
            XCTFail("Redirects must be refused")
        } catch {}
        XCTAssertEqual(server.requestCount, 1)
    }

    func testWebSocketHandshakeRedirectIsNotFollowed() async throws {
        let server = try await HermesStalledHTTPFixture.start(mode: .webSocketRedirect)
        defer { server.stop() }
        do {
            _ = try await HermesDesktopRuntimeTransport.fetch(.init(pid: 1, startedAt: 1, port: server.port))
            XCTFail("WebSocket redirects must be refused")
        } catch {}
        XCTAssertEqual(server.requestCount, 2, "Only the root GET and original WebSocket handshake may arrive")
    }
}

/// Loopback-only hermetic peer. It accepts a socket but deliberately never
/// sends an HTTP response; no Hermes process or owner data participates.
private final class HermesStalledHTTPFixture: @unchecked Sendable {
    enum Mode { case http, webSocket, redirect, webSocketRedirect }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "hermes-runtime-test-http")
    private var connections: [NWConnection] = []
    private let mode: Mode
    private var upgraded = false
    private var requests = 0
    var port: Int { Int(listener.port!.rawValue) }
    var didUpgrade: Bool { queue.sync { upgraded } }
    var requestCount: Int { queue.sync { requests } }

    private init(mode: Mode) throws {
        self.mode = mode
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start(mode: Mode = .http) async throws -> HermesStalledHTTPFixture {
        let fixture = try HermesStalledHTTPFixture(mode: mode)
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
                if fixture.mode != .http { fixture.receiveRequest(connection, previous: Data()) }
            }
            fixture.listener.start(queue: fixture.queue)
        }
        return fixture
    }

    private func receiveRequest(_ connection: NWConnection, previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self, error == nil, !done, let data, previous.count + data.count <= 8192 else {
                connection.cancel(); return
            }
            let all = previous + data
            guard let request = String(data: all, encoding: .utf8), request.contains("\r\n\r\n") else {
                self.receiveRequest(connection, previous: all); return
            }
            self.requests += 1
            if self.mode == .redirect {
                let response = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\(self.port)/redirected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if request.hasPrefix("GET /api/ws?") {
                if self.mode == .webSocketRedirect {
                    let response = "HTTP/1.1 302 Found\r\nLocation: ws://127.0.0.1:\(self.port)/redirected-ws\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
                guard let header = request.components(separatedBy: "\r\n").first(where: {
                    $0.lowercased().hasPrefix("sec-websocket-key:")
                }) else { connection.cancel(); return }
                let key = header.dropFirst("sec-websocket-key:".count).trimmingCharacters(in: .whitespaces)
                let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
                let accept = Data(digest).base64EncodedString()
                let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
                self.upgraded = true
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in })
            } else {
                let body = "<script>window.__HERMES_SESSION_TOKEN__ = \"fixture_token_01234567890123456789\";</script>"
                let response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    func stop() {
        queue.sync {
            listener.cancel()
            connections.forEach { $0.cancel() }
            connections.removeAll()
        }
    }
}
