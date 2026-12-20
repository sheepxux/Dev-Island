import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class HermesHookActivationTests: XCTestCase {
    private func makeConfig() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermes-activation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let config = directory.appendingPathComponent("config.yaml")
        try Data("model: fixture\n".utf8).write(to: config)
        return config
    }

    private func enableFixture(_ config: URL) throws {
        try Data("model: fixture\nplugins:\n  enabled: [dev-island]\n".utf8).write(to: config)
    }

    private func state(config: URL, sources: Set<String> = []) throws -> LocalAgentHookConnectionState {
        try XCTUnwrap(LocalAgentHookDiagnostics.snapshot(
            descriptors: [.hermes], configURLsBySource: ["hermes": config], hookEventSources: sources
        ).agents.first?.state)
    }

    func testOnlyTheMatchingReceiptPromotesInstalledHermesAndDoesNotWriteConfig() throws {
        let config = try makeConfig()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        try LocalHooksInstaller(.hermes).install(configURL: config)
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .configured,
                       "a receipt cannot authorize a prepared but disabled plugin")
        try enableFixture(config)
        let before = try Data(contentsOf: config)

        XCTAssertEqual(try state(config: config), .configured)
        XCTAssertEqual(try state(config: config, sources: ["openclaw", "codex"]), .configured)
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .connected)
        XCTAssertEqual(try Data(contentsOf: config), before)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: config.deletingLastPathComponent().appendingPathComponent("shell-hooks-allowlist.json").path
        ))
    }

    func testReceiptCannotRescueStaleRemovedOrMalformedConfig() throws {
        let config = try makeConfig()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .disconnected)
        try LocalHooksInstaller(.hermes).install(configURL: config, port: 9_999)
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .updateRequired)
        try LocalHooksInstaller(.hermes).install(configURL: config)
        try enableFixture(config)
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .connected)
        try LocalHooksInstaller(.hermes).uninstall(configURL: config)
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .disconnected)
        try Data("hooks: [unterminated".utf8).write(to: config)
        XCTAssertEqual(try state(config: config, sources: ["hermes"]), .disconnected)
    }

    func testCodexReceiptDoesNotBypassItsIndependentTrustProbe() throws {
        let config = try makeConfig()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        try Data("{}".utf8).write(to: config)
        try LocalHooksInstaller(.codex).install(configURL: config)
        let snapshot = LocalAgentHookDiagnostics.snapshot(
            descriptors: [.codex], configURLsBySource: ["codex": config],
            hookEventSources: ["codex", "hermes", "openclaw"]
        )
        XCTAssertEqual(snapshot.agents.first?.state, .configured)
    }

    func testRecoveryAndHistoryDoNotActivateHooksButIgnoredTransportReceiptDoes() async throws {
        let config = try makeConfig()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        try LocalHooksInstaller(.hermes).install(configURL: config)
        try enableFixture(config)
        let historical = AgentTask(
            id: "historical", source: "hermes", title: "Fixture history", status: .completed,
            createdAt: .now, updatedAt: .now, taskURL: ""
        )
        let store = TaskStore.presentationFixture(storedTaskHistory: [historical])
        await store.recoverHermesDesktopSessions { [.init(sessionId: "running", status: .working)] }
        XCTAssertEqual(store.tasks.count, 1)
        XCTAssertTrue(store.localHookEventSources.isEmpty)
        XCTAssertFalse(store.liveHookReportingSources.contains("hermes"))
        XCTAssertEqual(try state(config: config, sources: store.localHookEventSources), .configured)

        let smart = try XCTUnwrap(LocalAgentDescriptor.hermes.decodeEvent(Data(
            #"{"hook_event_name":"pre_approval_request","session_id":"running","extra":{"surface":"smart"}}"#.utf8
        )))
        XCTAssertEqual(smart.action, .ignored)
        await store.ingestLocalAgentEvent(source: "hermes", event: smart)
        XCTAssertEqual(try state(config: config, sources: store.localHookEventSources), .connected)
        XCTAssertEqual(store.tasks.count, 1, "receiving an ignored smart event must not manufacture another task")

        // OpenClaw admission inspects the real ~/.openclaw install, so use a
        // source whose receipt depends only on this store.
        await store.ingestLocalAgentEvent(source: "codex", event: .init(sessionId: "fixture", action: .running))
        store.resetLocalHookActivationEvidence(for: "hermes")
        XCTAssertEqual(store.localHookEventSources, ["codex"])
        XCTAssertEqual(try state(config: config, sources: store.localHookEventSources), .configured)
        store.resetLocalHookActivationEvidence()
        XCTAssertTrue(store.localHookEventSources.isEmpty)
    }

    func testListenerRetryClearsReceiptsBeforeRestartAndListeningDoesNotEraseNewReceipt() async {
        let restart = HermesActivationOperationGate()
        let store = TaskStore.localHookLifecycleFixture(restart: { _ in await restart.suspend() })
        await store.ingestLocalAgentEvent(source: "hermes", event: .init(sessionId: "old", action: .ignored))
        XCTAssertEqual(store.localHookEventSources, ["hermes"])

        store.retryLocalHookService()
        await restart.waitUntilEntered()
        XCTAssertTrue(store.localHookEventSources.isEmpty, "the old cycle must be cleared before restarting")
        await store.ingestLocalAgentEvent(source: "hermes", event: .init(sessionId: "new", action: .ignored))
        store.applyLocalHookServiceStatus(.listening, receiptBoundary: .distantFuture)
        XCTAssertEqual(store.localHookEventSources, ["hermes"], "ready cannot erase an event received before its callback")
        await restart.release()
        _ = await store.shutdown()
    }

    func testListenerFailureClearsPriorReceiptButDelayedBoundaryPreservesNewEvent() async {
        let store = TaskStore.presentationFixture()
        await store.ingestLocalAgentEvent(source: "hermes", event: .init(sessionId: "new", action: .ignored))
        store.applyLocalHookServiceStatus(.starting, receiptBoundary: .distantPast)
        XCTAssertEqual(store.localHookEventSources, ["hermes"], "a callback cannot erase a later arrival")
        store.applyLocalHookServiceStatus(.unavailable, receiptBoundary: .now)
        XCTAssertTrue(store.localHookEventSources.isEmpty)
    }

    func testResetClearsCachedHealthAndRejectsAReportingReadAlreadyInFlight() async {
        let store = TaskStore.presentationFixture()
        await store.ingestLocalAgentEvent(source: "hermes", event: .init(sessionId: "fixture", action: .ignored))
        let snapshot = LocalAgentReportingSnapshot(agents: [
            .init(source: "hermes", displayName: "Hermes Agent", hookState: .connected, state: .reporting),
        ], observedAt: .now)
        await store.refreshReportingHealth { _, _ in snapshot }
        XCTAssertEqual(store.reportingHealth, snapshot)

        let inspect = HermesActivationOperationGate()
        let pending = Task {
            await store.refreshReportingHealth { _, _ in
                await inspect.suspend()
                return snapshot
            }
        }
        await inspect.waitUntilEntered()
        store.resetLocalHookActivationEvidence(for: "hermes")
        XCTAssertNil(store.reportingHealth)
        await inspect.release()
        _ = await pending.value
        XCTAssertNil(store.reportingHealth, "an old connected snapshot must not revive cleared receipts")
    }

    func testResetRejectsInFlightConfiguredHealthEvenBeforeAnyReceipt() async {
        let store = TaskStore.presentationFixture()
        let inspect = HermesActivationOperationGate()
        let pending = Task {
            await store.refreshReportingHealth { _, _ in
                await inspect.suspend()
                return LocalAgentReportingSnapshot(agents: [
                    .init(source: "hermes", displayName: "Hermes Agent", hookState: .configured, state: .notReporting),
                ], observedAt: .now)
            }
        }
        await inspect.waitUntilEntered()
        store.resetLocalHookActivationEvidence(for: "hermes")
        XCTAssertTrue(store.localHookEventSources.isEmpty)
        await inspect.release()
        _ = await pending.value
        XCTAssertNil(store.reportingHealth, "empty receipt maps before and after reset must not admit an old config read")
    }
}

private actor HermesActivationOperationGate {
    private var entered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var resume: CheckedContinuation<Void, Never>?

    func suspend() async {
        entered = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
        await withCheckedContinuation { resume = $0 }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        resume?.resume()
        resume = nil
    }
}
