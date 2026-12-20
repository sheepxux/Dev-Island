import XCTest
@testable import IslandCore

@MainActor
final class CodexNativeApprovalSubmissionTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testOnlyReviewedPairsGrantExactRequestActionCapability() {
        XCTAssertTrue(CodexDesktopCompatibility.isExactRequestActionReviewed(version: "26.930.61225", build: "13232"))
        XCTAssertTrue(CodexDesktopCompatibility.isExactRequestActionReviewed(version: "26.1002.52244", build: "13536"))
        XCTAssertTrue(CodexDesktopCompatibility.isExactRequestActionReviewed(version: "26.1021.31345", build: "21828"))
        for pair in [
            ("26.930.51102", "13100"), ("26.930.61225", "13231"), ("26.930.61226", "13232"),
            ("26.1002.52244", "13232"), ("26.930.61225", "13536"),
            ("26.1002.52244", "13535"), ("26.1002.52244", "13537"),
            ("26.1002.52243", "13536"), ("26.1002.52245", "13536"),
            ("26.1021.31345", "13536"), ("26.1002.52244", "21828"),
            ("26.1021.31345", "21827"), ("26.1021.31345", "21829"),
            ("26.1021.31344", "21828"), ("26.1021.31346", "21828"),
            ("fixture", "fixture"), ("", ""),
        ] {
            XCTAssertFalse(CodexDesktopCompatibility.isExactRequestActionReviewed(version: pair.0, build: pair.1))
        }
    }

    func testCommandPayloadPreservesTypedIDAndOnlyOnceOrDecline() throws {
        for id in [CodexIPCValue.integer(7), .string("7")] {
            let entry = try XCTUnwrap(snapshot(id: id).nativeApprovals?.entries.first)
            XCTAssertEqual(entry.details, .command(command: "printf 'fixture'", cwd: "/fixture", reason: "Test request"))
            for decision in [CodexNativeApprovalDecision.allowOnce, .deny] {
                let wire = try XCTUnwrap(CodexNativeApprovalWireRequest.make(entry, decision: decision))
                XCTAssertEqual(wire.method, "thread-follower-command-approval-decision")
                XCTAssertEqual(wire.params, .object(["conversationId": .string(thread), "requestId": id,
                    "decision": .string(decision == .allowOnce ? "accept" : "decline")]))
            }
        }
    }

    func testFileDetailsIncludeEveryChangeAndBindDiffMoveDirectoryAndGrantRoot() throws {
        let original = try XCTUnwrap(fileSnapshot().nativeApprovals?.entries.first)
        guard case .fileChange(let cwd, let reason, let grantRoot, let changes) = original.details else {
            return XCTFail("Complete file request must be reviewable")
        }
        XCTAssertEqual(cwd, "/fixture")
        XCTAssertEqual(reason, "Test request")
        XCTAssertEqual(grantRoot, "/fixture/output")
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes[0].path, "old.txt")
        XCTAssertEqual(changes[0].diff, "-old\n+new")
        XCTAssertEqual(changes[0].movePath, "new.txt")
        XCTAssertEqual(CodexNativeApprovalWireRequest.make(original, decision: .allowOnce)?.method,
                       "thread-follower-file-approval-decision")
        for changed in [fileSnapshot(diff: "-old\n+changed"), fileSnapshot(cwd: "/another"),
                        fileSnapshot(move: "elsewhere.txt"), fileSnapshot(grantRoot: "/other")] {
            XCTAssertNotEqual(changed.nativeApprovals?.entries.first?.id, original.id)
        }
    }

    func testIncompleteAndComplexRequestsKeepNativeHandoff() throws {
        for value in [snapshot(params: ["command": .null]), snapshot(cwd: "relative"),
                      snapshot(params: ["networkApprovalContext": .object(["host": .string("example.invalid")])]),
                      snapshot(params: ["additionalPermissions": .object([:])]),
                      snapshot(params: ["availableDecisions": .array([.string("acceptForSession")])]),
                      fileSnapshot(diff: nil), fileSnapshot(extraChange: true)] {
            let entry = try XCTUnwrap(value.nativeApprovals?.entries.first)
            XCTAssertNil(entry.details)
            XCTAssertNil(CodexNativeApprovalWireRequest.make(entry, decision: .allowOnce))
        }
        for kind in [CodexNativeApprovalKind.permissions, .connector] {
            let entry = try XCTUnwrap(snapshot(kind: kind).nativeApprovals?.entries.first)
            XCTAssertNil(entry.details)
        }
    }

    func testDuplicateClickAndOptimisticSuccessStayUnknownAndNeverResend() async throws {
        let fixture = harness(snapshot())
        let id = try XCTUnwrap(fixture.coordinator.nativeApprovals.first?.id)
        fixture.transport.suspend = true
        let pending = Task { await fixture.coordinator.submitNativeApproval(id: id, decision: .allowOnce) }
        await fixture.transport.waitForSend()
        XCTAssertEqual(fixture.coordinator.nativeApprovals.first?.decisionState, .submitting)
        await fixture.coordinator.submitNativeApproval(id: id, decision: .deny)
        fixture.transport.finish(.accepted)
        await pending.value
        XCTAssertEqual(fixture.coordinator.nativeApprovals.first?.decisionState, .outcomeUnknown)
        fixture.coordinator.apply(snapshot: snapshot(revision: 2))
        await fixture.coordinator.submitNativeApproval(id: id, decision: .allowOnce)
        XCTAssertEqual(fixture.transport.sent.count, 1)
        XCTAssertFalse(fixture.coordinator.canSubmitNativeApproval(id: id))
    }

    func testFreshChangedRequestCannotReceivePreviousDecision() async throws {
        let replacement = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "replacement")
        for next in [snapshot(revision: 2, params: ["command": .string("changed")]),
                     snapshot(revision: 2, cwd: "/changed"), snapshot(id: .string("1"), revision: 2),
                     snapshot(revision: 2, owner: replacement), snapshot(revision: 2, empty: true)] {
            let fixture = harness(snapshot())
            let id = try XCTUnwrap(fixture.coordinator.nativeApprovals.first?.id)
            fixture.transport.snapshot = next
            await fixture.coordinator.submitNativeApproval(id: id, decision: .allowOnce)
            XCTAssertTrue(fixture.transport.sent.isEmpty)
        }
        let fixture = harness(fileSnapshot())
        let id = try XCTUnwrap(fixture.coordinator.nativeApprovals.first?.id)
        fixture.transport.snapshot = fileSnapshot(diff: "changed", revision: 2)
        await fixture.coordinator.submitNativeApproval(id: id, decision: .allowOnce)
        XCTAssertTrue(fixture.transport.sent.isEmpty)
    }

    func testNativeDisappearanceAndReconnectNeverInventDecisionReceiptOrRetry() async throws {
        let fixture = harness(snapshot())
        let id = try XCTUnwrap(fixture.coordinator.nativeApprovals.first?.id)
        await fixture.coordinator.submitNativeApproval(id: id, decision: .deny)
        fixture.coordinator.apply(snapshot: snapshot(revision: 2, empty: true))
        XCTAssertTrue(fixture.coordinator.nativeApprovals.isEmpty)
        let nextBinding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "new-owner")
        fixture.coordinator.bind(epoch: nextBinding.epoch)
        fixture.coordinator.apply(snapshot: snapshot(revision: 1, owner: nextBinding))
        let restored = try XCTUnwrap(fixture.coordinator.nativeApprovals.first)
        XCTAssertEqual(restored.decisionState, .outcomeUnknown)
        XCTAssertFalse(fixture.coordinator.canSubmitNativeApproval(id: restored.id))
        XCTAssertEqual(fixture.transport.sent.count, 1)
    }

    func testDisconnectedOrUnverifiedTransportCannotSubmit() throws {
        let fixture = harness(snapshot())
        let id = try XCTUnwrap(fixture.coordinator.nativeApprovals.first?.id)
        XCTAssertTrue(fixture.coordinator.canSubmitNativeApproval(id: id))
        fixture.coordinator.setDesktopConnectionState(.reconnecting)
        XCTAssertFalse(fixture.coordinator.canSubmitNativeApproval(id: id))
        fixture.coordinator.setDesktopConnectionState(.connected)
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertFalse(fixture.coordinator.canSubmitNativeApproval(id: id))
    }

    private func harness(_ value: CodexQuestionSnapshot) -> (coordinator: CodexQuestionCoordinator, transport: ApprovalFixture) {
        let transport = ApprovalFixture(snapshot: value)
        let coordinator = CodexQuestionCoordinator()
        coordinator.configureNativeApprovalTransport(sender: { entry, decision, revision in
            await transport.send(entry, decision: decision, revision: revision)
        }, refresh: { _, _ in transport.snapshot })
        coordinator.bind(epoch: value.binding.epoch)
        coordinator.setDesktopConnectionState(.connected)
        coordinator.setCapabilities(blocking: true, asynchronous: true, nativeApprovals: true)
        coordinator.apply(snapshot: value)
        return (coordinator, transport)
    }

    private func snapshot(id: CodexIPCValue = .integer(1), kind: CodexNativeApprovalKind = .command,
                          revision: Int = 1, owner: CodexQuestionBinding? = nil, cwd: String = "/fixture",
                          params: [String: CodexIPCValue] = [:], empty: Bool = false,
                          items: [CodexIPCValue] = []) -> CodexQuestionSnapshot {
        var body: [String: CodexIPCValue] = ["threadId": .string(thread), "turnId": .string("turn"),
            "itemId": .string("item"), "reason": .string("Test request")]
        if kind == .command { body["command"] = .string("printf 'fixture'") }
        body.merge(params, uniquingKeysWith: { _, new in new })
        let request: CodexIPCValue = .object(["id": id, "method": .string(kind.rawValue), "params": .object(body)])
        let state: CodexIPCValue = .object(["hostId": .string("local"), "id": .string(thread),
            "params": .object(["cwd": .string(cwd)]), "requests": .array(empty ? [] : [request]),
            "turns": .array([.object(["turnId": .string("turn"), "status": .string("inProgress"), "items": .array(items)])])])
        return CodexNativeQuestionParser.parse(conversationState: state, hostID: "local",
            conversationID: thread, revision: revision, binding: owner ?? binding)
    }

    private func fileSnapshot(diff: String? = "-old\n+new", cwd: String = "/fixture", move: String = "new.txt",
                              grantRoot: String = "/fixture/output", revision: Int = 1,
                              extraChange: Bool = false) -> CodexQuestionSnapshot {
        var change: [String: CodexIPCValue] = ["path": .string("old.txt"),
            "kind": .object(["type": .string("update"), "move_path": .string(move)])]
        if let diff { change["diff"] = .string(diff) }
        let changes: [CodexIPCValue] = extraChange ? [.object(change), .object(["path": .string("unrenderable")])] : [.object(change)]
        return snapshot(kind: .fileChange, revision: revision, cwd: cwd,
            params: ["grantRoot": .string(grantRoot)], items: [.object([
                "type": .string("fileChange"), "id": .string("item"), "status": .string("inProgress"),
                "changes": .array(changes)])])
    }
}

@MainActor
private final class ApprovalFixture {
    var snapshot: CodexQuestionSnapshot
    var suspend = false
    private(set) var sent: [CodexNativeApproval] = []
    private var pending: CheckedContinuation<CodexQuestionSendResult, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    init(snapshot: CodexQuestionSnapshot) { self.snapshot = snapshot }
    func send(_ entry: CodexNativeApproval, decision: CodexNativeApprovalDecision, revision: Int) async -> CodexQuestionSendResult {
        sent.append(entry)
        observer?.resume(); observer = nil
        guard suspend else { return .outcomeUnknown }
        return await withCheckedContinuation { pending = $0 }
    }
    func waitForSend() async {
        if sent.isEmpty { await withCheckedContinuation { observer = $0 } }
    }
    func finish(_ result: CodexQuestionSendResult) { pending?.resume(returning: result); pending = nil }
}
