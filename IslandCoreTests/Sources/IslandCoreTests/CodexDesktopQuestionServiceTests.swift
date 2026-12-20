import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexDesktopQuestionServiceTests: XCTestCase {
    func testMissingDesktopWaitsWithoutConnectingAndStopSurvivesRetryWakeup() async {
        let fixture = ConnectionFixture(running: false)
        let coordinator = CodexQuestionCoordinator()
        let service = fixture.service(coordinator)
        defer { service.stop(); fixture.cancelAll() }

        XCTAssertEqual(coordinator.desktopConnectionState, .stopped)
        service.start()
        await fixture.waitForRetries(1)
        XCTAssertEqual(coordinator.desktopConnectionState, .notRunning)
        XCTAssertEqual(fixture.attempts.count, 0)

        let stopped = service.stop()
        fixture.finishRetry(0)
        await stopped?.value
        XCTAssertEqual(coordinator.desktopConnectionState, .stopped)
        XCTAssertEqual(fixture.attempts.count, 0)
    }

    func testUnsupportedVersionRemainsVisibleDuringRetryAndNeverEnablesQuestions() async {
        let fixture = ConnectionFixture()
        let coordinator = CodexQuestionCoordinator()
        let service = fixture.service(coordinator)
        defer { service.stop(); fixture.cancelAll() }

        service.start()
        await fixture.waitForAttempts(1)
        XCTAssertEqual(coordinator.desktopConnectionState, .connecting)
        fixture.failAttempt(0, with: .unsupportedDesktopVersion)
        await fixture.waitForRetries(1)
        XCTAssertEqual(coordinator.desktopConnectionState, .unsupportedVersion)
        fixture.finishRetry(0)
        await fixture.waitForAttempts(2)
        XCTAssertEqual(coordinator.desktopConnectionState, .unsupportedVersion,
                       "a background retry must not flash a misleading Connecting state")

        let stopped = service.stop()
        fixture.failAttempt(1, with: .unsupportedDesktopVersion)
        await stopped?.value
        XCTAssertEqual(coordinator.desktopConnectionState, .stopped)
        XCTAssertTrue(coordinator.entries.isEmpty)
    }

    func testCancelledGenerationCannotReplaceNewConnectionFailureState() async {
        let fixture = ConnectionFixture()
        let coordinator = CodexQuestionCoordinator()
        let service = fixture.service(coordinator)
        defer { service.stop(); fixture.cancelAll() }

        service.start()
        await fixture.waitForAttempts(1)
        let oldLoop = service.stop()
        service.start()
        await fixture.waitForAttempts(2)
        fixture.failAttempt(1, with: .unsupportedDesktopVersion)
        await fixture.waitForRetries(1)
        XCTAssertEqual(coordinator.desktopConnectionState, .unsupportedVersion)

        fixture.failAttempt(0, with: .untrustedPeer)
        await oldLoop?.value
        XCTAssertEqual(coordinator.desktopConnectionState, .unsupportedVersion)

        let currentLoop = service.stop()
        fixture.finishRetry(0)
        await currentLoop?.value
        XCTAssertEqual(coordinator.desktopConnectionState, .stopped)
    }

    func testDesktopLaunchingBetweenRetriesChangesNotRunningToConnecting() async {
        let fixture = ConnectionFixture(running: false)
        let coordinator = CodexQuestionCoordinator()
        let service = fixture.service(coordinator)
        defer { service.stop(); fixture.cancelAll() }

        service.start()
        await fixture.waitForRetries(1)
        fixture.running = true
        fixture.finishRetry(0)
        await fixture.waitForAttempts(1)
        XCTAssertEqual(coordinator.desktopConnectionState, .connecting)
        fixture.failAttempt(0, with: .endpointUnavailable)
        await fixture.waitForRetries(2)
        XCTAssertEqual(coordinator.desktopConnectionState, .unavailable,
                       "a running App without a reachable endpoint is not Not running")

        let stopped = service.stop()
        fixture.finishRetry(1)
        await stopped?.value
    }

    func testOnlyTransientFailuresUseReconnectingAfterAConnection() {
        for error in [CodexDesktopConnectionError.connectionClosed, .deadlineExceeded, .endpointUnavailable] {
            XCTAssertEqual(CodexDesktopQuestionService.connectionState(after: error,
                desktopIsRunning: true, previouslyConnected: true), .reconnecting)
            XCTAssertEqual(CodexDesktopQuestionService.connectionState(after: error,
                desktopIsRunning: true, previouslyConnected: false), .unavailable)
        }
        for error in [CodexDesktopConnectionError.untrustedPeer, .unsafeEndpoint, .invalidFrame] {
            XCTAssertEqual(CodexDesktopQuestionService.connectionState(after: error,
                desktopIsRunning: true, previouslyConnected: true), .unavailable)
        }
        XCTAssertEqual(CodexDesktopQuestionService.connectionState(after: CodexDesktopConnectionError.unsupportedDesktopVersion,
            desktopIsRunning: true, previouslyConnected: true), .unsupportedVersion)
        XCTAssertEqual(CodexDesktopQuestionService.connectionState(after: CodexDesktopConnectionError.endpointUnavailable,
            desktopIsRunning: false, previouslyConnected: true), .notRunning)
    }
}

/// Continuation-controlled attempts deliberately ignore cancellation so tests
/// can deliver an old result after stop/restart without clocks or a real App.
@MainActor
private final class ConnectionFixture {
    var running: Bool
    private(set) var attempts: [CheckedContinuation<CodexDesktopConnection, Error>?] = []
    private var retries: [CheckedContinuation<Void, Error>?] = []
    private var attemptObservers: [CheckedContinuation<Void, Never>] = []
    private var retryObservers: [CheckedContinuation<Void, Never>] = []

    init(running: Bool = true) { self.running = running }

    func service(_ coordinator: CodexQuestionCoordinator) -> CodexDesktopQuestionService {
        CodexDesktopQuestionService(coordinator: coordinator,
            connect: { try await self.connect() },
            desktopIsRunning: { self.running },
            waitBeforeRetry: { _ in try await self.wait() })
    }

    func waitForAttempts(_ count: Int) async {
        while attempts.count < count {
            await withCheckedContinuation { attemptObservers.append($0) }
        }
    }

    func waitForRetries(_ count: Int) async {
        while retries.count < count {
            await withCheckedContinuation { retryObservers.append($0) }
        }
    }

    func failAttempt(_ index: Int, with error: CodexDesktopConnectionError) {
        let attempt = attempts[index]
        attempts[index] = nil
        attempt?.resume(throwing: error)
    }

    func finishRetry(_ index: Int) {
        let retry = retries[index]
        retries[index] = nil
        retry?.resume()
    }

    func cancelAll() {
        for index in attempts.indices { failAttempt(index, with: .connectionClosed) }
        for index in retries.indices {
            let retry = retries[index]
            retries[index] = nil
            retry?.resume(throwing: CancellationError())
        }
    }

    private func connect() async throws -> CodexDesktopConnection {
        try await withCheckedThrowingContinuation { continuation in
            attempts.append(continuation)
            let observers = attemptObservers
            attemptObservers.removeAll()
            observers.forEach { $0.resume() }
        }
    }

    private func wait() async throws {
        try await withCheckedThrowingContinuation { continuation in
            retries.append(continuation)
            let observers = retryObservers
            retryObservers.removeAll()
            observers.forEach { $0.resume() }
        }
    }
}
