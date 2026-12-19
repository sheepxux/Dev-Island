import XCTest
@testable import IslandCore

final class CodexNativeApprovalTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    private let otherThread = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testFourNativeCategoriesRetainOnlyIdentityAndCategory() throws {
        let requests = CodexNativeApprovalKind.allCases.enumerated().map {
            request(id: .integer(Int64($0.offset)), kind: $0.element)
        }
        let result = project(requests)
        XCTAssertTrue(result.authoritative)
        XCTAssertEqual(result.entries.map(\.kind), CodexNativeApprovalKind.allCases)
        XCTAssertEqual(Set(result.entries.map(\.id)).count, 4)
        XCTAssertTrue(result.entries.allSatisfy { $0.id.count == 64 && $0.isCurrent })
        XCTAssertTrue(result.entries.allSatisfy { $0.taskIdentity == .init(source: "codex", id: thread) })
        XCTAssertFalse(String(describing: result).contains("PRIVATE_PAYLOAD_SENTINEL"))
    }

    func testNumericAndStringRequestIDsRemainIndependent() {
        let result = project([request(id: .integer(7)), request(id: .string("7"))])
        XCTAssertTrue(result.authoritative)
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertNotEqual(result.entries[0].id, result.entries[1].id)
    }

    func testDuplicateNativeIDsInvalidateWholeProjectionIncludingQuestionCollision() {
        for duplicate in [request(), request(kind: .fileChange),
                          .object(["id": .integer(1), "method": .string("item/tool/requestUserInput")])] {
            let result = project([request(), duplicate])
            XCTAssertFalse(result.authoritative)
            XCTAssertTrue(result.entries.isEmpty)
        }
    }

    func testInvalidIDsAndCrossThreadMetadataCannotCreateAttention() {
        for id in [CodexIPCValue.null, .bool(true), .number(1.5), .string(""),
                   .string("line\nbreak"), .string(String(repeating: "x", count: 2049))] {
            XCTAssertFalse(project([request(id: id)]).authoritative)
        }
        XCTAssertFalse(project([request(params: ["threadId": .string(otherThread)])]).authoritative)
        XCTAssertFalse(project([request(params: ["turnId": .null])]).authoritative)
        XCTAssertFalse(project([request(params: ["itemId": .string("")])]).authoritative)
        XCTAssertFalse(project([request()], host: "remote").authoritative)
        XCTAssertFalse(project([request()], conversation: "not-a-uuid").authoritative)
        var mismatched = state([request()]).objectValue!
        mismatched["id"] = .string(otherThread)
        XCTAssertFalse(CodexNativeApprovalParser.parse(.object(mismatched), hostID: "local",
            conversationID: thread, binding: binding).authoritative)
    }

    func testConnectorModalitiesStayGenericAndTheirURLsAreNeverRetained() {
        for mode in ["form", "url", "future-sensitive-mode"] {
            let native: CodexIPCValue = .object(["id": .string(mode),
                "method": .string(CodexNativeApprovalKind.connector.rawValue),
                "params": .object(["mode": .string(mode), "url": .string("https://private.invalid/secret"),
                                   "requestedSchema": .object(["private": .bool(true)])])])
            let result = project([native])
            XCTAssertTrue(result.authoritative)
            XCTAssertEqual(result.entries.first?.kind, .connector)
            XCTAssertFalse(String(describing: result).contains("private.invalid"))
        }
        XCTAssertFalse(project([request(kind: .connector, params: ["threadId": .string(otherThread)])]).authoritative)
    }

    func testIdentityChangesWithRequestShapeTurnOwnerAndEpochButNotObjectOrdering() throws {
        let original = try XCTUnwrap(project([request()]).entries.first)
        let changed = [request(kind: .fileChange), request(params: ["turnId": .string("next")]),
                       request(params: ["itemId": .string("next")]),
                       request(params: ["command": .string("changed")])]
        for value in changed { XCTAssertNotEqual(project([value]).entries.first?.id, original.id) }
        for owner in [CodexQuestionBinding(epoch: UUID(), ownerClientID: binding.ownerClientID),
                      CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "new-owner")] {
            XCTAssertNotEqual(project([request()], owner: owner).entries.first?.id, original.id)
            XCTAssertEqual(project([request()], owner: owner).entries.first?.requestFingerprint, original.requestFingerprint)
        }
        let encoded = try JSONEncoder().encode(request())
        let reordered = try JSONDecoder().decode(CodexIPCValue.self, from: encoded)
        XCTAssertEqual(project([reordered]).entries.first?.id, original.id)
    }

    func testUnknownMethodsDoNotBecomeApprovalsAndLargeOrDeepPayloadIsHandedToCodex() {
        let unknown: CodexIPCValue = .object(["id": .integer(99), "method": .string("future/method")])
        XCTAssertTrue(project([unknown]).authoritative)
        XCTAssertTrue(project([unknown]).entries.isEmpty)
        XCTAssertFalse(project((0...128).map { request(id: .integer(Int64($0))) }).authoritative)
        let large = project([request(params: ["large": .string(String(repeating: "x", count: 70_000))])])
        XCTAssertTrue(large.authoritative, "one long command must not hide the conversation's other requests")
        XCTAssertEqual(large.entries.count, 1)
        XCTAssertNil(large.entries.first?.details, "it is reviewed and answered in Codex")
        XCTAssertNil(large.entries.first?.requestID)
        var nested = CodexIPCValue.null
        for _ in 0..<20 { nested = .array([nested]) }
        let mixed = project([request(params: ["cwd": .string("/tmp/project")]),
                             request(id: .integer(2), params: ["nested": nested])])
        XCTAssertTrue(mixed.authoritative)
        XCTAssertEqual(mixed.entries.map { $0.details != nil }, [true, false], "the one beside it keeps its buttons")
        XCTAssertNotEqual(mixed.entries.last?.requestFingerprint, large.entries.first?.requestFingerprint)
    }

    @MainActor
    func testNativeRemovalDoesNotCreateAnsweredQuestionOrAWrite() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.apply(snapshot: snapshot([request()]))
        XCTAssertEqual(coordinator.nativeApprovals.count, 1)
        XCTAssertTrue(coordinator.entries.isEmpty)
        XCTAssertFalse(coordinator.canSubmit(groupID: coordinator.nativeApprovals[0].id))
        coordinator.apply(snapshot: snapshot([], revision: 2))
        XCTAssertTrue(coordinator.nativeApprovals.isEmpty)
        XCTAssertTrue(coordinator.entries.isEmpty)
    }

    @MainActor
    func testInvalidationWorksForApprovalOnlyConversationAndRefreshDoesNotReplaceIdentity() throws {
        let coordinator = CodexQuestionCoordinator()
        coordinator.apply(snapshot: snapshot([request()]))
        let id = try XCTUnwrap(coordinator.nativeApprovals.first?.id)
        coordinator.invalidate(conversationID: thread)
        XCTAssertFalse(coordinator.nativeApprovals[0].isCurrent)
        coordinator.apply(snapshot: snapshot([request()], revision: 2))
        XCTAssertEqual(coordinator.nativeApprovals.first?.id, id)
        XCTAssertTrue(coordinator.nativeApprovals[0].isCurrent)
    }

    @MainActor
    func testMalformedNewerSnapshotRetainsOnlyRefreshingFallbackAndOldRevisionCannotRestoreIt() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.apply(snapshot: snapshot([request()]))
        coordinator.apply(snapshot: snapshot([request(), request()], revision: 3))
        XCTAssertEqual(coordinator.nativeApprovals.count, 1)
        XCTAssertFalse(coordinator.nativeApprovals[0].isCurrent)
        coordinator.apply(snapshot: snapshot([request()], revision: 2))
        XCTAssertFalse(coordinator.nativeApprovals[0].isCurrent)
        coordinator.apply(snapshot: snapshot([], revision: 4))
        XCTAssertTrue(coordinator.nativeApprovals.isEmpty)
    }

    @MainActor
    func testOwnerAndEpochReplacementRejectLateCallbacks() throws {
        let coordinator = CodexQuestionCoordinator()
        coordinator.bind(epoch: binding.epoch)
        coordinator.apply(snapshot: snapshot([request()]))
        let old = try XCTUnwrap(coordinator.nativeApprovals.first?.id)
        let newOwner = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "replacement")
        coordinator.apply(snapshot: snapshot([request()], owner: newOwner))
        XCTAssertNotEqual(coordinator.nativeApprovals.first?.id, old)
        coordinator.apply(snapshot: snapshot([], revision: 100))
        XCTAssertEqual(coordinator.nativeApprovals.count, 1)
        coordinator.disconnect(epoch: binding.epoch)
        XCTAssertTrue(coordinator.nativeApprovals.isEmpty)
        coordinator.bind(epoch: UUID())
        coordinator.apply(snapshot: snapshot([request()], revision: 101, owner: newOwner))
        XCTAssertTrue(coordinator.nativeApprovals.isEmpty)
    }

    @MainActor
    func testOneConversationRemovalDoesNotHideAnotherAndUnfollowDropsTheFallback() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.apply(snapshot: snapshot([request()]))
        coordinator.apply(snapshot: snapshot([request(params: ["threadId": .string(otherThread)])], conversation: otherThread))
        XCTAssertEqual(coordinator.nativeApprovals.count, 2)
        coordinator.apply(snapshot: snapshot([], revision: 2))
        XCTAssertEqual(coordinator.nativeApprovals.map(\.conversationID), [otherThread])
        coordinator.removeNativeApprovals(conversationID: otherThread)
        XCTAssertTrue(coordinator.nativeApprovals.isEmpty)
    }

    func testEveryRequestMutationRequiresAuthoritativeRefresh() {
        for path: [CodexIPCValue] in [[.string("requests")], [.string("requests"), .integer(0), .string("params")]] {
            XCTAssertTrue(CodexQuestionStreamPolicy.requiresSnapshot(.object([
                "patches": .array([.object(["path": .array(path)])])
            ])))
        }
    }

    private func request(id: CodexIPCValue = .integer(1), kind: CodexNativeApprovalKind = .command,
                         params: [String: CodexIPCValue] = [:]) -> CodexIPCValue {
        var body: [String: CodexIPCValue] = ["threadId": .string(thread), "turnId": .string("turn"),
            "itemId": .string("item"), "command": .string("PRIVATE_PAYLOAD_SENTINEL")]
        body.merge(params, uniquingKeysWith: { _, new in new })
        return .object(["id": id, "method": .string(kind.rawValue), "params": .object(body)])
    }

    private func state(_ requests: [CodexIPCValue], host: String = "local", conversation: String? = nil) -> CodexIPCValue {
        .object(["id": .string(conversation ?? thread), "hostId": .string(host),
                 "requests": .array(requests), "turns": .array([])])
    }

    private func project(_ requests: [CodexIPCValue], host: String = "local", conversation: String? = nil,
                         owner: CodexQuestionBinding? = nil) -> CodexNativeApprovalProjection {
        CodexNativeApprovalParser.parse(state(requests, host: host, conversation: conversation), hostID: host,
            conversationID: conversation ?? thread, binding: owner ?? binding)
    }

    private func snapshot(_ requests: [CodexIPCValue], revision: Int = 1, owner: CodexQuestionBinding? = nil,
                          conversation: String? = nil) -> CodexQuestionSnapshot {
        CodexNativeQuestionParser.parse(conversationState: state(requests, conversation: conversation), hostID: "local",
            conversationID: conversation ?? thread, revision: revision, binding: owner ?? binding)
    }
}
