import XCTest
@testable import IslandAppLib

final class LocalAgentInstallationPresentationTests: XCTestCase {
    func testInitialRefreshResolvesCheckingState() {
        var state = LocalAgentInstallationOperationState()
        let id = UUID()

        XCTAssertEqual(state.installationState, .checking)
        XCTAssertEqual(state.beginRefresh(id: id), id)
        XCTAssertTrue(state.isBusy)
        XCTAssertFalse(state.isApplyingChange)

        XCTAssertTrue(state.accept(.updateRequired, for: id))
        XCTAssertEqual(state.installationState, .updateRequired)
        XCTAssertFalse(state.isBusy)
    }

    func testNewRefreshRejectsLateOlderResult() {
        var state = LocalAgentInstallationOperationState(
            installationState: .current
        )
        let first = UUID()
        let second = UUID()

        XCTAssertEqual(state.beginRefresh(id: first), first)
        XCTAssertEqual(state.beginRefresh(id: second), second)
        XCTAssertFalse(state.accept(.absent, for: first))
        XCTAssertEqual(state.installationState, .current)
        XCTAssertTrue(state.accept(.updateRequired, for: second))
        XCTAssertEqual(state.installationState, .updateRequired)
    }

    func testMutationIsExclusiveAndOwnsCompletion() {
        var state = LocalAgentInstallationOperationState(
            installationState: .updateRequired
        )
        let mutation = UUID()

        XCTAssertEqual(state.beginMutation(.update, id: mutation), mutation)
        XCTAssertTrue(state.isApplyingChange)
        XCTAssertEqual(state.activeMutation, .update)
        XCTAssertNil(state.beginRefresh(id: UUID()))
        XCTAssertNil(state.beginMutation(.disable, id: UUID()))
        XCTAssertTrue(state.accept(.current, for: mutation))
        XCTAssertEqual(state.installationState, .current)
        XCTAssertFalse(state.isBusy)
    }

    func testInvalidationRejectsLateMutationResult() {
        var state = LocalAgentInstallationOperationState(
            installationState: .absent
        )
        let mutation = UUID()

        XCTAssertEqual(state.beginMutation(.enable, id: mutation), mutation)
        state.invalidate()

        XCTAssertFalse(state.accept(.current, for: mutation))
        XCTAssertEqual(state.installationState, .absent)
        XCTAssertFalse(state.isBusy)
    }

    func testConversationAccessReviewKeepsMutationExclusiveUntilExplicitApproval() {
        var state = LocalAgentInstallationOperationState(installationState: .updateRequired)
        let mutation = UUID()
        XCTAssertEqual(state.beginMutation(.update, id: mutation), mutation)
        XCTAssertTrue(state.requestConversationAccessApproval(for: mutation))
        XCTAssertTrue(state.awaitsConversationAccessApproval)
        XCTAssertNil(state.beginRefresh())
        XCTAssertNil(state.beginMutation(.disable))
        XCTAssertFalse(state.approveConversationAccess(for: UUID()))
        XCTAssertTrue(state.awaitsConversationAccessApproval)

        XCTAssertTrue(state.approveConversationAccess(for: mutation))
        XCTAssertFalse(state.approveConversationAccess(for: mutation))
        XCTAssertTrue(state.isApplyingChange)
        XCTAssertNil(state.beginRefresh())
        XCTAssertTrue(state.accept(.current, for: mutation))
        XCTAssertFalse(state.isBusy)
    }

    func testDeclinedAccessReviewPreservesConfigurationAndReleasesBothOwners() {
        var row = LocalAgentInstallationOperationState(installationState: .updateRequired)
        var surface = LocalAgentConnectionsOperationState()
        let rowID = UUID()
        let surfaceID = UUID()
        XCTAssertEqual(row.beginMutation(.update, id: rowID), rowID)
        XCTAssertEqual(surface.beginAgentMutation(source: "openclaw", operation: .update, id: surfaceID), surfaceID)
        XCTAssertTrue(row.requestConversationAccessApproval(for: rowID))
        XCTAssertNil(surface.beginDisconnectAll())

        XCTAssertTrue(row.accept(.updateRequired, for: rowID))
        XCTAssertTrue(surface.cancel(surfaceID))
        XCTAssertEqual(row.installationState, .updateRequired)
        XCTAssertFalse(row.awaitsConversationAccessApproval)
        XCTAssertFalse(row.approveConversationAccess(for: rowID))
        XCTAssertEqual(surface.completionGeneration, 0)
        XCTAssertNotNil(surface.beginDisconnectAll())
    }

    func testRefreshDisableAndInvalidatedOperationsCannotGrantConversationAccess() {
        var state = LocalAgentInstallationOperationState()
        let refresh = state.beginRefresh()!
        XCTAssertFalse(state.requestConversationAccessApproval(for: refresh))
        XCTAssertTrue(state.accept(.current, for: refresh))
        let disable = state.beginMutation(.disable)!
        XCTAssertFalse(state.requestConversationAccessApproval(for: disable))
        XCTAssertTrue(state.accept(.absent, for: disable))
        let enable = state.beginMutation(.enable)!
        XCTAssertTrue(state.requestConversationAccessApproval(for: enable))
        state.invalidate()
        XCTAssertFalse(state.awaitsConversationAccessApproval)
        XCTAssertFalse(state.approveConversationAccess(for: enable))
        XCTAssertFalse(state.requestConversationAccessApproval(for: enable))
    }

    func testMutationOutcomeDoesNotRequestAccessByDefault() {
        let outcome = LocalAgentConfigurationMutationOutcome(
            installationState: .updateRequired,
            succeeded: false
        )
        XCTAssertFalse(outcome.needsAccessApproval)
        XCTAssertFalse(outcome.nativePluginPolicyBlocked)
    }

    func testOpenClawAccessReviewHasEnglishAndChineseDisclosure() {
        let key = "OpenClaw requires conversation access for this observer, so its hooks can receive prompts and conversation history. Dev Island reads only run IDs, session metadata and the run trigger; it does not read or send conversation content. It sends activity only to this Mac. Cancel leaves your configuration unchanged."
        XCTAssertEqual(L10n.string(key, language: .english), key)
        let chinese = L10n.string(key, language: .simplifiedChinese)
        XCTAssertNotEqual(chinese, key)
        XCTAssertTrue(chinese.contains("提示词和对话历史"))
        XCTAssertTrue(chinese.contains("取消不会修改配置"))
    }

    func testOperationsDeclareExpectedStateAndProgressCopy() {
        XCTAssertEqual(LocalAgentConfigurationOperation.enable.expectedState, .current)
        XCTAssertEqual(LocalAgentConfigurationOperation.update.expectedState, .current)
        XCTAssertEqual(LocalAgentConfigurationOperation.disable.expectedState, .absent)
        XCTAssertEqual(LocalAgentConfigurationOperation.enable.progressLocalizationKey, "Enabling…")
        XCTAssertEqual(LocalAgentConfigurationOperation.update.progressLocalizationKey, "Updating…")
        XCTAssertEqual(LocalAgentConfigurationOperation.disable.progressLocalizationKey, "Disabling…")
    }

    func testNativeActivationIsExplicitAndCannotAcquireAnOpenClawGrant() {
        var state = LocalAgentInstallationOperationState(installationState: .awaitingActivation)
        let activation = state.beginMutation(.activateHermes)!
        XCTAssertNil(state.beginMutation(.enable))
        XCTAssertFalse(state.requestConversationAccessApproval(for: activation))
        XCTAssertEqual(LocalAgentConfigurationOperation.activateHermes.expectedState, .current)
        XCTAssertEqual(LocalAgentConfigurationOperation.activateHermes.progressLocalizationKey, "Activating plugin…")
        XCTAssertTrue(state.accept(.current, for: activation))
        XCTAssertFalse(state.isBusy)
        XCTAssertEqual(state.installationState, .current)
    }

    func testCancelledNativeActivationCannotOverwriteFreshInspection() {
        var state = LocalAgentInstallationOperationState(installationState: .awaitingActivation)
        let activation = state.beginMutation(.activateHermes)!
        state.invalidate()
        let inspection = state.beginRefresh()!
        XCTAssertFalse(state.accept(.current, for: activation))
        XCTAssertTrue(state.accept(.awaitingActivation, for: inspection))
        XCTAssertEqual(state.installationState, .awaitingActivation)
    }

    @MainActor
    func testConfigurationExecutorLeavesTheMainThread() async {
        XCTAssertTrue(Thread.isMainThread)

        let workerRanOnMainThread = await LocalAgentConfigurationExecutor.run(
            priority: .userInitiated
        ) {
            Thread.isMainThread
        }

        XCTAssertFalse(workerRanOnMainThread)
        XCTAssertTrue(Thread.isMainThread)
    }
}
