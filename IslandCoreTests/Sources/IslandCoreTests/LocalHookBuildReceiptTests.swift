import Darwin
import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class LocalHookBuildReceiptTests: XCTestCase {
    private let build = OpenClawHookPack.currentBuildIdentifier
    private var storageFixture: OpenClawStorageTestFixture!
    private var storage: OpenClawStorageAdmission.Snapshot!
    private var loadedStorage: OpenClawLoadedStorageIdentity { storage.loaded }

    override func setUpWithError() throws {
        storageFixture = try OpenClawStorageTestFixture()
        storage = try OpenClawStorageAdmission.capture(configURL: storageFixture.config, volumeInspector: storageFixture.inspector)
    }

    override func tearDownWithError() throws {
        storageFixture?.remove()
        storageFixture = nil
        storage = nil
    }

    private func storageStore() throws -> TaskStore {
        TaskStore.openClawStorageFixture(configURL: storageFixture.config, volumeInspector: storageFixture.inspector)
    }

    func testOnlyCurrentOpenClawActivityRecordsOneBoundedReceipt() throws {
        let authority = LocalHookBuildReceiptAuthority()
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        XCTAssertNil(authority.issue(source: "hermes", serve: serve))
        XCTAssertFalse(permit.hasReceivedCurrentActivity)
        XCTAssertFalse(permit.recordCurrentActivity(source: "openclaw", event: try event(build: nil)))
        XCTAssertFalse(permit.recordCurrentActivity(source: "openclaw", event: try event(build: String(repeating: "b", count: 64))))
        XCTAssertFalse(permit.recordCurrentActivity(source: "hermes", event: try event()))
        XCTAssertFalse(permit.hasReceivedCurrentActivity)

        let current = try event()
        XCTAssertTrue(permit.recordCurrentActivity(source: "openclaw", event: current))
        let receiptRevision = authority.revision
        for _ in 0..<1_000 {
            XCTAssertTrue(permit.recordCurrentActivity(source: "openclaw", event: current))
        }
        XCTAssertEqual(authority.revision, receiptRevision, "Repeated activity must not grow or republish receipt state")
        XCTAssertTrue(permit.hasReceivedCurrentActivity)
    }

    func testActivationResetRejectsAnAlreadyAdmittedLateEvent() throws {
        let authority = LocalHookBuildReceiptAuthority()
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let old = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        XCTAssertTrue(old.recordCurrentActivity(source: "openclaw", event: try event()))
        authority.advanceActivation()
        XCTAssertFalse(old.isCurrent)
        XCTAssertFalse(old.hasReceivedCurrentActivity)
        XCTAssertFalse(old.recordCurrentActivity(source: "openclaw", event: try event()))
        let fresh = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        XCTAssertTrue(fresh.isCurrent)
        XCTAssertFalse(fresh.hasReceivedCurrentActivity)
        XCTAssertTrue(fresh.recordCurrentActivity(source: "openclaw", event: try event()))
        XCTAssertFalse(old.hasReceivedCurrentActivity)
    }

    func testServeReplacementRevokesOldPermitsEvenIfTheNumericTokenIsReused() throws {
        let authority = LocalHookBuildReceiptAuthority()
        let first = authority.beginServe(serverToken: 7, expectedBuildIdentifier: build)
        let old = try XCTUnwrap(authority.issue(source: "openclaw", serve: first))
        XCTAssertTrue(old.recordCurrentActivity(source: "openclaw", event: try event()))
        let second = authority.beginServe(serverToken: 7, expectedBuildIdentifier: build)
        let fresh = try XCTUnwrap(authority.issue(source: "openclaw", serve: second))
        XCTAssertFalse(old.isCurrent)
        XCTAssertNil(authority.issue(source: "openclaw", serve: first))
        XCTAssertFalse(old.recordCurrentActivity(source: "openclaw", event: try event()))
        authority.retireServe(first)
        XCTAssertTrue(fresh.isCurrent, "A delayed old retire/status must not revoke the replacement")
        XCTAssertTrue(fresh.recordCurrentActivity(source: "openclaw", event: try event()))
        authority.retireServe(second)
        XCTAssertFalse(fresh.isCurrent)
        XCTAssertFalse(fresh.hasReceivedCurrentActivity)
        XCTAssertFalse(fresh.recordCurrentActivity(source: "openclaw", event: try event()))
    }

    func testDeliveryContextCannotBeBorrowedByAnotherSourceOrEvent() throws {
        let authority = LocalHookBuildReceiptAuthority()
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let current = try event()
        let context = LocalHookBuildReceiptContext.Delivery(source: "openclaw", event: current, permit: permit)
        XCTAssertNil(context.admit(source: "hermes", event: current, authority: authority, storage: storage))
        XCTAssertNil(context.admit(source: "openclaw", event: try event(session: "agent:main:other"), authority: authority, storage: storage))
        XCTAssertNil(context.admit(source: "openclaw", event: current, authority: LocalHookBuildReceiptAuthority(), storage: storage))
        XCTAssertFalse(permit.hasReceivedCurrentActivity)
        let bound = try XCTUnwrap(context.admit(source: "openclaw", event: current, authority: authority, storage: storage))
        XCTAssertNotEqual(bound, permit, "A storage-bound capability is distinct from the original admission token")
        XCTAssertTrue(bound.hasReceivedCurrentActivity)
    }

    func testDistinctStorageSnapshotsNeverCompareEqualOrReviveARevokedBoundPermit() throws {
        let authority = LocalHookBuildReceiptAuthority()
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let event = try event()
        let context = LocalHookBuildReceiptContext.Delivery(source: "openclaw", event: event, permit: permit)
        let fresh = try OpenClawStorageAdmission.capture(configURL: storageFixture.config,
            volumeInspector: storageFixture.inspector)
        XCTAssertEqual(fresh.fingerprint, storage.fingerprint)
        let first = try XCTUnwrap(context.admit(source: "openclaw", event: event, authority: authority, storage: storage))
        let second = try XCTUnwrap(context.admit(source: "openclaw", event: event, authority: authority, storage: fresh))
        XCTAssertNotEqual(first, second, "Each validation snapshot has an independently revocable lifetime")
        storage.revoke()
        XCTAssertFalse(first.isCurrent)
        XCTAssertFalse(first.hasReceivedCurrentActivity)
        XCTAssertFalse(first.recordCurrentActivity(source: "openclaw", event: event))
        XCTAssertTrue(second.isCurrent)
        XCTAssertTrue(second.hasReceivedCurrentActivity)
        XCTAssertNil(context.admit(source: "openclaw", event: event, authority: authority, storage: storage))
        XCTAssertNotEqual(first, second)
    }

    func testStoreSeparatesRawActivityFromCurrentReceiptAndChecksRevocationImmediately() async throws {
        let store = try storageStore()
        let authority = store.localHookBuildReceiptAuthority
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let current = try event()
        await store.ingestLocalAgentEvent(source: "openclaw", event: current)
        XCTAssertTrue(store.localHookEventSources.contains("openclaw"))
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity, "Direct ingestion has no authenticated admission permit")
        await deliver(current, permit: permit, to: store)
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity)

        store.resetLocalHookActivationEvidence(for: "hermes")
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity, "An unrelated source and health revision must not revoke it")
        authority.retireServe(serve)
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity, "Projection must observe revocation before any status callback")
        await deliver(current, permit: permit, to: store)
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
        _ = await store.shutdown()
    }

    func testStoreResetAndShutdownNeverRegrantAnOldQueuedPermit() async throws {
        let store = try storageStore()
        let authority = store.localHookBuildReceiptAuthority
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let old = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let current = try event()
        await deliver(current, permit: old, to: store)
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity)
        store.resetLocalHookActivationEvidence(for: "openclaw")
        await deliver(current, permit: old, to: store)
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
        let fresh = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        await deliver(current, permit: fresh, to: store)
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity)
        _ = await store.shutdown()
        await deliver(current, permit: fresh, to: store)
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
    }

    func testDelayedConfigurationScanCannotRevokeAReplacementOrAnABAReceipt() async throws {
        let store = try storageStore()
        let authority = store.localHookBuildReceiptAuthority
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let old = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let beforeFirstActivity = store.openClawPluginActivityRevision
        await deliver(try event(), permit: old, to: store)
        XCTAssertFalse(store.invalidateOpenClawPluginActivity(ifRevision: beforeFirstActivity))
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity, "First current activity supersedes an older scan")
        let oldRevision = store.openClawPluginActivityRevision
        store.resetLocalHookActivationEvidence(for: "openclaw")
        let fresh = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        await deliver(try event(), permit: fresh, to: store)
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity)
        XCTAssertNotEqual(store.openClawPluginActivityRevision, oldRevision)
        XCTAssertFalse(store.invalidateOpenClawPluginActivity(ifRevision: oldRevision))
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity, "A Boolean true/false/true cycle is a different scope")

        let currentRevision = store.openClawPluginActivityRevision
        XCTAssertTrue(store.invalidateOpenClawPluginActivity(ifRevision: currentRevision))
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
        XCTAssertFalse(fresh.recordCurrentActivity(source: "openclaw", event: try event()))
        XCTAssertTrue(store.localHookEventSources.contains("openclaw"), "Readback invalidates build evidence without erasing raw activity")
        XCTAssertFalse(store.invalidateOpenClawPluginActivity(ifRevision: currentRevision))

        let beforeServeReplacement = store.openClawPluginActivityRevision
        let replacement = authority.beginServe(serverToken: 2, expectedBuildIdentifier: build)
        let replacementPermit = try XCTUnwrap(authority.issue(source: "openclaw", serve: replacement))
        XCTAssertFalse(store.invalidateOpenClawPluginActivity(ifRevision: beforeServeReplacement))
        XCTAssertTrue(replacementPermit.isCurrent, "A new serve is protected before its first receipt")
        await deliver(try event(), permit: replacementPermit, to: store)
        XCTAssertFalse(store.invalidateOpenClawPluginActivity(ifRevision: currentRevision))
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity)
        _ = await store.shutdown()
    }

    func testPassiveObserverEventsPreserveFIFOAndTheirExactReceiptPermits() async throws {
        let authority = LocalHookBuildReceiptAuthority()
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let old = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let pause = BuildReceiptPause()
        let probe = BuildReceiptDeliveryProbe(authority: authority, storage: storage)
        let delivery = LocalHookEventDelivery(onEvent: { source, event in
            if event.sessionId == "blocker" { await pause.hold() }
            await probe.record(source: source, event: event)
        }, isLive: { true })
        await delivery.enqueuePassive(source: "openclaw", event: .init(sessionId: "blocker", action: .ignored))
        do {
            try await waitUntilEntered(pause, phase: "receipt-fifo.blocker.entered")
            authority.advanceActivation()
            let fresh = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
            let firstCurrent = try event(session: "agent:main:first")
            let firstLegacy = try event(session: "agent:main:first", build: nil)
            let secondCurrent = try event(session: "agent:main:second")
            let secondLegacy = try event(session: "agent:main:second", build: nil)
            await delivery.enqueuePassive(source: "openclaw", event: firstCurrent, receiptPermit: old)
            await delivery.enqueuePassive(source: "openclaw", event: firstLegacy, receiptPermit: fresh)
            await delivery.enqueuePassive(source: "openclaw", event: secondLegacy, receiptPermit: old)
            await delivery.enqueuePassive(source: "openclaw", event: secondCurrent, receiptPermit: fresh)
            let queued = await delivery.queuedEventCount(source: "openclaw")
            XCTAssertEqual(queued, 4, "Observer/receipt events are ordered effects, not replaceable owner state")
            await pause.release()
            let flushed = await delivery.deliverBeforeAction(source: "openclaw", event: nil, receiptPermit: fresh)
            XCTAssertTrue(flushed)
            let records = await probe.records
            XCTAssertEqual(records.map(\.event), [
                .init(sessionId: "blocker", action: .ignored),
                firstCurrent, firstLegacy, secondLegacy, secondCurrent,
            ], "Every event must reach its callback in arrival order")
            XCTAssertEqual(records.map(\.permit), [nil, old, fresh, old, fresh],
                           "Each event must retain its own admission permit")
            XCTAssertEqual(records.map(\.admitted), [false, false, false, false, true],
                           "Neither an old permit nor a fresh permit on legacy activity can grant a receipt")
            XCTAssertFalse(old.isCurrent)
            XCTAssertFalse(old.hasReceivedCurrentActivity)
            XCTAssertFalse(old.recordCurrentActivity(source: "openclaw", event: firstCurrent),
                           "Later fresh activity must never revive the revoked queued permit")
            XCTAssertTrue(fresh.isCurrent)
            XCTAssertTrue(fresh.hasReceivedCurrentActivity)
        } catch {
            await pause.release()
            await delivery.stop()
            throw error
        }
        await delivery.stop()
    }

    func testAnActionBarrierWithoutAnEventCannotGrantReceipt() async throws {
        let authority = LocalHookBuildReceiptAuthority()
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let probe = BuildReceiptDeliveryProbe(authority: authority, storage: storage)
        let delivery = LocalHookEventDelivery(onEvent: { source, event in
            await probe.record(source: source, event: event)
        }, isLive: { true })
        let delivered = await delivery.deliverBeforeAction(source: "openclaw", event: nil, receiptPermit: permit)
        XCTAssertTrue(delivered)
        let records = await probe.records
        XCTAssertTrue(records.isEmpty)
        XCTAssertFalse(permit.hasReceivedCurrentActivity)
        await delivery.stop()
    }

    func testEventAlreadyInsideCallbackCannotConfirmAfterConfigurationReset() async throws {
        let store = try storageStore()
        let authority = store.localHookBuildReceiptAuthority
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: build)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        let pause = BuildReceiptPause()
        let delivery = LocalHookEventDelivery(onEvent: { source, event in
            await pause.hold()
            await store.ingestLocalAgentEvent(source: source, event: event)
        }, isLive: { true })
        await delivery.enqueuePassive(source: "openclaw", event: try event(), receiptPermit: permit)
        do {
            try await waitUntilEntered(pause, phase: "activation-reset.callback.entered")
            store.resetLocalHookActivationEvidence(for: "openclaw")
            await pause.release()
            let flushed = await delivery.deliverBeforeAction(source: "openclaw", event: nil)
            XCTAssertTrue(flushed)
            XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
        } catch {
            await pause.release()
            await delivery.stop()
            _ = await store.shutdown()
            throw error
        }
        await delivery.stop()
        _ = await store.shutdown()
    }

    func testAuthenticatedListenerBindsReceiptBeforeDelayedCallbackAndRotatesScopeWithToken() async throws {
        let port = try availableLoopbackPort()
        let credentials = BuildReceiptAuthorizationSequence()
        // A replacement bind may briefly overlap the retiring listener. Allow
        // bounded bind retries within this fixture's two-second deadline, without
        // inheriting the production five-second recovery backoff.
        let server = LocalHookServer(port: port,
            retryPolicy: .init(maxConsecutiveFailures: 20, delayAfterFailure: { _ in .milliseconds(20) }),
            authorizationProvider: { credentials.next() }, suppressFrameworkLogs: true)
        let authority = server.buildReceiptAuthority
        let pause = BuildReceiptPause()
        let probe = BuildReceiptDeliveryProbe(authority: authority, storage: storage)
        let diagnostics: @Sendable () async -> String = {
            let status = await server.statusSnapshot()
            let operations = await server.lifecycleOperationCounts()
            let records = await probe.records
            return "status=\(status), serveAttempts=\(credentials.invocationCount), receiptRevision=\(authority.revision), "
                + "operations=\(operations), records=\(records.map(\.event.sessionId))"
        }
        await server.start(agents: [.openClaw], onEvent: { source, event in
            if event.sessionId == "agent:main:late-admission" { await pause.hold() }
            await probe.record(source: source, event: event)
        })
        do {
            try await waitUntil(phase: "initial-listener.ready", diagnostics: diagnostics) {
                await server.statusSnapshot() == .listening
            }
            let firstToken = try XCTUnwrap(credentials.currentHeaderValue)
            try await postBuildActivity(port: port, session: "initial", authorizationHeader: firstToken)
            try await waitUntil(phase: "initial-activity.delivered", diagnostics: diagnostics) {
                await probe.records.count == 1
            }
            let initialRecords = await probe.records
            let first = try XCTUnwrap(initialRecords.first)
            XCTAssertEqual(first.event.openClawPluginBuildStatus, .current)
            XCTAssertNil(first.event.openClawPluginBuildLabel)
            XCTAssertTrue(first.admitted)

            try await postBuildActivity(port: port, session: "late-admission", authorizationHeader: firstToken)
            try await waitUntilEntered(pause, phase: "late-admission.callback.entered", diagnostics: diagnostics)
            authority.advanceActivation()
            XCTAssertFalse(first.permit?.hasReceivedCurrentActivity ?? true)
            await pause.release()
            try await waitUntil(phase: "late-admission.released", diagnostics: diagnostics) {
                await probe.records.count == 2
            }
            let afterLate = await probe.records
            XCTAssertFalse(afterLate[1].admitted)

            try await postBuildActivity(port: port, session: "new-activation", authorizationHeader: firstToken)
            try await waitUntil(phase: "new-activation.delivered", diagnostics: diagnostics) {
                await probe.records.count == 3
            }
            let beforeRestart = await probe.records
            XCTAssertTrue(beforeRestart[2].admitted)
            await server.restart()
            XCTAssertFalse(beforeRestart[2].permit?.isCurrent ?? true)
            try await waitUntil(phase: "replacement-listener.ready", diagnostics: diagnostics) {
                await server.statusSnapshot() == .listening
            }
            let replacementToken = try XCTUnwrap(credentials.currentHeaderValue)
            XCTAssertNotEqual(replacementToken, firstToken)
            try await postBuildActivity(port: port, session: "old-token", authorizationHeader: firstToken)
            try await postBuildActivity(port: port, session: "new-listener", authorizationHeader: replacementToken)
            try await waitUntil(phase: "replacement-activity.delivered", diagnostics: diagnostics) {
                await probe.records.count == 4
            }
            let afterRestart = await probe.records
            XCTAssertEqual(afterRestart.map(\.event.sessionId), ["agent:main:initial", "agent:main:late-admission",
                "agent:main:new-activation", "agent:main:new-listener"])
            XCTAssertTrue(afterRestart[3].admitted)
            await server.stop()
            XCTAssertFalse(afterRestart[3].permit?.hasReceivedCurrentActivity ?? true)
        } catch {
            let state = await diagnostics()
            await pause.release()
            await server.stop()
            throw BuildReceiptFixtureError.failure(phase: "authenticated-listener", detail: "\(error); \(state)")
        }
    }

    private func event(session: String = "agent:main:receipt", build: String? = OpenClawHookPack.currentBuildIdentifier) throws -> LocalAgentEvent {
        try XCTUnwrap(OpenClawEvent(event: .runStart, sessionKey: session,
            observerId: "observer-1", eventSequence: 1, runId: "run-1", pluginBuild: build, loadedStorage: loadedStorage).normalized)
            .resolvingOpenClawPluginBuild(expected: OpenClawPluginBuildLabel(self.build))
    }

    private func deliver(_ event: LocalAgentEvent, permit: LocalHookBuildReceiptAuthority.Permit, to store: TaskStore) async {
        let context = LocalHookBuildReceiptContext.Delivery(source: "openclaw", event: event, permit: permit)
        await LocalHookBuildReceiptContext.$current.withValue(context) {
            await store.ingestLocalAgentEvent(source: "openclaw", event: event)
        }
    }

    private func waitUntilEntered(_ pause: BuildReceiptPause, phase: String,
                                 diagnostics: @escaping @Sendable () async -> String = { "" }) async throws {
        try await waitUntil(phase: phase, diagnostics: diagnostics) {
            await pause.hasEntered
        }
    }

    private func waitUntil(phase: String, diagnostics: @escaping @Sendable () async -> String = { "" },
                           _ predicate: @escaping @Sendable () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if await predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw BuildReceiptFixtureError.timeout(phase: phase, detail: await diagnostics())
    }

    private func postBuildActivity(port: Int, session: String, authorizationHeader: String) async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/hooks/openclaw"))
        // Match the project's hermetic readiness transport. Never reuse an
        // origin connection retained by URLSession.shared across a restart.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 2
        let transport = URLSession(configuration: configuration,
            delegate: BuildReceiptNoRedirectDelegate(), delegateQueue: nil)
        defer { transport.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(LocalHooksInstaller.requestHeaderValue, forHTTPHeaderField: LocalHooksInstaller.requestHeaderName)
        request.setValue(authorizationHeader, forHTTPHeaderField: LocalHookAuthorization.headerName)
        // Listener admission/epoch isolation uses a dynamically bound port;
        // independent storage validation uses the real default-port fixture.
        let loaded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(loadedStorage))
        request.httpBody = try JSONSerialization.data(withJSONObject: ["schema_version": 2, "event": "run:start",
            "session_key": "agent:main:\(session)", "observer_id": "observer-1", "event_sequence": 1,
            "run_id": "run-\(session)", "plugin_build": OpenClawHookPack.buildIdentifier(port: port), "loaded_storage": loaded])
        do {
            let (data, response) = try await transport.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "POST \(session)")
            XCTAssertEqual(response.url, url, "POST \(session) must remain on its listener")
            XCTAssertEqual(data, Data("{}".utf8), "POST \(session) returns only the passive neutral response")
        } catch {
            throw BuildReceiptFixtureError.failure(phase: "POST \(session)", detail: String(describing: error))
        }
    }

    private func availableLoopbackPort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard nameResult == 0 else { throw POSIXError(.EIO) }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}

private enum BuildReceiptFixtureError: Error, CustomStringConvertible {
    case timeout(phase: String, detail: String)
    case failure(phase: String, detail: String)

    var description: String {
        switch self {
        case .timeout(let phase, let detail): return "Timeout at \(phase): \(detail)"
        case .failure(let phase, let detail): return "Failure at \(phase): \(detail)"
        }
    }
}

private final class BuildReceiptNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class BuildReceiptAuthorizationSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var count: UInt64 = 0
    private var headerValue: String?

    var invocationCount: UInt64 { lock.withLock { count } }
    var currentHeaderValue: String? { lock.withLock { headerValue } }

    func next() -> LocalHookAuthorization {
        lock.withLock {
            count += 1
            let suffix = String(count, radix: 16)
            let value = "v1." + String(repeating: "0", count: 64 - suffix.count) + suffix
            headerValue = value
            return LocalHookAuthorization(headerValue: value)
        }
    }
}

private actor BuildReceiptPause {
    private(set) var hasEntered = false
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func hold() async {
        hasEntered = true
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private actor BuildReceiptDeliveryProbe {
    struct Record: Sendable {
        let event: LocalAgentEvent
        let permit: LocalHookBuildReceiptAuthority.Permit?
        let admitted: Bool
    }
    private let authority: LocalHookBuildReceiptAuthority
    private let storage: OpenClawStorageAdmission.Snapshot
    private(set) var records: [Record] = []

    init(authority: LocalHookBuildReceiptAuthority, storage: OpenClawStorageAdmission.Snapshot) {
        self.authority = authority; self.storage = storage
    }

    func record(source: String, event: LocalAgentEvent) {
        let context = LocalHookBuildReceiptContext.current
        let admitted = context?.admit(source: source, event: event, authority: authority, storage: storage) != nil
        records.append(Record(event: event, permit: context?.permit, admitted: admitted))
    }
}
