import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class TaskNavigationResultTests: XCTestCase {
    private let threadID = "11111111-2222-3333-4444-555555555555"

    func testAcceptedSessionURLReturnsHandoffWithoutTryingAnotherTarget() {
        let fixture = Fixture()
        fixture.link = URL(string: "codex://threads/\(threadID)")
        fixture.openResult = true
        let store = fixture.store()

        XCTAssertEqual(store.navigateToTask(task()), .handoffRequested)
        XCTAssertEqual(fixture.events, ["resolve", "open:codex"])
    }

    func testRejectedDeepLinkCanActivateKnownHostWithoutClaimingSessionArrival() {
        let fixture = Fixture()
        fixture.link = URL(string: "codex://threads/\(threadID)")
        fixture.activateResult = true
        let store = fixture.store()

        XCTAssertEqual(store.navigateToTask(task()), .handoffRequested)
        XCTAssertEqual(fixture.events, ["resolve", "open:codex", "activate"])
    }

    func testAcceptedFinderFallbackIsDistinctFromAHostHandoff() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Fixture()
        fixture.openResult = true
        let store = fixture.store()

        XCTAssertEqual(store.navigateToTask(task(url: root.absoluteString)), .fallbackOpened)
        XCTAssertEqual(fixture.events, ["resolve", "activate", "open:file"])
        XCTAssertEqual(fixture.opened.map(\.standardizedFileURL), [root.standardizedFileURL])
    }

    func testRejectedFallbackReportsUnavailableInsteadOfOpenedFolder() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Fixture()
        let store = fixture.store()

        XCTAssertEqual(store.navigateToTask(task(url: root.absoluteString)), .unavailable)
        XCTAssertEqual(fixture.events, ["resolve", "activate", "open:file"])
    }

    func testInvalidFallbackNeverReachesLaunchServices() {
        let fixture = Fixture()
        let store = fixture.store()

        XCTAssertEqual(store.navigateToTask(task(url: "https://untrusted.invalid")), .unavailable)
        XCTAssertEqual(fixture.events, ["resolve", "activate"])
        XCTAssertTrue(fixture.opened.isEmpty)
    }

    func testValidManusBrowserFallbackReportsTheActualOpenResult() {
        let fixture = Fixture()
        let store = fixture.store()
        let remote = AgentTask(id: "task_1", source: "manus", title: "Synthetic task", status: .running,
            createdAt: .distantPast, updatedAt: .distantPast, taskURL: "https://manus.im/app/task_1")

        XCTAssertEqual(store.navigateToTask(remote), .unavailable)
        fixture.openResult = true
        XCTAssertEqual(store.navigateToTask(remote), .fallbackOpened)
    }

    func testNativeCodexRecoveryReportsRejectedURLAndNeverOpensUnvalidatedThread() {
        let fixture = Fixture()
        let store = fixture.store()

        XCTAssertFalse(store.openCodexQuestion(conversationID: threadID))
        XCTAssertEqual(fixture.opened.map(\.absoluteString), ["codex://threads/\(threadID)"])
        XCTAssertFalse(store.openCodexQuestion(conversationID: "../other?x=1"))
        XCTAssertEqual(fixture.opened.count, 1)
        fixture.openResult = true
        XCTAssertTrue(store.openCodexQuestion(conversationID: threadID))
    }

    func testLegacyBoolKeepsAppHandoffMeaningWhileNewResultReportsFallbackSuccess() {
        let fixture = Fixture()
        fixture.openResult = true
        let store = fixture.store()
        let remote = AgentTask(id: "task_1", source: "manus", title: "Synthetic task", status: .running,
            createdAt: .distantPast, updatedAt: .distantPast, taskURL: "https://manus.im/app/task_1")

        XCTAssertFalse(store.jumpToTask(remote))
        XCTAssertEqual(store.navigateToTask(remote), .fallbackOpened)
    }

    func testAwaitedHandoffDoesNotFinishBeforeHostResult() async {
        let fixture = Fixture()
        let held = HeldNavigation()
        fixture.asyncActivation = { _, _ in await held.run() }
        let store = fixture.store()
        var completed = false
        let operation = Task { @MainActor in
            let result = await store.navigateToTaskAwaitingHandoff(self.task())
            completed = true
            return result
        }
        await held.waitUntilStarted()
        XCTAssertFalse(completed)
        XCTAssertTrue(fixture.opened.isEmpty)
        held.resume(true)
        let result = await operation.value
        XCTAssertEqual(result, .handoffRequested)
    }

    func testCancelledCallerCannotOpenFallbackAfterLateFailure() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Fixture()
        let held = HeldNavigation()
        var cancellation: TaskNavigationCancellation?
        fixture.asyncActivation = { _, token in cancellation = token; return await held.run() }
        fixture.openResult = true
        let store = fixture.store()
        let operation = Task { await store.navigateToTaskAwaitingHandoff(self.task(url: root.absoluteString)) }
        await held.waitUntilStarted()
        operation.cancel()
        XCTAssertTrue(try XCTUnwrap(cancellation).isCancelled)
        held.resume(false)
        let result = await operation.value
        XCTAssertEqual(result, .cancelled)
        XCTAssertTrue(fixture.opened.isEmpty)
    }

    func testNewNavigationRetiresOldSuccessAndFailureWithoutFallback() async throws {
        for lateResult in [true, false] {
            let fixture = Fixture()
            let held = HeldNavigation()
            var oldCancellation: TaskNavigationCancellation?
            fixture.asyncActivation = { task, token in
                if task.id == "old" { oldCancellation = token; return await held.run() }
                return true
            }
            let store = fixture.store()
            let oldTask = AgentTask(id: "old", source: "codex", title: "Synthetic old task", status: .running,
                                    createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
            let old = Task { await store.navigateToTaskAwaitingHandoff(oldTask) }
            await held.waitUntilStarted()
            let currentResult = await store.navigateToTaskAwaitingHandoff(task())
            XCTAssertEqual(currentResult, .handoffRequested)
            XCTAssertTrue(try XCTUnwrap(oldCancellation).isCancelled)
            held.resume(lateResult)
            let oldResult = await old.value
            XCTAssertEqual(oldResult, .cancelled)
            XCTAssertTrue(fixture.opened.isEmpty)
        }
    }

    func testSynchronousCompatibilityRetiresOldWorkerAndUsesOnlyImmediateActivation() async throws {
        let fixture = Fixture()
        let held = HeldNavigation()
        var cancellation: TaskNavigationCancellation?
        fixture.asyncActivation = { _, token in cancellation = token; return await held.run() }
        fixture.activateResult = true
        let store = fixture.store()
        let old = Task { await store.navigateToTaskAwaitingHandoff(self.task()) }
        await held.waitUntilStarted()
        XCTAssertTrue(store.jumpToTask(task()))
        XCTAssertTrue(try XCTUnwrap(cancellation).isCancelled)
        XCTAssertEqual(fixture.events.filter { $0 == "activateAsync" }.count, 1)
        XCTAssertEqual(fixture.events.filter { $0 == "activate" }.count, 1)
        held.resume(true)
        let result = await old.value
        XCTAssertEqual(result, .cancelled)
    }

    func testPrecancelledCallerDoesNotResolveOrOpenAnyDestination() async {
        let fixture = Fixture()
        let store = fixture.store()
        let operation = Task { await store.navigateToTaskAwaitingHandoff(self.task()) }
        operation.cancel()
        let result = await operation.value
        XCTAssertEqual(result, .cancelled)
        XCTAssertTrue(fixture.events.isEmpty)
    }

    func testShutdownRetiresAndJoinsOutstandingNavigation() async throws {
        let fixture = Fixture()
        let held = HeldNavigation()
        var cancellation: TaskNavigationCancellation?
        fixture.asyncActivation = { _, token in cancellation = token; return await held.run() }
        let store = fixture.store()
        let old = Task { await store.navigateToTaskAwaitingHandoff(self.task()) }
        await held.waitUntilStarted()
        let token = try XCTUnwrap(cancellation)
        var shutdownFinished = false
        let shutdown = Task { @MainActor in
            _ = await store.shutdown()
            shutdownFinished = true
        }
        for _ in 0..<100 where !token.isCancelled { await Task.yield() }
        XCTAssertTrue(token.isCancelled)
        XCTAssertFalse(shutdownFinished)
        held.resume(true)
        let result = await old.value
        XCTAssertEqual(result, .cancelled)
        await shutdown.value
        XCTAssertTrue(shutdownFinished)
        XCTAssertTrue(fixture.opened.isEmpty)
    }

    private func task(url: String = "") -> AgentTask {
        AgentTask(id: threadID, source: "codex", title: "Synthetic session", status: .running,
                  createdAt: .distantPast, updatedAt: .distantPast, taskURL: url)
    }

    private func temporaryProject() throws -> URL {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = repository.appendingPathComponent(".build/navigation-tests/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    private final class Fixture {
        var link: URL?
        var activateResult = false
        var openResult = false
        var events: [String] = []
        var opened: [URL] = []
        var asyncActivation: (@MainActor (AgentTask, TaskNavigationCancellation) async -> Bool)?

        func store() -> TaskStore {
            TaskStore.destinationTestStore(tasks: [], taskNavigation: .init(
                sessionDeepLink: { [self] _ in events.append("resolve"); return link },
                activateHost: { [self] _ in events.append("activate"); return activateResult },
                activateHostAwaitingHandoff: { [self] task, cancellation in
                    events.append("activateAsync")
                    if let asyncActivation { return await asyncActivation(task, cancellation) }
                    return activateResult
                }
            ), openDestination: { [self] url in
                opened.append(url)
                events.append("open:\(url.scheme ?? "none")")
                return openResult
            })
        }
    }

    @MainActor
    private final class HeldNavigation {
        private var completion: CheckedContinuation<Bool, Never>?
        private var started: CheckedContinuation<Void, Never>?

        func run() async -> Bool {
            await withCheckedContinuation {
                completion = $0
                started?.resume()
                started = nil
            }
        }

        func waitUntilStarted() async {
            if completion != nil { return }
            await withCheckedContinuation { started = $0 }
        }

        func resume(_ result: Bool) {
            completion?.resume(returning: result)
            completion = nil
        }
    }
}
