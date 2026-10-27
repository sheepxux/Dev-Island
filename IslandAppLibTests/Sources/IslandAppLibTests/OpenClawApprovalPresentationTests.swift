import Foundation
import XCTest
@testable import IslandCore
@testable import IslandAppLib

final class OpenClawApprovalPresentationTests: XCTestCase {
    private typealias Entry = OpenClawApprovalPresentationEntry
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testExecutionRequiresCompleteCommandAndExplicitKnownTarget() {
        XCTAssertTrue(canSend(execution()))
        XCTAssertTrue(canSend(execution(host: "node", nodeID: "node-with-native-id")))
        for host in [nil, "", " \n", "remote", "sandbox", "Gateway"] as [String?] {
            XCTAssertFalse(canSend(execution(host: host)), "Unknown host must keep native fallback")
        }
        XCTAssertFalse(canSend(execution(host: "node", nodeID: nil)))
        XCTAssertFalse(canSend(execution(host: "node", nodeID: " \n")))
        XCTAssertFalse(canSend(execution(command: " \n")))
        XCTAssertTrue(canSend(execution(cwd: nil)), "Missing native optional cwd is shown honestly, not invented")
    }

    func testPluginUsesItsOwnContentAndDoesNotInventOptionalMetadata() {
        let request = plugin(severity: nil, toolName: nil)
        XCTAssertTrue(canSend(request))
        XCTAssertEqual(OpenClawApprovalPresentation.headerKey(request), "OpenClaw plugin approval")
        XCTAssertFalse(canSend(plugin(title: " \n")))
        XCTAssertFalse(canSend(plugin(description: " \n")))
        let unknownSeverity = plugin(severity: "provider-specific-risk")
        XCTAssertTrue(canSend(unknownSeverity), "A native severity string is displayed without inventing a level")
        guard case .plugin(let content) = unknownSeverity.content else { return XCTFail("Wrong request kind") }
        XCTAssertEqual(content.severity, "provider-specific-risk")
    }

    func testOnlyOfferedChoicesAndPendingUnexpiredRequestsCanRespond() {
        for request in [execution(choices: [.deny]), plugin(choices: [.deny])] {
            XCTAssertFalse(OpenClawApprovalPresentation.canRespond(request, choice: .once, at: now))
            XCTAssertTrue(OpenClawApprovalPresentation.canRespond(request, choice: .deny, at: now))
        }
        XCTAssertFalse(canSend(execution(choices: [])))
        for state: Entry.State in [.sending, .confirmed(.once), .confirmed(.deny), .handledElsewhere,
                                   .expired, .unconfirmed, .unavailable] {
            for choice in Entry.Choice.allCases {
                XCTAssertFalse(OpenClawApprovalPresentation.canRespond(execution(state: state), choice: choice, at: now))
                XCTAssertFalse(OpenClawApprovalPresentation.canRespond(plugin(state: state), choice: choice, at: now))
            }
        }
        let expiresNow = execution(expiresAt: now)
        XCTAssertFalse(canSend(expiresNow))
        XCTAssertEqual(OpenClawApprovalPresentation.displayedState(expiresNow, at: now), .expired)
        XCTAssertTrue(canSend(execution(expiresAt: now.addingTimeInterval(0.001))))
        XCTAssertFalse(canSend(execution(expiresAt: Date(timeIntervalSince1970: .infinity))))
        XCTAssertEqual(OpenClawApprovalPresentation.displayedState(execution(state: .sending, expiresAt: now), at: now),
                       .sending, "Expiry while sending cannot fabricate a final outcome")
    }

    func testKindAndDisplayedRevisionRemainPartOfSubmissionIdentity() {
        let original = execution()
        let wrongKind = Entry(identity: .init(kind: .plugin, nativeID: original.identity.nativeID, revision: "revision"),
                              content: original.content, offeredChoices: original.offeredChoices,
                              expiresAt: original.expiresAt, state: .pending)
        XCTAssertFalse(canSend(wrongKind))
        XCTAssertNotEqual(original.identity, execution(revision: "changed").identity)
        XCTAssertNotEqual(original.identity, plugin().identity)
        XCTAssertFalse(canSend(execution(revision: " \n")))
        XCTAssertFalse(canSend(execution(nativeID: "")))
    }

    func testConfirmedCopyDescribesKindSpecificPermissionNotExecutionCompletion() {
        let expected: [(Entry, String, String)] = [
            (execution(state: .confirmed(.once)), "Execution allowed once", "OpenClaw confirmed permission for this execution."),
            (execution(state: .confirmed(.deny)), "Execution denied", "OpenClaw confirmed denial of this execution."),
            (plugin(state: .confirmed(.once)), "Plugin action allowed once", "OpenClaw confirmed permission for this plugin action."),
            (plugin(state: .confirmed(.deny)), "Plugin action denied", "OpenClaw confirmed denial of this plugin action.")
        ]
        for (request, title, message) in expected {
            XCTAssertTrue(OpenClawApprovalPresentation.isReceipt(request))
            XCTAssertEqual(OpenClawApprovalPresentation.receiptTitleKey(request), title)
            XCTAssertEqual(OpenClawApprovalPresentation.messageKey(request, at: now), message)
            XCTAssertFalse(message.localizedCaseInsensitiveContains("completed"))
        }
    }

    func testGoneExpiredAndUnknownOutcomesRemainDistinct() {
        let gone = execution(state: .handledElsewhere)
        let expired = plugin(state: .expired)
        let unknown = execution(state: .unconfirmed)
        XCTAssertTrue(OpenClawApprovalPresentation.isReceipt(gone))
        XCTAssertTrue(OpenClawApprovalPresentation.isReceipt(expired))
        XCTAssertFalse(OpenClawApprovalPresentation.isReceipt(unknown))
        XCTAssertEqual(OpenClawApprovalPresentation.receiptTitleKey(gone), "Approval no longer available")
        XCTAssertEqual(OpenClawApprovalPresentation.receiptTitleKey(expired), "Approval expired")
        XCTAssertEqual(OpenClawApprovalPresentation.messageKey(unknown, at: now),
                       "The response could not be confirmed. Continue in OpenClaw before trying again.")
        XCTAssertEqual(OpenClawApprovalPresentation.messageKey(execution(command: ""), at: now),
                       "This request must be handled in OpenClaw.")
    }

    func testFullDisplayContentRemainsUnmodified() {
        let command = "python3 tool.py --path '中文/with spaces/file'\n--last OPENCLAW_FULL_COMMAND_END"
        let request = execution(command: command, cwd: "/Volumes/T7 Shield/Project")
        guard case .execution(let content) = request.content else { return XCTFail("Wrong request kind") }
        XCTAssertEqual(content.command, command)
        XCTAssertEqual(content.cwd, "/Volumes/T7 Shield/Project")
        XCTAssertEqual(OpenClawApprovalPresentation.receiptSummary(request), command)
        XCTAssertEqual(OpenClawApprovalPresentation.receiptSummary(plugin()), "Native plugin approval")
    }

    func testReceiptCompletionRequiresVisibleCurrentTerminalEntryAndRunsOnce() {
        var receipts = OpenClawApprovalPresentationReceiptState()
        let confirmed = execution(state: .confirmed(.once))
        let changed = execution(revision: "next", state: .confirmed(.once))
        XCTAssertEqual(OpenClawApprovalPresentation.receiptDurationNanoseconds, 1_200_000_000)
        XCTAssertFalse(receipts.beginCompletion(confirmed.identity, entries: [confirmed], isVisible: false))
        XCTAssertFalse(receipts.beginCompletion(confirmed.identity, entries: [execution(state: .unconfirmed)], isVisible: true))
        XCTAssertFalse(receipts.beginCompletion(confirmed.identity, entries: [changed], isVisible: true))
        XCTAssertTrue(receipts.beginCompletion(confirmed.identity, entries: [confirmed], isVisible: true))
        XCTAssertFalse(receipts.beginCompletion(confirmed.identity, entries: [confirmed], isVisible: true))
        XCTAssertTrue(receipts.activeReceipts(in: [confirmed]).isEmpty)
        receipts.reconcile([changed])
        XCTAssertTrue(receipts.completingIDs.isEmpty)
        XCTAssertEqual(receipts.activeReceipts(in: [changed]).map(\.identity), [changed.identity])
        let pluginGone = plugin(state: .handledElsewhere)
        XCTAssertTrue(receipts.beginCompletion(pluginGone.identity, entries: [pluginGone], isVisible: true))
    }

    func testNativeProjectionPreservesBridgeIdentityKindContentAndConfirmedChoice() {
        let native = nativeEntry(kind: .plugin, state: .confirmed(.deny))
        let display = Entry(native)
        XCTAssertEqual(display.identity.entryID, native.id)
        XCTAssertEqual(display.identity.nativeID, native.nativeID)
        XCTAssertEqual(display.identity.revision, native.revision)
        XCTAssertEqual(display.identity.kind, .plugin)
        XCTAssertEqual(display.state, .confirmed(.deny))
        XCTAssertEqual(display.offeredChoices, [.once, .deny])
        XCTAssertEqual(display.expiresAt, native.expiresAt)
        guard case .plugin(let content) = display.content else { return XCTFail("Must retain the native request kind") }
        XCTAssertEqual(content.title, native.title)
        XCTAssertEqual(content.description, native.description)
        XCTAssertNil(content.severity)
        XCTAssertEqual(Entry.Choice.once.nativeChoice, .once)
        XCTAssertEqual(Entry.Choice.deny.nativeChoice, .deny)
    }

    func testOrphanAttentionStillAnnouncesOnceAndNewRevisionIsIndependent() {
        var tracker = OpenClawApprovalPresentationAttentionTracker()
        let native = nativeEntry()
        let first = tracker.consume(.init(entries: [native], now: now))
        XCTAssertNotNil(first, "An approval does not require an observed task row")
        XCTAssertNil(first?.taskIdentity)
        XCTAssertNil(tracker.consume(.init(entries: [nativeEntry(state: .unavailable)], now: now)))
        XCTAssertNil(tracker.consume(.init(entries: [native], now: now)))
        XCTAssertNotNil(tracker.consume(.init(entries: [nativeEntry(revision: "new-revision")], now: now)))
        var retired = OpenClawApprovalPresentationAttentionTracker()
        XCTAssertNil(retired.consume(.init(entries: [nativeEntry(state: .handledElsewhere)], now: now)))
        XCTAssertNil(retired.consume(.init(entries: [native], now: now)))
    }

    func testSnapshotWithoutReadyConnectionKeepsNativeFallbackAndDoesNotAnnounce() {
        let native = nativeEntry()
        let waiting = Entry(native, isConnectionReady: false)
        XCTAssertEqual(waiting.state, .unavailable)
        XCTAssertFalse(OpenClawApprovalPresentation.canRespond(waiting, choice: .once, at: now))
        var tracker = OpenClawApprovalPresentationAttentionTracker()
        XCTAssertNil(tracker.consume(.init(entries: [native], isConnectionReady: false, now: now)))
        XCTAssertNotNil(tracker.consume(.init(entries: [native], isConnectionReady: true, now: now)))
        XCTAssertEqual(Entry(nativeEntry(state: .confirmed(.deny)), isConnectionReady: false).state, .confirmed(.deny),
                       "A later lost connection cannot erase an exact native acknowledgment")
    }

    func testReceiptFromAnOldBridgeCannotDismissTheSameNativeIDInANewBridge() {
        var receipts = OpenClawApprovalPresentationReceiptState()
        let old = Entry(nativeEntry(bridge: "old", state: .confirmed(.once)))
        let current = Entry(nativeEntry(bridge: "new", state: .confirmed(.once)))
        XCTAssertNotEqual(old.identity, current.identity)
        XCTAssertFalse(receipts.beginCompletion(old.identity, entries: [current], isVisible: true))
        XCTAssertTrue(receipts.beginCompletion(current.identity, entries: [current], isVisible: true))
    }

    func testLaterOpenClawReceiptKeepsThePanelAfterHermesReceiptEnds() {
        let hermes = HermesNativeApprovalEntry(id: "hermes", revision: "native-v1",
            taskIdentity: .init(source: "hermes", id: "session"), command: "echo fixture", detail: "",
            choices: [.once, .deny], state: .confirmed(.once))
        let openClaw = execution(state: .confirmed(.once))
        var hermesState = HermesApprovalReceiptState()
        var openClawState = OpenClawApprovalPresentationReceiptState()
        XCTAssertTrue(hermesState.beginCompletion(.init(hermes), entries: [hermes], isLive: true))
        func policy() -> IslandReceiptCompletionPolicy {
            .init(pendingAttentionCount: 0, hasHookReceipt: false, hasCodexReceipt: false,
                  hasHermesReceipt: !hermesState.activeReceipts(in: [hermes]).isEmpty,
                  hasOpenClawReceipt: !openClawState.activeReceipts(in: [openClaw]).isEmpty)
        }
        XCTAssertFalse(policy().canCollapse, "The earlier Hermes timer must not shorten the newer OpenClaw receipt")
        XCTAssertTrue(openClawState.beginCompletion(openClaw.identity, entries: [openClaw], isVisible: true))
        XCTAssertTrue(policy().canCollapse)
        XCTAssertFalse(openClawState.beginCompletion(openClaw.identity, entries: [openClaw], isVisible: true),
                       "The same completion cannot request a second collapse")
    }

    func testCompletedOpenClawReceiptStillWaitsForHookCodexAndNewPendingWork() {
        let receipt = plugin(state: .confirmed(.deny))
        var state = OpenClawApprovalPresentationReceiptState()
        XCTAssertTrue(state.beginCompletion(receipt.identity, entries: [receipt], isVisible: true))
        let hasOpenClawReceipt = !state.activeReceipts(in: [receipt]).isEmpty
        XCTAssertFalse(IslandReceiptCompletionPolicy(pendingAttentionCount: 0, hasHookReceipt: true,
            hasCodexReceipt: false, hasHermesReceipt: false, hasOpenClawReceipt: hasOpenClawReceipt).canCollapse)
        XCTAssertFalse(IslandReceiptCompletionPolicy(pendingAttentionCount: 0, hasHookReceipt: false,
            hasCodexReceipt: true, hasHermesReceipt: false, hasOpenClawReceipt: hasOpenClawReceipt).canCollapse)
        XCTAssertFalse(IslandReceiptCompletionPolicy(pendingAttentionCount: 1, hasHookReceipt: false,
            hasCodexReceipt: false, hasHermesReceipt: false, hasOpenClawReceipt: hasOpenClawReceipt).canCollapse)
    }

    private func nativeEntry(bridge: String = "bridge", kind: OpenClawApprovalKind = .execution,
                              revision: String = "revision", state: OpenClawApprovalState = .pending) -> OpenClawApprovalEntry {
        .init(id: "\(bridge):\(kind.rawValue):native-id", nativeID: "native-id", revision: revision, kind: kind,
              sessionKey: nil, command: kind == .execution ? "echo native command" : nil,
              host: kind == .execution ? "gateway" : nil, nodeID: nil, cwd: "/native/project", warningText: nil,
              title: kind == .plugin ? "Native plugin" : nil,
              description: kind == .plugin ? "Read the full plugin description." : nil, severity: nil, toolName: nil,
              choices: [.once, .deny], expiresAt: now.addingTimeInterval(60), state: state)
    }

    private func canSend(_ entry: Entry) -> Bool {
        OpenClawApprovalPresentation.canRespond(entry, choice: .once, at: now)
    }

    private func execution(command: String = "echo native command", host: String? = "gateway", nodeID: String? = nil,
                           cwd: String? = "/native/project", choices: Set<Entry.Choice> = [.once, .deny],
                           nativeID: String = "native-id", revision: String = "revision", state: Entry.State = .pending,
                           expiresAt: Date? = nil) -> Entry {
        .init(identity: .init(kind: .execution, nativeID: nativeID, revision: revision),
              content: .execution(.init(command: command, host: host, nodeID: nodeID, cwd: cwd, warningText: nil)),
              offeredChoices: choices, expiresAt: expiresAt ?? now.addingTimeInterval(60), state: state)
    }

    private func plugin(title: String = "Native plugin approval", description: String = "Review this sensitive action.",
                        severity: String? = "warning", toolName: String? = "native_tool", choices: Set<Entry.Choice> = [.once, .deny],
                        state: Entry.State = .pending) -> Entry {
        .init(identity: .init(kind: .plugin, nativeID: "native-id", revision: "revision"),
              content: .plugin(.init(title: title, description: description, severity: severity, toolName: toolName)),
              offeredChoices: choices, expiresAt: now.addingTimeInterval(60), state: state)
    }
}
