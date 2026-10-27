import XCTest
@testable import IslandAppLib
import IslandCore

final class OnboardingAgentSelectionTests: XCTestCase {
    func testWelcomeDefaultsToStableConnectorsWithoutPromotingUndetectedPreviewTools() {
        let selection = OnboardingAgentSelection.descriptors(
            from: LocalAgentRegistry.all
        )
        let selectedSources = selection.map(\.source)
        let stableSources = LocalAgentRegistry.all
            .filter { $0.releaseStage == .stable }
            .map(\.source)

        XCTAssertLessThanOrEqual(selection.count, OnboardingAgentSelection.maximumLocalAgents)
        XCTAssertTrue(selection.allSatisfy { $0.releaseStage == .stable })
        for source in stableSources {
            XCTAssertTrue(selectedSources.contains(source), source)
        }
        XCTAssertEqual(
            selectedSources,
            [
                "claude-code", "codex", "cursor",
            ]
        )
        XCTAssertFalse(
            selectedSources.contains("opencode"),
            "OpenCode remains discoverable in complete Settings while Preview"
        )
    }

    func testWelcomeShowsDetectedCorePreviewToolsWithoutInstallingThem() {
        let selection = OnboardingAgentSelection.descriptors(
            from: LocalAgentRegistry.all,
            detectedSources: ["hermes", "openclaw", "opencode"]
        )
        XCTAssertEqual(selection.map(\.source), ["hermes", "openclaw", "claude-code", "codex", "cursor"])
        XCTAssertTrue(selection.prefix(2).allSatisfy { $0.releaseStage == .preview })
        XCTAssertTrue(OnboardingAgentSelection.opensSettings(for: .hermes))
        XCTAssertTrue(OnboardingAgentSelection.opensSettings(for: .openClaw))
        XCTAssertFalse(OnboardingAgentSelection.opensSettings(for: .claudeCode))
        XCTAssertFalse(OnboardingAgentSelection.opensSettings(for: .codex))
    }

    func testWelcomeRetainsConfiguredCorePreviewToolsWithoutDiscovery() {
        let selection = OnboardingAgentSelection.descriptors(
            from: LocalAgentRegistry.all,
            states: ["hermes": .configured, "openclaw": .updateRequired, "opencode": .connected]
        )
        XCTAssertEqual(selection.map(\.source), ["hermes", "openclaw", "claude-code", "codex", "cursor"])
        XCTAssertLessThanOrEqual(selection.count, OnboardingAgentSelection.maximumLocalAgents)
    }

    func testExactAgentSettingsRequestCanRevealTheSameRowAgain() {
        let presentation = SettingsPresentation()
        presentation.showsHistory = true
        XCTAssertTrue(presentation.requestAgent("hermes"))
        XCTAssertEqual(presentation.requestedAgentSource, "hermes")
        XCTAssertEqual(presentation.agentRequestID, 1)
        XCTAssertFalse(presentation.showsHistory)
        XCTAssertTrue(presentation.requestAgent("hermes"))
        XCTAssertEqual(presentation.agentRequestID, 2)
        XCTAssertTrue(presentation.requestAgent("openclaw"))
        XCTAssertEqual(presentation.requestedAgentSource, "openclaw")
        XCTAssertEqual(presentation.agentRequestID, 3)
        XCTAssertFalse(presentation.requestAgent("not-an-agent"))
        XCTAssertEqual(presentation.requestedAgentSource, "openclaw")
        XCTAssertEqual(presentation.agentRequestID, 3)
    }

    func testBulkUpdatePlanIncludesOnlyShownAgentsThatNeedRefresh() {
        let selection = OnboardingAgentSelection.descriptors(
            from: LocalAgentRegistry.all
        )
        let states: [String: LocalAgentHookConnectionState] = [
            "claude-code": .updateRequired,
            "codex": .connected,
            "cursor": .disconnected,
            "gemini-cli": .updateRequired,
            "opencode": .updateRequired,
        ]

        XCTAssertEqual(
            OnboardingAgentSelection.descriptorsNeedingUpdate(
                from: selection,
                states: states
            ).map(\.source),
            ["claude-code"]
        )
    }

    func testConnectionRefreshIsLatestWins() {
        var state = OnboardingConnectionOperationState()
        let first = UUID()
        let second = UUID()

        XCTAssertEqual(state.beginRefresh(id: first), first)
        XCTAssertEqual(state.beginRefresh(id: second), second)
        XCTAssertFalse(state.completeRefresh(id: first))
        XCTAssertTrue(state.completeRefresh(id: second))
        XCTAssertFalse(state.isBusy)
    }

    func testMutationSupersedesRefreshAndOwnsAllWorkingSources() {
        var state = OnboardingConnectionOperationState()
        let refresh = UUID()
        let mutation = UUID()
        let sources: Set<String> = ["claude-code", "codex"]

        XCTAssertEqual(state.beginRefresh(id: refresh), refresh)
        XCTAssertEqual(
            state.beginMutation(sources: sources, isBulk: true, id: mutation),
            mutation
        )
        XCTAssertFalse(state.completeRefresh(id: refresh))
        XCTAssertEqual(state.workingSources, sources)
        XCTAssertTrue(state.isBulkUpdating)
        XCTAssertNil(
            state.beginMutation(
                sources: ["cursor"],
                isBulk: false,
                id: UUID()
            )
        )
        XCTAssertNil(state.beginRefresh(id: UUID()))
        XCTAssertTrue(state.completeMutation(id: mutation))
        XCTAssertTrue(state.workingSources.isEmpty)
        XCTAssertFalse(state.isBulkUpdating)
        XCTAssertFalse(state.isBusy)
    }

    func testDepartedWelcomeRejectsLateMutationResult() {
        var state = OnboardingConnectionOperationState()
        let mutation = UUID()

        XCTAssertEqual(
            state.beginMutation(
                sources: ["claude-code"],
                isBulk: false,
                id: mutation
            ),
            mutation
        )
        state.invalidate()

        XCTAssertFalse(state.completeMutation(id: mutation))
        XCTAssertTrue(state.workingSources.isEmpty)
        XCTAssertFalse(state.isBusy)
    }

    func testMutationClassificationRequiresFinalReadBack() {
        let snapshot = hookSnapshot([
            ("claude-code", .connected),
            ("codex", .configured),
            ("cursor", .updateRequired),
            ("gemini-cli", .connected),
        ])

        let outcome = OnboardingConnectionWorker.classifyMutation(
            targetSources: [
                "claude-code", "codex", "cursor", "gemini-cli", "missing",
            ],
            writeFailedSources: ["gemini-cli"],
            snapshot: snapshot
        )

        XCTAssertEqual(
            outcome.failedSources,
            ["cursor", "gemini-cli", "missing"]
        )
        XCTAssertEqual(outcome.snapshot, snapshot)
        XCTAssertEqual(outcome.pendingAuthorizationSources, ["codex"])
    }

    func testAuthorizationFollowsOnlyTheSuccessfulSelectedCodexConnection() {
        let snapshot = hookSnapshot([("codex", .configured), ("claude-code", .connected)])
        let otherAgent = OnboardingConnectionWorker.classifyMutation(
            targetSources: ["claude-code"], writeFailedSources: [], snapshot: snapshot
        )
        XCTAssertTrue(otherAgent.pendingAuthorizationSources.isEmpty)

        let failedCodex = OnboardingConnectionWorker.classifyMutation(
            targetSources: ["codex"], writeFailedSources: ["codex"], snapshot: snapshot
        )
        XCTAssertTrue(failedCodex.pendingAuthorizationSources.isEmpty)

        let authorizedCodex = OnboardingConnectionWorker.classifyMutation(
            targetSources: ["codex"], writeFailedSources: [],
            snapshot: hookSnapshot([("codex", .connected)])
        )
        XCTAssertTrue(authorizedCodex.pendingAuthorizationSources.isEmpty)
    }

    private func hookSnapshot(
        _ states: [(String, LocalAgentHookConnectionState)]
    ) -> LocalAgentHookHealthSnapshot {
        LocalAgentHookHealthSnapshot(
            agents: states.map { source, state in
                LocalAgentHookConnection(
                    source: source,
                    displayName: source,
                    state: state
                )
            }
        )
    }
}
