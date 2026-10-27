import XCTest
import IslandCore
@testable import IslandAppLib

final class HermesApprovalPresentationTests: XCTestCase {
    func testOnlyPendingNativeChoicesCanBeSentAndFullCommandIsRequired() {
        let pending = entry()
        XCTAssertTrue(HermesApprovalPresentation.canRespond(pending, choice: .once))
        XCTAssertTrue(HermesApprovalPresentation.canRespond(pending, choice: .deny))
        XCTAssertFalse(HermesApprovalPresentation.canRespond(entry(choices: [.deny]), choice: .once))
        XCTAssertTrue(HermesApprovalPresentation.canRespond(entry(choices: [.deny]), choice: .deny))
        XCTAssertFalse(HermesApprovalPresentation.canRespond(entry(command: " \n"), choice: .once))
        for state: HermesNativeApprovalState in [.sending, .confirmed(.once), .confirmed(.deny), .handledElsewhere, .unconfirmed, .unavailable] {
            for choice in HermesNativeApprovalChoice.allCases {
                XCTAssertFalse(HermesApprovalPresentation.canRespond(entry(state: state), choice: choice))
            }
        }
    }

    func testMissingNativeRequestDoesNotClaimTheResponseWasConfirmed() {
        XCTAssertTrue(HermesApprovalPresentation.isReceipt(entry(state: .confirmed(.once))))
        XCTAssertTrue(HermesApprovalPresentation.isReceipt(entry(state: .handledElsewhere)))
        XCTAssertEqual(HermesApprovalPresentation.messageKey(entry(state: .handledElsewhere)),
                       "This request is no longer available here. Continue in Hermes.")
        XCTAssertEqual(HermesApprovalPresentation.messageKey(entry(state: .unconfirmed)),
                       "The response could not be confirmed. Continue in Hermes before trying again.")
        for state: HermesNativeApprovalState in [.pending, .sending, .unconfirmed, .unavailable] {
            XCTAssertFalse(HermesApprovalPresentation.isReceipt(entry(state: state)))
            for choice in HermesNativeApprovalChoice.allCases {
                XCTAssertNotEqual(HermesApprovalPresentation.messageKey(entry(state: state)),
                                  HermesApprovalPresentation.messageKey(entry(state: .confirmed(choice))))
            }
        }
    }

    func testConfirmedReceiptsNameThePermissionChoiceWithoutClaimingExecutionCompleted() {
        let expected: [(HermesNativeApprovalChoice, String)] = [
            (.once, "Execution allowed once"), (.deny, "Execution denied")
        ]
        for (choice, message) in expected {
            let receipt = entry(state: .confirmed(choice))
            XCTAssertTrue(HermesApprovalPresentation.isReceipt(receipt))
            XCTAssertEqual(HermesApprovalPresentation.messageKey(receipt), message)
            for nextChoice in HermesNativeApprovalChoice.allCases {
                XCTAssertFalse(HermesApprovalPresentation.canRespond(receipt, choice: nextChoice))
            }
        }
    }

    func testReconnectDoesNotAnnounceTwiceButChangedCommandRevisionNeedsAttention() {
        var tracker = HermesApprovalAttentionTracker()
        let pending = entry()
        XCTAssertEqual(tracker.consume(.init(entries: [pending])), pending.taskIdentity)
        XCTAssertNil(tracker.consume(.init(entries: [entry(state: .unavailable)])))
        XCTAssertNil(tracker.consume(.init(entries: [pending])))
        let changed = entry(revision: "changed-command")
        XCTAssertEqual(tracker.consume(.init(entries: [changed])), changed.taskIdentity)
        XCTAssertNil(tracker.consume(.init(entries: [changed])))
    }

    func testReceiptTimersRejectHiddenOldAndUnconfirmedEntries() {
        var receipt = HermesApprovalReceiptState()
        let confirmed = entry(state: .confirmed(.once))
        let identity = HermesApprovalIdentity(confirmed)
        XCTAssertFalse(receipt.beginCompletion(identity, entries: [confirmed], isLive: false))
        XCTAssertFalse(receipt.beginCompletion(identity, entries: [entry(state: .unconfirmed)], isLive: true))
        XCTAssertFalse(receipt.beginCompletion(identity, entries: [entry(revision: "new", state: .confirmed(.once))], isLive: true))
        XCTAssertTrue(receipt.beginCompletion(identity, entries: [confirmed], isLive: true))
        XCTAssertFalse(receipt.beginCompletion(identity, entries: [confirmed], isLive: true))
        XCTAssertTrue(receipt.activeReceipts(in: [confirmed]).isEmpty)
        receipt.reconcile([entry(revision: "new", state: .confirmed(.once))])
        XCTAssertTrue(receipt.completingIDs.isEmpty)
        XCTAssertEqual(receipt.activeReceipts(in: [entry(revision: "new", state: .confirmed(.once))]).count, 1)
    }

    func testEndedRequestNeverAutoExpandsAndUnknownOutcomeStillHasNativeFallback() {
        var tracker = HermesApprovalAttentionTracker()
        XCTAssertNil(tracker.consume(.init(entries: [entry(state: .handledElsewhere)])))
        XCTAssertNil(tracker.consume(.init(entries: [entry()])), "A retired request cannot become a fresh announcement")
        XCTAssertNil(tracker.consume(.init(entries: [entry(id: "unknown", state: .unconfirmed)])))
        let unknown = entry(id: "unknown", state: .unconfirmed)
        let attention = IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [],
                                                   hermesEntries: [unknown], queue: .init())
        XCTAssertEqual(attention.count, 1)
        XCTAssertEqual(attention.items.map(\.id), [.hermesApproval("unknown")])
    }

    private func entry(id: String = "request", revision: String = "original",
                       command: String = "echo native command", choices: [HermesNativeApprovalChoice] = [.once, .deny],
                       state: HermesNativeApprovalState = .pending) -> HermesNativeApprovalEntry {
        .init(id: id, revision: revision, taskIdentity: .init(source: "hermes", id: "session"),
              command: command, detail: "Native description", choices: choices, state: state)
    }
}
