import Darwin
import Foundation
import XCTest
@testable import IslandCore

/// A decision Hook that is still waiting when Dev Island quits is asked
/// again once Dev Island is listening: after an update, or a quit and
/// reopen. Driven through the real launcher script and real listeners.
final class LocalHookRestartTests: XCTestCase {

    // MARK: - Through the launcher

    func testAWaitingApprovalIsAskedAgainOnceDevIslandIsBack() async throws {
        let port = try freePort()
        let home = try launcherHome()
        defer { try? FileManager.default.removeItem(at: home) }

        // The first Dev Island receives the request and quits before it is
        // answered.
        let firstAdmission = LocalHookActionAdmission()
        let first = makeLocalHookServer(port: port)
        let firstAsked = Requests()
        let quit = Gate()
        await first.start(agents: [.claudeCode], actionAdmission: firstAdmission, onActionRequest: { request, _ in
            await firstAsked.add(request)
            await quit.wait()
            return nil
        }, onEvent: { _, _ in })
        try await waitUntilListening(port)

        let launcher = try LauncherRun(home: home, port: port, payload: permissionPayload(session: "restart-1"))
        try await firstAsked.waitForCount(1)

        // As TaskStore.shutdown does it: the admission departs, the waiting
        // request is cancelled, the listener stops gracefully.
        firstAdmission.depart()
        await quit.open()
        try await Task.sleep(for: .milliseconds(150))
        await first.stop()

        // Nothing listens for a moment, as while an update installs.
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(isListening(port))
        XCTAssertTrue(launcher.isRunning, "the Agent is still waiting, not sent to its own prompt")

        // The second Dev Island answers.
        let second = makeLocalHookServer(port: port)
        let secondAsked = Requests()
        await second.start(agents: [.claudeCode], actionAdmission: LocalHookActionAdmission(), onActionRequest: { request, _ in
            await secondAsked.add(request)
            return .permission(.allow)
        }, onEvent: { _, _ in })

        let result = try await launcher.finish(within: 15)
        await second.stop()

        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout, LocalAgentDescriptor.claudeCode.encodeActionResponse?(.permission(.allow)))
        let asked = await secondAsked.all
        XCTAssertEqual(asked.count, 1, "asked once more, not once per poll")
        XCTAssertEqual(asked.first?.sessionId, "restart-1")
        // It has what the launcher had left, less the margin, so the island
        // gives up before the launcher does.
        if let request = asked.first {
            let allowed = request.expiresAt.timeIntervalSince(request.createdAt)
            XCTAssertLessThan(allowed, AgentActionRequest.defaultTimeout - 0.5)
            XCTAssertGreaterThan(allowed, AgentActionRequest.defaultTimeout - 10)
        }
    }

    func testWithNoDevIslandRunningTheAgentAsksInItsOwnWayAtOnce() async throws {
        let port = try freePort()
        let home = try launcherHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let started = Date()
        let launcher = try LauncherRun(home: home, port: port, payload: permissionPayload(session: "absent"))
        let result = try await launcher.finish(within: 5)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout, "", "no answer: the Agent shows its own prompt")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "and is not kept waiting for an app that is not there")
    }

    func testADevIslandThatDoesNotComeBackIsWaitedForOnlySoLong() async throws {
        let port = try freePort()
        let home = try launcherHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let admission = LocalHookActionAdmission()
        let server = makeLocalHookServer(port: port)
        let asked = Requests()
        let quit = Gate()
        await server.start(agents: [.claudeCode], actionAdmission: admission, onActionRequest: { request, _ in
            await asked.add(request)
            await quit.wait()
            return nil
        }, onEvent: { _, _ in })
        try await waitUntilListening(port)

        let launcher = try LauncherRun(home: home, port: port, payload: permissionPayload(session: "gone"))
        try await asked.waitForCount(1)
        admission.depart()
        await quit.open()
        try await Task.sleep(for: .milliseconds(150))
        await server.stop()
        let quitAt = Date()

        let window = TimeInterval(LocalHooksInstaller.launcherReturnWindowSeconds)
        let result = try await launcher.finish(within: window + 6)
        let waited = Date().timeIntervalSince(quitAt)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout, "")
        XCTAssertGreaterThan(waited, window - 2, "it waited for the app to come back")
        XCTAssertLessThan(waited, window + 3, "and no longer")
    }

    func testTheLauncherNeverPrintsTheComingBackSignal() {
        let script = LocalHooksInstaller.launcherScript()
        XCTAssertTrue(script.contains("[ \"$ANSWER\" != '\(LocalHooksInstaller.departureResponse)' ]"))
        XCTAssertFalse(LocalHooksInstaller.departureResponse.contains("'"), "it is quoted in single quotes")
        // Waiting is only ever for an app that said it is coming back:
        // a refused connection on the first try exits at once.
        XCTAssertTrue(script.contains("elif [ \"$STATUS\" != 7 ] || [ \"$RETURN_BY\" = 0 ]; then"))
    }

    // MARK: - The listener

    func testAQuittingDevIslandTellsOnlyWaitingDecisionsToComeBack() async throws {
        let port = try freePort()
        let admission = LocalHookActionAdmission()
        let server = makeLocalHookServer(port: port)
        let asked = Requests()
        let quit = Gate()
        await server.start(agents: [.claudeCode], actionAdmission: admission, onActionRequest: { request, _ in
            await asked.add(request)
            await quit.wait()
            return nil
        }, onEvent: { _, _ in })
        try await waitUntilListening(port)

        // A decision is waiting when the app quits.
        let waiting = Task.detached {
            try Self.post(port: port, payload: Self.permissionPayload(session: "waiting"), mode: "action")
        }
        try await asked.waitForCount(1)
        admission.depart()
        await quit.open()
        let waitingAnswer = try await waiting.value
        XCTAssertEqual(waitingAnswer, LocalHooksInstaller.departureResponse)

        // A decision arriving while it quits is told the same.
        XCTAssertEqual(
            try Self.post(port: port, payload: Self.permissionPayload(session: "late"), mode: "action"),
            LocalHooksInstaller.departureResponse
        )
        // A lifecycle event is not a decision and gets nothing to wait for.
        XCTAssertEqual(
            try Self.post(port: port, payload: Self.permissionPayload(session: "passive"), mode: "passive"),
            "{}"
        )
        await server.stop()
    }

    func testSleepIsNotAQuit() async throws {
        // The Mac going to sleep withdraws admission too, and must keep
        // sending decisions back to the Agent: nothing will be listening
        // for them on the other side of the sleep.
        let port = try freePort()
        let admission = LocalHookActionAdmission()
        let server = makeLocalHookServer(port: port)
        await server.start(agents: [.claudeCode], actionAdmission: admission, onActionRequest: { _, _ in
            .permission(.allow)
        }, onEvent: { _, _ in })
        try await waitUntilListening(port)
        admission.withdraw()
        XCTAssertEqual(
            try Self.post(port: port, payload: Self.permissionPayload(session: "asleep"), mode: "action"),
            "{}"
        )
        await server.stop()
    }

    // MARK: - Pieces

    func testDepartingIsFinalForTheProcess() {
        let admission = LocalHookActionAdmission()
        let ticket = admission.capture()
        XCTAssertFalse(admission.isDeparting)
        admission.depart()
        XCTAssertTrue(admission.isDeparting)
        XCTAssertFalse(admission.isOpen)
        XCTAssertFalse(admission.permits(ticket))
        XCTAssertNil(admission.capture())
        admission.resume()
        XCTAssertFalse(admission.isOpen, "a wake after the quit began does not reopen it")
        XCTAssertTrue(admission.isDeparting)

        let sleeping = LocalHookActionAdmission()
        sleeping.withdraw()
        XCTAssertFalse(sleeping.isDeparting)
        sleeping.resume()
        XCTAssertTrue(sleeping.isOpen)
    }

    func testAReaskedRequestNeverHasMoreTimeThanItsLauncher() {
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let request = AgentActionRequest(
            source: "claude-code", sessionId: "s", kind: .permission,
            title: "Run", message: "pwd", createdAt: created
        )
        XCTAssertEqual(request.limited(toSeconds: 40).expiresAt, created.addingTimeInterval(40))
        XCTAssertEqual(request.limited(toSeconds: 500).expiresAt, request.expiresAt, "never longer")
        XCTAssertEqual(request.limited(toSeconds: 0).expiresAt, created.addingTimeInterval(1))
        XCTAssertEqual(request.limited(toSeconds: .nan).expiresAt, request.expiresAt)
        XCTAssertEqual(request.limited(toSeconds: 40).id, request.id)
    }

    // MARK: - Helpers

    private static func permissionPayload(session: String) -> Data {
        Data(#"""
        {"hook_event_name":"PermissionRequest","session_id":"\#(session)","cwd":"/tmp/dev-island-restart",\#
        "tool_name":"Bash","tool_input":{"command":"pwd","description":"Show the folder"}}
        """#.utf8)
    }

    private func permissionPayload(session: String) -> Data { Self.permissionPayload(session: session) }

    /// A HOME with the current launcher and the test listener's credential,
    /// as Dev Island installs them.
    private func launcherHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-restart-\(UUID().uuidString)")
        let authorization = home.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
        try FileManager.default.createDirectory(
            at: authorization.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try localHookTestAuthorization.headerFileData.write(to: authorization, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: authorization.path)
        try LocalHookLauncher.ensureInstalled(at: LocalHookLauncher.url(homeDirectory: home))
        return home
    }

    /// One POST as the launcher would send it, through curl.
    private static func post(port: Int, payload: Data, mode: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = [
            "--noproxy", "127.0.0.1", "-sf", "-m", "10", "-X", "POST",
            "http://127.0.0.1:\(port)\(LocalAgentDescriptor.claudeCode.endpointPath)",
            "-H", "Content-Type: application/json",
            "-H", "\(LocalHooksInstaller.requestHeaderName): \(LocalHooksInstaller.requestHeaderValue)",
            "-H", "\(LocalHooksInstaller.requestModeHeaderName): \(mode)",
            "-H", "\(LocalHookAuthorization.headerName): \(localHookTestAuthorization.headerValue)",
            "--data-binary", "@-",
        ]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(payload)
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw POSIXError(.ECONNREFUSED) }
        return String(decoding: data, as: UTF8.self)
    }

    private func freePort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else { throw POSIXError(.EIO) }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private func isListening(_ port: Int) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        } == 0
    }

    private func waitUntilListening(_ port: Int) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !isListening(port) {
            guard Date() < deadline else { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// The installed hook line, run by a shell as a vendor runs it.
private final class LauncherRun: @unchecked Sendable {
    struct Result {
        let status: Int32
        let stdout: String
    }

    private let process = Process()
    private let output = Pipe()

    init(home: URL, port: Int, payload: Data) throws {
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", LocalHooksInstaller(.claudeCode).hookCommand(for: "PermissionRequest", port: port),
        ]
        process.environment = environment
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(payload)
        try input.fileHandleForWriting.close()
    }

    var isRunning: Bool { process.isRunning }

    func finish(within seconds: TimeInterval) async throws -> Result {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning {
            guard Date() < deadline else {
                process.terminate()
                throw POSIXError(.ETIMEDOUT)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return Result(status: process.terminationStatus, stdout: String(decoding: data, as: UTF8.self))
    }
}

private actor Requests {
    private(set) var all: [AgentActionRequest] = []

    func add(_ request: AgentActionRequest) { all.append(request) }

    func waitForCount(_ count: Int) async throws {
        let deadline = Date().addingTimeInterval(5)
        while all.count < count {
            guard Date() < deadline else { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Holds a handler until the test lets it go.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
