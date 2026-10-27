import Foundation
import XCTest
@testable import IslandCore

final class HermesNativeApprovalServiceTests: XCTestCase {
    private func service(_ box: HermesApprovalIdentityFixture = .init()) -> HermesNativeApprovalService {
        .init(discover: { .init(backend: HermesApprovalFixture.identity.backend, candidates: box.value,
                               observerFingerprint: HermesApprovalFixture.observerFingerprint) },
              compatible: { _ in box.compatible })
    }

    func testVerifiedBackendWithoutAnyLeaseIsIdleBeforeAnyTransport() async throws {
        let box = HermesApprovalIdentityFixture(); box.replace([])
        do {
            _ = try await service(box).pending(waitingSessionIDs: nil, permit: HermesApprovalPermit())
            XCTFail("No active session should be classified as idle")
        } catch { XCTAssertEqual(error as? HermesNativeApprovalFailure, .noActiveSessions) }
        let unsupported = HermesApprovalIdentityFixture(compatible: false); unsupported.replace([])
        do {
            _ = try await service(unsupported).pending(waitingSessionIDs: nil, permit: HermesApprovalPermit())
            XCTFail("Unverified versions cannot become idle")
        } catch { XCTAssertEqual(error as? HermesNativeApprovalFailure, .unsupported) }
        let unavailable = HermesNativeApprovalService(discover: { nil }, compatible: { _ in
            XCTFail("Missing backends must not enter compatibility or transport"); return true
        })
        do {
            _ = try await unavailable.pending(waitingSessionIDs: nil, permit: HermesApprovalPermit())
            XCTFail("Missing backends are unavailable")
        } catch { XCTAssertEqual(error as? HermesNativeApprovalFailure, .unavailable) }
    }

    func testNativeQueueReadThenExactDecisionIsTheOnlyWrite() async throws {
        let request = try HermesApprovalFixture.request()
        let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending(), Data(#"{"resolved":1}"#.utf8)])
        let result = await service().respond(to: request, choice: .deny, on: rpc, permit: HermesApprovalPermit())
        XCTAssertEqual(String(describing: result), "confirmed")
        let methods = await rpc.methods
        XCTAssertEqual(methods, ["session.active_list", "approval.pending", "approval.respond"])
        let params = await rpc.lastDecision
        let values = try XCTUnwrap(try params.map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil)
        XCTAssertEqual(values["request_id"] as? String, request.requestID)
        XCTAssertEqual(values["session_id"] as? String, request.identity.runtimeID)
        XCTAssertEqual(values["all"] as? Bool, false)
    }

    func testNoNativeWaitingRowNeverReadsPendingOrSends() async throws {
        let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(status: "working")])
        let result = await service().respond(to: try HermesApprovalFixture.request(), choice: .once, on: rpc, permit: HermesApprovalPermit())
        XCTAssertEqual(String(describing: result), "handledElsewhere")
        let methods = await rpc.methods; XCTAssertEqual(methods, ["session.active_list"])
    }

    func testEmptyPendingResultCannotHideLeaseReplacementOrRevokeAfterActiveList() async throws {
        for revoke in [false, true] {
            let box = HermesApprovalIdentityFixture(), permit = HermesApprovalPermit()
            let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(status: "working")],
                afterResponse: { index in
                    if index == 0 { if revoke { permit.revoke() } else { box.replaceLease() } }
                })
            do {
                _ = try await service(box).pending(on: rpc, candidates: [HermesApprovalFixture.identity], permit: permit)
                XCTFail("An invalidated active-list response cannot prove an empty approval queue")
            } catch {
                XCTAssertEqual(error as? HermesNativeApprovalFailure, revoke ? .revoked : .unavailable)
            }
            let methods = await rpc.methods
            XCTAssertEqual(methods, ["session.active_list"])
        }
    }

    func testSendPreflightCannotReportHandledElsewhereAfterActiveListIdentityChanges() async throws {
        for revoke in [false, true] {
            let box = HermesApprovalIdentityFixture(), permit = HermesApprovalPermit()
            let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(status: "working")],
                afterResponse: { index in
                    if index == 0 { if revoke { permit.revoke() } else { box.replaceLease() } }
                })
            let result = await service(box).respond(to: try HermesApprovalFixture.request(), choice: .once,
                on: rpc, permit: permit)
            XCTAssertEqual(String(describing: result), "unavailable")
            let methods = await rpc.methods
            XCTAssertEqual(methods, ["session.active_list"])
            let decision = await rpc.lastDecision
            XCTAssertNil(decision)
        }
    }

    func testChangedPayloadAndRemovedRequestNeverSend() async throws {
        for pending in [try HermesApprovalFixture.pending(command: "printf changed"), Data(#"{"approvals":[]}"#.utf8)] {
            let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(), pending])
            let result = await service().respond(to: try HermesApprovalFixture.request(), choice: .once, on: rpc, permit: HermesApprovalPermit())
            XCTAssertTrue(["changed", "handledElsewhere"].contains(String(describing: result)))
            let methods = await rpc.methods; XCTAssertEqual(methods, ["session.active_list", "approval.pending"])
        }
    }

    func testZeroReceiptIsNeutralAndMissingOrInvalidReceiptIsUnconfirmed() async throws {
        for (receipt, expected) in [(Data(#"{"resolved":0}"#.utf8), "handledElsewhere"),
                                     (Data(#"{"resolved":2}"#.utf8), "unconfirmed"), (Data(), "unconfirmed")] {
            let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending(), receipt])
            let result = await service().respond(to: try HermesApprovalFixture.request(), choice: .once, on: rpc, permit: HermesApprovalPermit())
            XCTAssertEqual(String(describing: result), expected)
            let methods = await rpc.methods
            XCTAssertEqual(methods.filter { $0 == "approval.respond" }.count, 1)
        }
    }

    func testLeaseReplacementAfterPreflightAndRevokeBothPreventTheWrite() async throws {
        for revoke in [false, true] {
            let box = HermesApprovalIdentityFixture(), permit = HermesApprovalPermit()
            let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending()], afterResponse: { index in
                if index == 1 { if revoke { permit.revoke() } else { box.replace([]) } }
            })
            let result = await service(box).respond(to: try HermesApprovalFixture.request(), choice: .once, on: rpc, permit: permit)
            XCTAssertEqual(String(describing: result), "unavailable")
            let methods = await rpc.methods; XCTAssertFalse(methods.contains("approval.respond"))
        }
    }

    func testUnknownCompatibilityRejectsBeforeAnyRPC() async throws {
        let box = HermesApprovalIdentityFixture(compatible: false)
        let rpc = HermesApprovalRPCFixture(responses: [])
        let result = await service(box).respond(to: try HermesApprovalFixture.request(), choice: .once, on: rpc, permit: HermesApprovalPermit())
        XCTAssertEqual(String(describing: result), "unavailable")
        let methods = await rpc.methods; XCTAssertTrue(methods.isEmpty)
    }

    func testExactReceiptStillConfirmsWhenTheLeaseEndsAfterSuccessfulSend() async throws {
        let box = HermesApprovalIdentityFixture()
        let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending(), Data(#"{"resolved":1}"#.utf8)],
            afterResponse: { index in if index == 2 { box.replace([]) } })
        let result = await service(box).respond(to: try HermesApprovalFixture.request(), choice: .once, on: rpc, permit: HermesApprovalPermit())
        XCTAssertEqual(String(describing: result), "confirmed")
    }

    func testPendingDiscoveryDoesNotAttachResumeOrAcknowledge() async throws {
        let rpc = HermesApprovalRPCFixture(responses: [HermesApprovalFixture.rows(), try HermesApprovalFixture.pending()])
        let requests = try await service().pending(on: rpc, candidates: [HermesApprovalFixture.identity], permit: HermesApprovalPermit())
        XCTAssertEqual(requests.count, 1)
        let methods = await rpc.methods; XCTAssertEqual(methods, ["session.active_list", "approval.pending"])
    }
}

private final class HermesApprovalIdentityFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var identities = [HermesApprovalFixture.identity]
    let compatible: Bool
    init(compatible: Bool = true) { self.compatible = compatible }
    var value: [HermesApprovalIdentity] { lock.lock(); defer { lock.unlock() }; return identities }
    func replace(_ values: [HermesApprovalIdentity]) { lock.lock(); identities = values; lock.unlock() }
    func replaceLease() {
        let previous = HermesApprovalFixture.identity
        replace([.init(pid: previous.pid, startedAt: previous.startedAt, port: previous.port,
                       leaseID: "replacement-lease", runtimeID: previous.runtimeID, sessionID: previous.sessionID,
                       observerFingerprint: previous.observerFingerprint)])
    }
}

private actor HermesApprovalRPCFixture: HermesNativeApprovalRPCConnection {
    let responses: [Data]
    let afterResponse: (@Sendable (Int) -> Void)?
    private(set) var methods: [String] = []
    private(set) var lastDecision: Data?
    init(responses: [Data], afterResponse: (@Sendable (Int) -> Void)? = nil) {
        self.responses = responses; self.afterResponse = afterResponse
    }
    func exchange(method: String, params: Data, permit: HermesApprovalPermit,
                  decision: (id: String, attempt: HermesNativeApprovalTransport.Attempt)?,
                  validate: @Sendable () throws -> Void) async throws -> Data {
        try validate()
        if let decision {
            try permit.enqueueOnce(requestID: decision.id) { decision.attempt.mark() }
            lastDecision = params
        } else { try permit.check() }
        let index = methods.count; methods.append(method)
        guard index < responses.count, !responses[index].isEmpty else { throw HermesNativeApprovalFailure.unavailable }
        afterResponse?(index)
        return responses[index]
    }
}
