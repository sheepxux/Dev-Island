import XCTest
import IslandCore
@testable import IslandAppLib

final class LocalAgentInstallationPresentationTests: XCTestCase {
    func testMissingGatewayAuthenticationDoesNotPretendARequestWasSent() {
        XCTAssertFalse(OpenClawRestartPresentation.requestWasAccepted(.authenticationUnavailable))
        XCTAssertFalse(OpenClawRestartPresentation.waitsForActivity(.authenticationUnavailable))
        XCTAssertEqual(OpenClawRestartPresentation.messageKey(.authenticationUnavailable),
                       "Check Gateway authentication in OpenClaw before requesting a safe restart.")
    }

    func testSafeRestartUsesNoConfigurationWriteOrConsentAndDoesNotClaimActivity() {
        var actions: [String] = []
        let outcome = LocalAgentConfigurationWorker.perform(
            .restartOpenClaw, source: "openclaw", inspect: { .current },
            install: { _ in actions.append("install"); return false },
            uninstall: { actions.append("uninstall") },
            activateHermes: { actions.append("hermes"); return .commandSucceeded },
            restartOpenClaw: { actions.append("restart"); return .deferredUntilIdle })
        XCTAssertEqual(actions, ["restart"])
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.openClawRestartResult, .deferredUntilIdle)
        XCTAssertFalse(outcome.needsAccessApproval)
        XCTAssertTrue(OpenClawRestartPresentation.messageKey(.deferredUntilIdle).contains("Waiting for activity from the updated plugin"))
    }

    func testSafeRestartRequiresCurrentOpenClawInstallationAndNeverRunsForOtherAgent() {
        for (source, state) in [("openclaw", LocalAgentInstallationState.absent),
                                ("openclaw", .updateRequired), ("hermes", .current)] {
            var invoked = false
            let outcome = LocalAgentConfigurationWorker.perform(
                .restartOpenClaw, source: source, inspect: { state },
                install: { _ in XCTFail("must not install"); return false },
                uninstall: { XCTFail("must not uninstall") },
                activateHermes: { XCTFail("must not activate"); return .commandSucceeded },
                restartOpenClaw: { invoked = true; return .requestAccepted })
            XCTAssertFalse(invoked)
            XCTAssertFalse(outcome.succeeded)
            XCTAssertEqual(outcome.openClawRestartResult, .installationUnavailable)
        }
    }

    func testUnknownRestartResultCannotClaimSuccessOrOfferAutomaticRetry() {
        for result in [OpenClawGatewayRestartResult.timedOut, .outputLimitExceeded, .commandFailed] {
            XCTAssertFalse(OpenClawRestartPresentation.requestWasAccepted(result))
            XCTAssertTrue(OpenClawRestartPresentation.waitsForActivity(result))
            XCTAssertTrue(OpenClawRestartPresentation.messageKey(result).contains("could not be confirmed"))
        }
    }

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

    func testIncompatibleOpenClawRuntimeKeepsExistingConnectionWithoutRequestingAccessOrRestart() {
        let outcome = LocalAgentConfigurationWorker.perform(
            .update, source: "openclaw", inspect: { .updateRequired },
            install: { _ in throw LocalHooksInstaller.OpenClawAccessError.runtimeUpdateRequired },
            uninstall: { XCTFail("Must keep the existing connection") },
            activateHermes: { XCTFail("Must not activate another vendor"); return .commandFailed },
            restartOpenClaw: { XCTFail("Must not restart the runtime"); return .installationUnavailable })
        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(outcome.openClawRuntimeUpdateRequired)
        XCTAssertFalse(outcome.configurationWriteFailed)
        XCTAssertFalse(outcome.needsAccessApproval)
        XCTAssertEqual(outcome.installationState, .updateRequired)
        let key = "This connection requires OpenClaw 2026.9.8. Your existing connection has been kept."
        XCTAssertEqual(L10n.string(key, language: .english), key)
        XCTAssertTrue(L10n.string(key, language: .simplifiedChinese).contains("已保留"))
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

    func testHermesConnectPreparesThenEnablesInOneOperation() {
        let fixture = MutationFixture()
        let outcome = fixture.perform(.enable)

        XCTAssertEqual(fixture.actions, ["install", "activate"])
        XCTAssertEqual(outcome.installationState, .current)
        XCTAssertTrue(outcome.succeeded)
        XCTAssertTrue(outcome.attemptedHermesActivation)
        XCTAssertFalse(outcome.hermesActivationFailed)
        XCTAssertFalse(outcome.configurationWriteFailed)
        XCTAssertFalse(outcome.hermesMayNeedRestart)
    }

    func testFailedHermesPreparationNeverStartsVendorActivation() {
        let fixture = MutationFixture()
        fixture.installError = MutationFixture.Failure.install
        let outcome = fixture.perform(.enable)

        XCTAssertEqual(fixture.actions, ["install"])
        XCTAssertFalse(outcome.succeeded)
        XCTAssertFalse(outcome.attemptedHermesActivation)
        XCTAssertFalse(outcome.hermesActivationFailed)
        XCTAssertTrue(outcome.configurationWriteFailed)
    }

    func testChangedPreparedFilesNeverStartVendorActivation() {
        let fixture = MutationFixture()
        fixture.preparedState = .updateRequired
        let outcome = fixture.perform(.update)

        XCTAssertEqual(fixture.actions, ["install"])
        XCTAssertFalse(outcome.succeeded)
        XCTAssertFalse(outcome.attemptedHermesActivation)
        XCTAssertTrue(outcome.hermesActivationFailed)
    }

    func testActivationFailuresDoNotTurnEnabledConfigIntoSuccessOrClearFreshReceipts() {
        let failures: [HermesPluginActivationResult] = [
            .timedOut, .outputLimitExceeded, .commandFailed,
            .executableUnavailable, .additionalConsentRequired,
        ]
        for result in failures {
            let fixture = MutationFixture()
            fixture.activationResult = result
            let outcome = fixture.perform(.enable)

            XCTAssertEqual(outcome.installationState, .current, "\(result)")
            XCTAssertFalse(outcome.succeeded, "\(result)")
            XCTAssertTrue(outcome.attemptedHermesActivation, "\(result)")
            XCTAssertTrue(outcome.hermesActivationFailed, "\(result)")
            XCTAssertFalse(outcome.configurationWriteFailed, "\(result)")
        }
    }

    func testSuccessfulEnableRequiresFreshEnabledReadback() {
        let fixture = MutationFixture()
        fixture.activatedState = .awaitingActivation
        let outcome = fixture.perform(.enable)

        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(outcome.hermesActivationFailed)
        XCTAssertTrue(outcome.attemptedHermesActivation)
        XCTAssertFalse(outcome.configurationWriteFailed)
    }

    func testPreparedHermesActivationRetriesWithoutReinstalling() {
        let fixture = MutationFixture()
        fixture.state = .awaitingActivation
        let outcome = fixture.perform(.activateHermes)

        XCTAssertEqual(fixture.actions, ["activate"])
        XCTAssertTrue(outcome.succeeded)
        XCTAssertFalse(outcome.hermesMayNeedRestart)
    }

    func testEnabledHermesRuntimeUpdateMayNeedRestart() {
        let fixture = MutationFixture()
        fixture.preparedState = .current
        let outcome = fixture.perform(.update)

        XCTAssertEqual(fixture.actions, ["install", "activate"])
        XCTAssertTrue(outcome.succeeded)
        XCTAssertTrue(outcome.hermesMayNeedRestart)
    }

    func testNoOpOrConfigOnlyHermesUpdateDoesNotRequestRestart() {
        let fixture = MutationFixture()
        fixture.preparedState = .current
        fixture.runtimeFilesChanged = false
        let outcome = fixture.perform(.update)

        XCTAssertTrue(outcome.succeeded)
        XCTAssertFalse(outcome.hermesMayNeedRestart)
    }

    func testOtherConnectorsNeverInvokeHermesActivation() {
        for descriptor in LocalAgentRegistry.all where descriptor.source != "hermes" {
            let fixture = MutationFixture()
            fixture.preparedState = .current
            let outcome = fixture.perform(.enable, source: descriptor.source)

            XCTAssertEqual(fixture.actions, ["install"], descriptor.source)
            XCTAssertTrue(outcome.succeeded, descriptor.source)
            XCTAssertFalse(outcome.attemptedHermesActivation, descriptor.source)
            XCTAssertFalse(outcome.hermesMayNeedRestart, descriptor.source)
        }
    }

    func testHermesDisconnectNeverInvokesActivation() {
        let fixture = MutationFixture()
        let outcome = fixture.perform(.disable)

        XCTAssertEqual(fixture.actions, ["uninstall"])
        XCTAssertTrue(outcome.succeeded)
        XCTAssertFalse(outcome.attemptedHermesActivation)
    }

    func testCodexConnectRequestsAuthorizationOnlyForUntrustedHooks() {
        let fixture = MutationFixture()
        fixture.preparedState = .current
        fixture.codexHooksAreAuthorized = false
        XCTAssertTrue(fixture.perform(.enable, source: "codex").needsCodexAuthorization)
        XCTAssertEqual(fixture.codexVerifications, 1)

        fixture.codexHooksAreAuthorized = true
        XCTAssertFalse(fixture.perform(.update, source: "codex").needsCodexAuthorization)
        XCTAssertEqual(fixture.codexVerifications, 2)
        XCTAssertEqual(fixture.actions, ["install", "install"])
    }

    func testFailedOrRemovedCodexConnectionDoesNotProbeAuthorization() {
        let fixture = MutationFixture()
        fixture.installError = MutationFixture.Failure.install
        XCTAssertFalse(fixture.perform(.enable, source: "codex").needsCodexAuthorization)
        XCTAssertFalse(fixture.perform(.disable, source: "codex").needsCodexAuthorization)
        XCTAssertEqual(fixture.codexVerifications, 0)
    }

    func testOpenClawApprovalRemainsExplicitAndIsNotAFileFailure() {
        let fixture = MutationFixture()
        fixture.installError = LocalHooksInstaller.OpenClawAccessError.conversationAccessApprovalRequired
        let outcome = fixture.perform(.enable, source: "openclaw")

        XCTAssertTrue(outcome.needsAccessApproval)
        XCTAssertFalse(outcome.succeeded)
        XCTAssertFalse(outcome.configurationWriteFailed)
        XCTAssertFalse(outcome.attemptedHermesActivation)
        XCTAssertEqual(fixture.accessGrants, [false])
        fixture.installError = nil
        fixture.preparedState = .current
        XCTAssertTrue(fixture.perform(.enable, source: "openclaw", allowAccess: true).succeeded)
        XCTAssertEqual(fixture.accessGrants, [false, true])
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

private final class MutationFixture {
    enum Failure: Error { case install }

    var state: LocalAgentInstallationState = .absent
    var preparedState: LocalAgentInstallationState = .awaitingActivation
    var activatedState: LocalAgentInstallationState = .current
    var activationResult: HermesPluginActivationResult = .commandSucceeded
    var runtimeFilesChanged = true
    var installError: Error?
    var codexHooksAreAuthorized = true
    var codexVerifications = 0
    var actions: [String] = []
    var accessGrants: [Bool] = []

    func perform(
        _ operation: LocalAgentConfigurationOperation,
        source: String = "hermes",
        allowAccess: Bool = false
    ) -> LocalAgentConfigurationMutationOutcome {
        LocalAgentConfigurationWorker.perform(
            operation, source: source, allowOpenClawConversationAccess: allowAccess,
            inspect: { self.state },
            install: { allowAccess in
                self.actions.append("install")
                self.accessGrants.append(allowAccess)
                if let error = self.installError { throw error }
                self.state = self.preparedState
                return self.runtimeFilesChanged
            },
            uninstall: {
                self.actions.append("uninstall")
                self.state = .absent
            },
            activateHermes: {
                self.actions.append("activate")
                self.state = self.activatedState
                return self.activationResult
            },
            codexHooksAreAuthorized: {
                self.codexVerifications += 1
                return self.codexHooksAreAuthorized
            }
        )
    }
}
