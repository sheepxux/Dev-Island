import XCTest
@testable import IslandCore

@MainActor
final class HermesApprovalRefreshPolicyTests: XCTestCase {
    func testOldReceiptOrInFlightAnswerCannotHideNextApprovalInSameSession() {
        func entry(_ id: String, _ session: String, _ state: HermesNativeApprovalState) -> HermesNativeApprovalEntry {
            .init(id: id, revision: "fixture", taskIdentity: .init(source: "hermes", id: session),
                  command: "printf fixture", detail: "", choices: [.once, .deny], state: state)
        }
        for state in [HermesNativeApprovalState.confirmed(.once), .confirmed(.deny), .handledElsewhere, .sending] {
            XCTAssertFalse(HermesApprovalRefreshPolicy.containsNewRequest(for: "current", excluding: ["old"],
                entries: [entry("old", "current", state), entry("other", "other-session", .pending)]))
        }
        XCTAssertTrue(HermesApprovalRefreshPolicy.containsNewRequest(for: "current", excluding: ["old"],
            entries: [entry("old", "current", .confirmed(.once)), entry("new", "current", .pending)]))
    }

    func testEarlyHookGetsNativeRequestAfterRegistrationWithoutPersistentPolling() async {
        var nativeRegistered = false, reads = 0, waits = 0
        await HermesApprovalRefreshPolicy.run(afterWaitingHook: true,
            refresh: { reads += 1 }, canContinue: { true },
            needsFollowup: { !nativeRegistered || reads < 2 }, wait: { _ in
                waits += 1
                nativeRegistered = true
            })
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(waits, 1)
    }

    func testSessionChangeWhileWaitingPreventsLateRead() async {
        var current = true, reads = 0
        await HermesApprovalRefreshPolicy.run(afterWaitingHook: true,
            refresh: { reads += 1 }, canContinue: { current },
            needsFollowup: { true }, wait: { _ in current = false })
        XCTAssertEqual(reads, 1)
    }

    func testManualChecksDoNotRepeatAndMissingRequestHasFiniteFollowups() async {
        for afterHook in [false, true] {
            var reads = 0, waits = 0
            await HermesApprovalRefreshPolicy.run(afterWaitingHook: afterHook,
                refresh: { reads += 1 }, canContinue: { true },
                needsFollowup: { true }, wait: { _ in waits += 1 })
            XCTAssertEqual(reads, afterHook ? 3 : 1)
            XCTAssertEqual(waits, afterHook ? 2 : 0)
        }
    }
}
