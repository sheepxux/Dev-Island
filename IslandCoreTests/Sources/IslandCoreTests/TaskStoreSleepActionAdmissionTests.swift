import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreSleepActionAdmissionTests: XCTestCase {
    func testSleepingRejectsBothLegacyAndTicketedAdmission() async throws {
        let store = TaskStore.mock(tasks: [])
        let oldTicket = try XCTUnwrap(store.localActionAdmission.capture())
        store.handleSystemWillSleep()
        XCTAssertNil(store.localActionAdmission.capture())
        let legacy = await store.awaitActionResponse(for: request())
        let ticketed = await store.awaitActionResponse(for: request(), admissionTicket: oldTicket)
        XCTAssertNil(legacy)
        XCTAssertNil(ticketed)
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
        _ = await store.shutdown()
    }

    func testOldMainActorHopIsRejectedAfterCompleteSleepWakeAndNewRequestCanQueue() async throws {
        let store = TaskStore.mock(tasks: [])
        let oldTicket = try XCTUnwrap(store.localActionAdmission.capture())
        let value = request()
        store.handleSystemWillSleep()
        await store.handleSystemDidWake()
        let obsolete = await store.awaitActionResponse(for: value, admissionTicket: oldTicket)
        XCTAssertNil(obsolete)
        XCTAssertTrue(store.pendingActionRequests.isEmpty)

        let currentTicket = try XCTUnwrap(store.localActionAdmission.capture())
        let current = Task { await store.awaitActionResponse(for: value, admissionTicket: currentTicket) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        XCTAssertEqual(store.pendingActionRequests.first, value, "Admission must not change request identity or hashing")
        XCTAssertEqual(Set(store.pendingActionRequests), [value])
        XCTAssertTrue(store.respond(to: value.id, decision: .deny))
        guard case .permission(.deny) = await current.value else {
            return XCTFail("Expected the new wake request to return the user's decision")
        }
        _ = await store.shutdown()
    }

    func testRepeatedWakeKeepsCurrentTicketAndSameRequestStillDeduplicates() async throws {
        let store = TaskStore.mock(tasks: [])
        store.handleSystemWillSleep()
        await store.handleSystemDidWake()
        let firstTicket = try XCTUnwrap(store.localActionAdmission.capture())
        await store.handleSystemDidWake()
        XCTAssertTrue(store.localActionAdmission.permits(firstTicket))
        let value = request()
        let first = Task { await store.awaitActionResponse(for: value, admissionTicket: firstTicket) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        let secondTicket = try XCTUnwrap(store.localActionAdmission.capture())
        let duplicate = await store.awaitActionResponse(for: value, admissionTicket: secondTicket)
        XCTAssertNil(duplicate)
        XCTAssertEqual(store.pendingActionRequests.map(\.id), [value.id])
        store.handleSystemWillSleep()
        let withdrawn = await first.value
        XCTAssertNil(withdrawn)
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
        _ = await store.shutdown()
    }

    func testShutdownRevokesTicketAndWakeCannotReopenAdmission() async throws {
        let store = TaskStore.mock(tasks: [])
        let ticket = try XCTUnwrap(store.localActionAdmission.capture())
        _ = await store.shutdown()
        await store.handleSystemDidWake()
        XCTAssertFalse(store.localActionAdmission.permits(ticket))
        XCTAssertNil(store.localActionAdmission.capture())
        let result = await store.awaitActionResponse(for: request(), admissionTicket: ticket)
        XCTAssertNil(result)
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
    }

    func testMissingOrForeignTicketCannotPassAuthority() throws {
        let authority = LocalHookActionAdmission()
        let foreign = try XCTUnwrap(LocalHookActionAdmission().capture())
        XCTAssertFalse(authority.permits(nil))
        XCTAssertFalse(authority.permits(foreign))
        let ticket = try XCTUnwrap(authority.capture())
        authority.revokeTickets()
        XCTAssertFalse(authority.permits(ticket))
        XCTAssertNotNil(authority.capture())
    }

    private func request() -> AgentActionRequest {
        AgentActionRequest(source: "codex", sessionId: "sleep-admission-fixture", kind: .permission,
            title: "Synthetic permission", message: "Fixture only", timeout: 10)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<1_000 {
            if condition() { return }
            await Task.yield()
        }
        throw AdmissionFixtureFailure.timeout
    }
}

private enum AdmissionFixtureFailure: Error { case timeout }
