import XCTest
import IslandCore
@testable import IslandAppLib

/// The island does not pop open for a session whose own app is already in
/// front, and a waiting request holds an open panel against the pointer
/// leaving. Both as Vibe Island behaves.
final class SmartSuppressionTests: XCTestCase {
    private let terminal = "com.mitchellh.ghostty"
    private let codexApp = "com.openai.codex"

    private func context(_ bundle: String?) -> SessionJumpContext? {
        SessionJumpContext(terminalBundleIdentifier: bundle, terminalProgram: nil, tty: "/dev/ttys001")
    }

    func testACLISessionLivesInTheTerminalItReported() {
        XCTAssertEqual(SmartSuppression.hostBundleIdentifiers(source: "claude-code", jumpContext: context(terminal)),
                       [terminal])
        XCTAssertEqual(SmartSuppression.hostBundleIdentifiers(source: "codex", jumpContext: context(terminal)),
                       [terminal], "a Codex CLI session is not in Codex's desktop app")
    }

    func testASessionWithNoTerminalLivesInItsAgentsDesktopApp() {
        XCTAssertEqual(SmartSuppression.hostBundleIdentifiers(source: "codex", jumpContext: nil), [codexApp])
        XCTAssertEqual(SmartSuppression.hostBundleIdentifiers(source: "claude-code", jumpContext: nil),
                       [SmartSuppression.claudeDesktopBundleIdentifier])
        XCTAssertTrue(SmartSuppression.hostBundleIdentifiers(source: "unknown-agent", jumpContext: nil).isEmpty)
    }

    func testOnlyTheSessionsOwnFrontmostAppHoldsTheIslandShut() {
        func held(_ frontmost: String?, _ source: String, _ jump: SessionJumpContext?, enabled: Bool = true) -> Bool {
            SmartSuppression.suppresses(frontmostBundleIdentifier: frontmost, source: source,
                                        jumpContext: jump, enabled: enabled)
        }
        XCTAssertTrue(held(terminal, "claude-code", context(terminal)))
        XCTAssertTrue(held(codexApp, "codex", nil))
        XCTAssertFalse(held("com.apple.Safari", "codex", nil), "another app in front: the island opens")
        XCTAssertFalse(held(codexApp, "codex", context(terminal)),
                       "the desktop app in front says nothing about a CLI session in a terminal")
        XCTAssertFalse(held(terminal, "codex", nil), "a session that reported no terminal is not guessed into one")
        XCTAssertFalse(held(nil, "codex", nil), "no frontmost app known: never hold a request back")
        XCTAssertFalse(held("", "codex", nil))
        XCTAssertFalse(held(codexApp, "codex", nil, enabled: false), "switched off, every request opens the island")
        XCTAssertFalse(held(codexApp, "unknown-agent", nil))
    }

    @MainActor
    func testARequestWithNoSessionIsNeverHeldBackAndTheSettingDefaultsOn() throws {
        let suite = "SmartSuppressionTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(SmartSuppression.suppressesAutomaticOpen(for: nil, in: [], defaults: defaults))
        TaskNotificationPreferences.registerDefaults(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: TaskNotificationPreferences.smartSuppressionKey), "on by default")
        // An Agent with no app of its own cannot be in front.
        XCTAssertFalse(SmartSuppression.suppressesAutomaticOpen(
            for: TaskIdentity(source: "unknown-agent", id: "s"), in: [], defaults: defaults))
    }

    func testAWaitingRequestHoldsThePanelOpenHoweverItWasOpened() {
        XCTAssertTrue(AttentionFocusPolicy.holdsPanelOpen(pendingCount: 1))
        XCTAssertTrue(AttentionFocusPolicy.holdsPanelOpen(pendingCount: 3))
        XCTAssertFalse(AttentionFocusPolicy.holdsPanelOpen(pendingCount: 0), "nothing waits: leaving collapses as before")
    }
}
