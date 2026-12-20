import XCTest
import IslandCore
@testable import IslandAppLib

final class LocalAgentDiscoveryPresentationTests: XCTestCase {
    @MainActor
    func testClaudeDesktopWithoutCLIIsDiscoveredWithoutConnectingOrChangingJumpTargets() {
        let descriptors: [LocalAgentDescriptor] = [.claudeCode, .codex, .hermes, .openClaw]
        let applications = LocalAgentDiscovery.applicationSources(from: descriptors) {
            $0 == "com.anthropic.claudefordesktop"
        }
        let sources = LocalAgentDiscovery.sources(
            from: descriptors, applicationSources: applications,
            homeDirectory: URL(fileURLWithPath: "/fixture"), isExecutable: { _ in false })
        XCTAssertEqual(sources, ["claude-code"])
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .disconnected, isDetected: sources.contains("claude-code")),
                       .detected)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .disconnected, descriptor: .claudeCode), .connect)
        XCTAssertTrue(LocalAgentDescriptor.claudeCode.appCandidates.isEmpty)
        XCTAssertTrue(LocalAgentDescriptor.claudeCode.usesTerminalFallback)
    }

    @MainActor
    func testApplicationDiscoveryRetainsOtherDesktopAppsAndDoesNotInventAnInstallation() {
        let descriptors: [LocalAgentDescriptor] = [.claudeCode, .codex, .hermes, .openClaw]
        for (bundleID, source) in [("com.openai.codex", "codex"), ("com.nousresearch.hermes", "hermes"),
                                   ("ai.openclaw.mac", "openclaw")] {
            XCTAssertEqual(LocalAgentDiscovery.applicationSources(from: descriptors) { $0 == bundleID }, [source])
        }
        let applications = LocalAgentDiscovery.applicationSources(from: descriptors) { _ in false }
        let sources = LocalAgentDiscovery.sources(
            from: descriptors, applicationSources: applications,
            homeDirectory: URL(fileURLWithPath: "/fixture"), isExecutable: { _ in false })
        XCTAssertTrue(sources.isEmpty)
    }

    func testApplicationDiscoveryIsOnlyASourceHintNotAConnection() {
        let sources = LocalAgentDiscovery.sources(
            from: [.codex, .claudeCode, .hermes], applicationSources: ["codex", "not-in-registry"],
            homeDirectory: URL(fileURLWithPath: "/fixture"), isExecutable: { _ in false })
        XCTAssertEqual(sources, ["codex"])
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .disconnected, isDetected: true), .detected)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .disconnected, descriptor: .codex), .connect)
    }

    func testDiscoveryChecksOnlyBoundedKnownExecutablesAndNeverConfigFiles() {
        var checked: [String] = []
        let sources = LocalAgentDiscovery.sources(
            from: [.claudeCode, .codex], applicationSources: [],
            homeDirectory: URL(fileURLWithPath: "/fixture"), isExecutable: { path in
                checked.append(path)
                return path == "/fixture/.local/bin/claude"
            })
        XCTAssertEqual(sources, ["claude-code"])
        XCTAssertLessThanOrEqual(checked.count, 11)
        XCTAssertFalse(checked.contains { $0.hasSuffix(".json") || $0.hasSuffix(".toml") })
        XCTAssertTrue(checked.allSatisfy { $0.hasPrefix("/fixture/") || $0.hasPrefix("/opt/homebrew/bin/")
            || $0.hasPrefix("/usr/local/bin/") })
    }

    func testDetectedDisconnectedToolsAreVisibleWithoutHidingExistingAttention() {
        let grouped = LocalAgentRowPresentation.grouped(
            [.claudeCode, .codex, .hermes, .openClaw], states: [
                "claude-code": .connected, "codex": .configured,
                "hermes": .disconnected, "openclaw": .disconnected
            ], detectedSources: ["hermes"])
        XCTAssertEqual(grouped.map(\.group), [.needsAttention, .connected, .detected, .notConnected])
        XCTAssertEqual(grouped.map { $0.descriptors.map(\.source) },
                       [["codex"], ["claude-code"], ["hermes"], ["openclaw"]])
    }

    func testWelcomePrioritizesDetectedAndConfiguredToolsIncludingCorePreview() {
        let descriptors = OnboardingAgentSelection.descriptors(
            from: LocalAgentRegistry.all, detectedSources: ["cursor", "hermes", "openclaw"],
            states: ["codex": .configured])
        XCTAssertEqual(descriptors.map(\.source), ["codex", "hermes", "openclaw", "cursor", "claude-code"])
        XCTAssertEqual(descriptors.filter { $0.releaseStage == .preview }.map(\.source), ["hermes", "openclaw"])
    }
}
