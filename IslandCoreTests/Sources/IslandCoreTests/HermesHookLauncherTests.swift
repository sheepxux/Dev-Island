import Darwin
import Foundation
import Network
import XCTest
@testable import IslandCore

final class HermesHookLauncherTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermes-launcher-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: home, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try LocalHookLauncher.ensureInstalled(at: launcherURL)
        try installHelper()
        let authorization = home.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
        try localHookTestAuthorization.headerFileData.write(to: authorization, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: authorization.path)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private var launcherURL: URL { LocalHookLauncher.url(homeDirectory: home) }
    private var helperURL: URL { HermesHookPayloadHelper.url(homeDirectory: home) }
    private var bundledHelperURL: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("IslandHookPayload")
    }

    private func installHelper() throws {
        try HermesHookPayloadHelper.ensureInstalled(sourceURL: bundledHelperURL, at: helperURL)
    }

    private func payload(event: String = "pre_llm_call", extra: [String: Any] = [:]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "hook_event_name": event, "session_id": "fixture-hermes-session",
            "cwd": "/fixture/project", "extra": extra,
        ])
    }

    func testLargeHistoryIsFilteredBeforeAuthenticatedHTTP() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        defer { receiver.stop() }
        let sentinel = "PRIVATE-HERMES-LAUNCHER-CONTENT"
        let original = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "pre_llm_call", "session_id": "fixture-hermes-session",
            "cwd": "/fixture/project", "tool_name": sentinel,
            "tool_input": ["command": sentinel], "future_field": sentinel,
            "extra": [
                "conversation_history": [["content": String(repeating: sentinel, count: 60_000)]],
                "user_message": sentinel, "command": sentinel, "reasoning": sentinel,
            ],
        ])
        XCTAssertGreaterThan(original.count, 1_048_576)

        let result = try runLauncher(event: "pre_llm_call", port: receiver.port, input: original)
        assertSilentSuccess(result)
        let requests = receiver.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.requestLine, "POST /hooks/hermes HTTP/1.1")
        XCTAssertEqual(request.headers[LocalHooksInstaller.requestHeaderName.lowercased()],
                       LocalHooksInstaller.requestHeaderValue)
        XCTAssertEqual(request.headers[LocalHookAuthorization.headerName.lowercased()],
                       localHookTestAuthorization.headerValue)
        XCTAssertLessThan(request.body.count, 256, "history must be removed before the HTTP body exists")
        XCTAssertFalse(String(decoding: request.raw, as: UTF8.self).contains(sentinel))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["hook_event_name", "session_id", "cwd"])
        XCTAssertEqual(LocalAgentDescriptor.hermes.decodeEvent(request.body),
                       LocalAgentDescriptor.hermes.decodeEvent(original))
    }

    func testSixEventsAndTerminalAndSmartOutcomesKeepReceiverSemantics() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        defer { receiver.stop() }
        let cases: [(String, [String: Any])] = [
            ("on_session_start", [:]),
            ("pre_llm_call", [:]),
            ("pre_approval_request", ["surface": "desktop"]),
            ("post_approval_response", ["surface": "cli"]),
            ("on_session_end", ["completed": true, "failed": false, "interrupted": false]),
            ("on_session_finalize", [:]),
            ("on_session_end", ["completed": false, "failed": true, "interrupted": false]),
            ("on_session_end", ["completed": false, "failed": false, "interrupted": true]),
            ("pre_approval_request", ["surface": "smart"]),
            ("post_approval_response", ["surface": "smart"]),
        ]
        for (index, fixture) in cases.enumerated() {
            let original = try payload(event: fixture.0, extra: fixture.1)
            assertSilentSuccess(try runLauncher(event: fixture.0, port: receiver.port, input: original))
            let requests = receiver.requests
            XCTAssertEqual(requests.count, index + 1, fixture.0)
            let request = try XCTUnwrap(requests.last)
            XCTAssertEqual(LocalAgentDescriptor.hermes.decodeEvent(request.body),
                           LocalAgentDescriptor.hermes.decodeEvent(original), fixture.0)
            XCTAssertLessThan(request.body.count, 512)
        }
    }

    func testMissingNonExecutableAndSymlinkHelpersNeverSendRawInput() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        defer { receiver.stop() }
        let original = try payload(extra: ["user_message": "PRIVATE-RAW-FALLBACK-SENTINEL"])
        for kind in ["missing", "not-executable", "symlink"] {
            try FileManager.default.removeItem(at: helperURL)
            switch kind {
            case "not-executable":
                try installHelper()
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: helperURL.path)
            case "symlink":
                try FileManager.default.createSymbolicLink(at: helperURL, withDestinationURL: bundledHelperURL)
            default:
                break
            }
            assertSilentSuccess(try runLauncher(event: "pre_llm_call", port: receiver.port, input: original))
            XCTAssertEqual(receiver.connectionCount, 0, kind)
            XCTAssertTrue(receiver.requests.isEmpty, kind)
            if kind != "missing" { try FileManager.default.removeItem(at: helperURL) }
            try installHelper()
        }
    }

    func testMalformedAndEventMismatchPayloadsNeverReachHTTP() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        defer { receiver.stop() }
        let rejected = [
            Data("{".utf8), Data("[]".utf8),
            try payload(event: "on_session_end", extra: ["completed": true]),
            Data(#"{"hook_event_name":"pre_llm_call","session_id":null}"#.utf8),
            try payload(extra: ["completed": 1]),
        ]
        for original in rejected {
            assertSilentSuccess(try runLauncher(event: "pre_llm_call", port: receiver.port, input: original))
            XCTAssertEqual(receiver.connectionCount, 0)
            XCTAssertTrue(receiver.requests.isEmpty)
        }
    }

    func testOversizedInputNeverFallsBackToRawHTTP() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        defer { receiver.stop() }
        let original = try payload() + Data(repeating: 0x20, count: 32 * 1_024 * 1_024)
        let result = try runLauncher(event: "pre_llm_call", port: receiver.port, input: original)
        assertSilentSuccess(result)
        XCTAssertLessThan(result.seconds, 5)
        XCTAssertEqual(receiver.connectionCount, 0)
        XCTAssertTrue(receiver.requests.isEmpty)
    }

    func testStalledInputFailsOpenAtHelperDeadlineWithoutHTTP() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        defer { receiver.stop() }
        let result = try runLauncher(
            event: "pre_llm_call", port: receiver.port, input: Data("{".utf8), closeInput: false
        )
        assertSilentSuccess(result)
        XCTAssertGreaterThanOrEqual(result.seconds, 1.5)
        XCTAssertLessThan(result.seconds, 4.5)
        XCTAssertEqual(receiver.connectionCount, 0)
        XCTAssertTrue(receiver.requests.isEmpty)
    }

    func testStoppedListenerFailsOpenWithinVendorDeadline() throws {
        let receiver = try HermesLauncherHTTPReceiver.start()
        let port = receiver.port
        receiver.stop()
        let result = try runLauncher(event: "pre_llm_call", port: port, input: payload())
        assertSilentSuccess(result)
        XCTAssertLessThan(result.seconds, 5)
    }

    private struct RunResult {
        let status: Int32
        let stdout: Data
        let stderr: Data
        let seconds: TimeInterval
    }

    private func assertSilentSuccess(_ result: RunResult, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.status, 0, file: file, line: line)
        XCTAssertEqual(result.stdout, Data(), file: file, line: line)
        XCTAssertEqual(result.stderr, Data(), file: file, line: line)
    }

    /// No blocking write or read can hide the process deadline. F_SETNOSIGPIPE
    /// also lets a rejected oversized input close early without killing XCTest.
    private func runLauncher(event: String, port: UInt16, input: Data, closeInput: Bool = true) throws -> RunResult {
        let process = Process()
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [launcherURL.path, "--route", "/hooks/hermes", "--event", event, "--port", String(port)]
        process.environment = ["HOME": home.path, "PATH": "/nonexistent"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let writer = stdin.fileHandleForWriting.fileDescriptor
        guard fcntl(writer, F_SETNOSIGPIPE, 1) == 0,
              fcntl(writer, F_SETFL, fcntl(writer, F_GETFL) | O_NONBLOCK) == 0 else {
            throw POSIXError(.EIO)
        }
        for descriptor in [stdout.fileHandleForReading.fileDescriptor, stderr.fileHandleForReading.fileDescriptor] {
            guard fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) == 0 else {
                throw POSIXError(.EIO)
            }
        }
        let stopped = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in stopped.signal() }
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = started + 5
        try process.run()
        defer {
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            try? stdin.fileHandleForWriting.close()
        }
        try stdin.fileHandleForReading.close()
        try stdout.fileHandleForWriting.close()
        try stderr.fileHandleForWriting.close()
        var offset = 0
        while offset < input.count, ProcessInfo.processInfo.systemUptime < deadline {
            let count = input.withUnsafeBytes {
                Darwin.write(writer, $0.baseAddress!.advanced(by: offset), min(65_536, input.count - offset))
            }
            if count > 0 { offset += count; continue }
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN {
                var writable = pollfd(fd: writer, events: Int16(POLLOUT), revents: 0)
                _ = Darwin.poll(&writable, 1, 10)
                continue
            }
            if count < 0, errno == EPIPE { break }
            throw POSIXError(.EIO)
        }
        if closeInput { try stdin.fileHandleForWriting.close() }
        let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        if stopped.wait(timeout: .now() + remaining) != .success {
            Darwin.kill(process.processIdentifier, SIGKILL)
            _ = stopped.wait(timeout: .now() + 1)
            XCTFail("Hermes shell launcher exceeded the bounded process deadline")
            throw POSIXError(.ETIMEDOUT)
        }
        return RunResult(
            status: process.terminationStatus,
            stdout: try drain(stdout.fileHandleForReading.fileDescriptor),
            stderr: try drain(stderr.fileHandleForReading.fileDescriptor),
            seconds: ProcessInfo.processInfo.systemUptime - started
        )
    }

    private func drain(_ descriptor: Int32) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while result.count <= 65_536 {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 { result.append(contentsOf: buffer.prefix(count)); continue }
            if count == 0 || errno == EAGAIN { return result }
            if errno == EINTR { continue }
            throw POSIXError(.EIO)
        }
        throw POSIXError(.EOVERFLOW)
    }
}

private final class HermesLauncherHTTPReceiver: @unchecked Sendable {
    struct Request {
        let requestLine: String
        let headers: [String: String]
        let body: Data
        let raw: Data
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "hermes-launcher-http-fixture")
    private var connections: [NWConnection] = []
    private var stored: [Request] = []
    private var acceptedConnections = 0
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() throws -> HermesLauncherHTTPReceiver {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        let startupQueue = DispatchQueue(label: "hermes-launcher-http-start")
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        // Connections are accepted only after the ready listener has a port.
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: startupQueue)
        guard ready.wait(timeout: .now() + 3) == .success, let port = listener.port?.rawValue else {
            listener.cancel()
            throw POSIXError(.EADDRNOTAVAIL)
        }
        let fixture = HermesLauncherHTTPReceiver(listener: listener, port: port)
        listener.stateUpdateHandler = nil
        listener.newConnectionHandler = { [weak fixture] connection in
            guard let fixture else { connection.cancel(); return }
            fixture.queue.async { fixture.accept(connection) }
        }
        return fixture
    }

    var requests: [Request] { queue.sync { stored } }
    var connectionCount: Int { queue.sync { acceptedConnections } }

    func stop() {
        listener.cancel()
        queue.sync {
            connections.forEach { $0.cancel() }
            connections.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        acceptedConnections += 1
        connections.append(connection)
        connection.start(queue: queue)
        read(connection, prior: Data())
    }

    private func read(_ connection: NWConnection, prior: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] bytes, _, complete, error in
            guard let self else { connection.cancel(); return }
            var buffer = prior
            if let bytes { buffer.append(bytes) }
            guard buffer.count <= 4 * 1_024 * 1_024 else { connection.cancel(); return }
            if let request = Self.parse(buffer) {
                self.stored.append(request)
                let response = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".utf8)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, prior: buffer)
            }
        }
    }

    private static func parse(_ data: Data) -> Request? {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<separator.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let length = Int(headers["content-length"] ?? ""), length >= 0,
              data.count - separator.upperBound >= length else { return nil }
        return Request(requestLine: lines.first ?? "", headers: headers,
                       body: Data(data[separator.upperBound...].prefix(length)), raw: data)
    }
}
