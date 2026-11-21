import Carbon.HIToolbox
import IslandCore
import SwiftUI
import XCTest
@testable import IslandAppLib

final class GlobalDecisionShortcutPolicyTests: XCTestCase {
    /// A request that has been waiting for a while, so that only the test
    /// about arriving is about arriving.
    private func permission(_ session: String, arrived: Date = Date().addingTimeInterval(-30)) -> AgentActionRequest {
        AgentActionRequest(
            source: "codex",
            sessionId: session,
            kind: .permission,
            title: "Run tests",
            message: "swift test",
            createdAt: arrived
        )
    }

    func testAChordPressedAsARequestArrivesShowsTheIslandInstead() {
        // The press was already on its way when the request came: it was
        // meant for whatever was in front of the user a moment earlier.
        let arrived = Date(timeIntervalSince1970: 1_800_000_000)
        let request = permission("a", arrived: arrived)
        for shortcut in [GlobalDecisionShortcut.allow, .deny] {
            XCTAssertEqual(
                GlobalDecisionShortcutPolicy.action(for: shortcut, in: [request], now: arrived.addingTimeInterval(0.3)),
                .revealIsland(request.taskIdentity)
            )
        }
        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .deny, in: [request],
                                                now: arrived.addingTimeInterval(GlobalDecisionShortcutPolicy.arrivalGrace)),
            .respond(requestID: request.id, decision: .deny),
            "after the grace the chord decides"
        )
        XCTAssertEqual(GlobalDecisionShortcutPolicy.arrivalGrace, RequestArrivalHold.seconds)
    }

    func testEmptyQueueRevealsIslandWithoutTarget() {
        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .allow, in: []),
            .revealIsland(nil)
        )
        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .deny, in: []),
            .revealIsland(nil)
        )
    }

    func testAChordJustAfterTheFrontRequestLeftOnItsOwnShowsTheIslandInstead() {
        // The press was aimed at the request that expired, not at the one
        // that took its place.
        let promoted = permission("b")
        let left = Date(timeIntervalSince1970: 1_800_000_000)
        for shortcut in [GlobalDecisionShortcut.allow, .deny] {
            XCTAssertEqual(
                GlobalDecisionShortcutPolicy.action(for: shortcut, in: [promoted], frontLeftUnattendedAt: left,
                                                    now: left.addingTimeInterval(0.2)),
                .revealIsland(promoted.taskIdentity)
            )
        }
        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .allow, in: [promoted], frontLeftUnattendedAt: left,
                                                now: left.addingTimeInterval(GlobalDecisionShortcutPolicy.unattendedDepartureGrace)),
            .respond(requestID: promoted.id, decision: .allow),
            "after the grace the chord decides again"
        )
        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .allow, in: [promoted], frontLeftUnattendedAt: nil),
            .respond(requestID: promoted.id, decision: .allow)
        )
    }

    func testFrontPermissionRequestOwnsBothChords() {
        let first = permission("a")
        let second = permission("b")

        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .allow, in: [first, second]),
            .respond(requestID: first.id, decision: .allow)
        )
        XCTAssertEqual(
            GlobalDecisionShortcutPolicy.action(for: .deny, in: [first, second]),
            .respond(requestID: first.id, decision: .deny)
        )
    }

    func testQuestionAndPlanReviewAreNeverDecidedBlindly() {
        let question = AgentActionRequest(
            source: "claude-code",
            sessionId: "q",
            kind: .question,
            title: "Choose",
            message: "Pick one",
            questions: [
                AgentQuestion(
                    question: "Tone?",
                    header: "Tone",
                    options: [AgentQuestionOption(label: "Warm")]
                ),
            ]
        )
        let plan = AgentActionRequest(
            source: "claude-code",
            sessionId: "p",
            kind: .planReview,
            title: "Review plan",
            message: "Ready",
            planReview: AgentPlanReview(
                markdown: "# Plan",
                originalInputJSON: Data("{}".utf8)
            )
        )

        for shortcut in GlobalDecisionShortcut.allCases {
            XCTAssertEqual(
                GlobalDecisionShortcutPolicy.action(for: shortcut, in: [question, permission("later")]),
                .revealIsland(question.taskIdentity)
            )
            XCTAssertEqual(
                GlobalDecisionShortcutPolicy.action(for: shortcut, in: [plan]),
                .revealIsland(plan.taskIdentity)
            )
        }
    }

    func testTheKeysAreVibeIslandsControlYAndControlN() {
        XCTAssertEqual(GlobalDecisionShortcut.allow.carbonKeyCode, UInt32(kVK_ANSI_Y))
        XCTAssertEqual(GlobalDecisionShortcut.deny.carbonKeyCode, UInt32(kVK_ANSI_N))
        XCTAssertEqual(GlobalDecisionShortcut.carbonModifiers, UInt32(controlKey))
        XCTAssertEqual(GlobalDecisionShortcut.allow.displayString, "⌃Y")
        XCTAssertEqual(GlobalDecisionShortcut.deny.displayString, "⌃N")
        XCTAssertEqual(GlobalDecisionShortcut.allow.decision, .allow)
        XCTAssertEqual(GlobalDecisionShortcut.deny.decision, .deny)
    }

    // MARK: - The keys are Dev Island's only while their buttons are on screen

    func testTheKeysAreRegisteredOnlyWhileACardShowsItsDecisionButtons() {
        let card = IslandAttentionItem.ID.action(UUID())
        XCTAssertTrue(GlobalDecisionShortcutPolicy.registersKeys(isEnabled: true, owner: card))
        XCTAssertFalse(GlobalDecisionShortcutPolicy.registersKeys(isEnabled: true, owner: nil),
                       "with nothing to decide on screen, Control-Y and Control-N stay with the app in front")
        XCTAssertFalse(GlobalDecisionShortcutPolicy.registersKeys(isEnabled: false, owner: card),
                       "the Settings switch turns them off altogether")
    }

    func testAPressDecidesOnlyTheFrontRequestWhoseButtonsAreShowing() {
        let front = UUID()
        let behind = UUID()
        func target(_ owner: IslandAttentionItem.ID?, pending: [UUID] = [front, behind],
                    expanded: Bool = true, tour: Bool = false) -> GlobalDecisionShortcutPolicy.Target {
            GlobalDecisionShortcutPolicy.target(owner: owner, pendingRequestIDs: pending, codexApprovalIDs: [],
                                                islandIsExpanded: expanded, tourIsRunning: tour)
        }
        XCTAssertEqual(target(.action(front)), .request(front))
        XCTAssertEqual(target(.action(behind)), .nothing,
                       "the card on screen is not the front of the queue: the press is dropped, the claim stands")
        // Out of date: the keys go back to the app in front.
        XCTAssertEqual(target(nil), .stale, "the claim was given up while the press was on its way")
        XCTAssertEqual(target(.action(UUID())), .stale, "the request has gone")
        XCTAssertEqual(target(.action(front), pending: []), .stale)
        XCTAssertEqual(target(.action(front), expanded: false), .stale, "the island is closed: nothing shows the keys")
        XCTAssertEqual(target(.action(front), tour: true), .stale, "the Welcome tour's examples are never decided")
    }

    func testACodexApprovalIsAnsweredThroughItsOwnCardAndNothingElseIs() {
        func target(_ owner: IslandAttentionItem.ID) -> GlobalDecisionShortcutPolicy.Target {
            GlobalDecisionShortcutPolicy.target(owner: owner, pendingRequestIDs: [UUID()], codexApprovalIDs: ["a"],
                                                islandIsExpanded: true, tourIsRunning: false)
        }
        XCTAssertEqual(target(.codexApproval("a")), .card(.codexApproval("a")))
        XCTAssertEqual(target(.codexApproval("gone")), .stale, "the approval is no longer waiting")
        XCTAssertEqual(target(.nativeQuestion("q")), .stale)
        XCTAssertEqual(target(.hermesApproval("h")), .stale)
        XCTAssertEqual(target(.openClawApproval("o")), .stale)
    }

    @MainActor
    func testOnlyTheOwnerCanGiveTheKeysUp() {
        let claims = DecisionKeyClaims()
        var changes = 0
        claims.onChange = { changes += 1 }
        let first = IslandAttentionItem.ID.action(UUID())
        let second = IslandAttentionItem.ID.action(UUID())

        claims.claim(first)
        claims.claim(first)
        XCTAssertEqual(claims.owner, first)
        XCTAssertEqual(changes, 1, "claiming again changes nothing")

        // The keys pass to the next card; the old card's release arrives late.
        claims.claim(second)
        claims.release(first)
        XCTAssertEqual(claims.owner, second)
        XCTAssertEqual(changes, 2)

        claims.release(second)
        XCTAssertNil(claims.owner)
        XCTAssertEqual(changes, 3)

        claims.releaseAll()
        XCTAssertEqual(changes, 3, "nothing to give back")
        claims.claim(first)
        claims.releaseAll()
        XCTAssertNil(claims.owner)
        XCTAssertEqual(changes, 5)
    }

    func testARowClaimsOnlyInTheRealPanelAndOnlyWhileItOwnsTheKeys() {
        let card = IslandAttentionItem.ID.action(UUID())
        XCTAssertEqual(DecisionKeyClaim.claimed(card, isActive: true, keysAreLive: true), card)
        XCTAssertNil(DecisionKeyClaim.claimed(card, isActive: false, keysAreLive: true),
                     "held, not the oldest, or the panel is not on screen")
        XCTAssertNil(DecisionKeyClaim.claimed(card, isActive: true, keysAreLive: false),
                     "a preview, a snapshot or the Welcome tour")
    }

    func testPreferenceDefaultsOnAndFollowsUserOverride() {
        let suite = "GlobalDecisionShortcutPolicyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        GlobalDecisionShortcutPreferences.registerDefaults(in: defaults)
        XCTAssertTrue(GlobalDecisionShortcutPreferences.isEnabled(in: defaults))

        defaults.set(false, forKey: GlobalDecisionShortcutPreferences.enabledKey)
        XCTAssertFalse(GlobalDecisionShortcutPreferences.isEnabled(in: defaults))
    }
}
