import IslandCore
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

    func testChordsAreDistinctAndUseAllThreeModifiers() {
        let keyCodes = Set(GlobalDecisionShortcut.allCases.map(\.carbonKeyCode))
        XCTAssertEqual(keyCodes.count, GlobalDecisionShortcut.allCases.count)
        XCTAssertEqual(Set(GlobalDecisionShortcut.allCases.map(\.displayString)).count, 2)
        for glyphs in GlobalDecisionShortcut.allCases.map(\.displayString) {
            XCTAssertTrue(glyphs.hasPrefix("⌃⌥⌘"))
        }
        XCTAssertEqual(GlobalDecisionShortcut.allow.decision, .allow)
        XCTAssertEqual(GlobalDecisionShortcut.deny.decision, .deny)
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
