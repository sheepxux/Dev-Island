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

    func testARequestFromCodexsOwnAppOpensTheIslandEvenWhileCodexIsInFront() {
        // The owner's rule of 2026-11-25 (contract v7.2.80).
        func held(_ frontmost: String?, _ source: String, _ jump: SessionJumpContext?,
                  _ occasion: SmartSuppression.Occasion) -> Bool {
            SmartSuppression.suppresses(frontmostBundleIdentifier: frontmost, source: source,
                                        jumpContext: jump, enabled: true, occasion: occasion)
        }
        XCTAssertFalse(held(codexApp, "codex", nil, .request), "an approval in Codex Desktop opens the island")
        XCTAssertFalse(held(codexApp, "codex", context(nil), .request))
        XCTAssertFalse(held(codexApp, "codex", context(""), .request))
        XCTAssertFalse(held(codexApp, "codex", context(codexApp), .request),
                       "a Hook run by the desktop app names the app itself as the session's host")
        XCTAssertTrue(SmartSuppression.requestAlwaysOpens(source: "codex", jumpContext: context(codexApp)))
        XCTAssertTrue(held(codexApp, "codex", nil, .result), "a finished or failed turn is still held back")
        // A Codex CLI session is held back by its terminal, as any CLI is.
        XCTAssertTrue(held(terminal, "codex", context(terminal), .request))
        XCTAssertFalse(SmartSuppression.requestAlwaysOpens(source: "codex", jumpContext: context(terminal)))
        XCTAssertTrue(SmartSuppression.requestAlwaysOpens(source: "codex", jumpContext: nil))
        // Other Agents' apps keep the rule: only Codex was decided.
        XCTAssertTrue(held(SmartSuppression.claudeDesktopBundleIdentifier, "claude-code", nil, .request))
        XCTAssertFalse(SmartSuppression.requestAlwaysOpens(source: "claude-code", jumpContext: nil))
    }

    @MainActor
    func testARequestWithNoSessionIsNeverHeldBackAndTheSettingDefaultsOn() throws {
        let suite = "SmartSuppressionTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(SmartSuppression.suppressesAutomaticOpen(for: nil, in: [], occasion: .request,
                                                                defaults: defaults))
        TaskNotificationPreferences.registerDefaults(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: TaskNotificationPreferences.smartSuppressionKey), "on by default")
        // An Agent with no app of its own cannot be in front.
        XCTAssertFalse(SmartSuppression.suppressesAutomaticOpen(
            for: TaskIdentity(source: "unknown-agent", id: "s"), in: [], occasion: .request, defaults: defaults))
    }

    func testAWaitingRequestHoldsThePanelOpenHoweverItWasOpened() {
        XCTAssertTrue(AttentionFocusPolicy.holdsPanelOpen(pendingCount: 1))
        XCTAssertTrue(AttentionFocusPolicy.holdsPanelOpen(pendingCount: 3))
        XCTAssertFalse(AttentionFocusPolicy.holdsPanelOpen(pendingCount: 0), "nothing waits: leaving collapses as before")
    }
}
