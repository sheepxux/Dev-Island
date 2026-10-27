import XCTest
import IslandCore
@testable import IslandAppLib

final class LocalAgentConnectionRowsPresentationTests: XCTestCase {
    func testNativeCodexReadinessDoesNotRequireOrGrantHookAuthorization() {
        for state in [LocalAgentHookConnectionState.disconnected, .configured, .connected] {
            XCTAssertEqual(LocalAgentRowPresentation.group(for: state, desktopQuestionsReady: true), .connected)
            XCTAssertEqual(LocalAgentRowPresentation.action(for: state, descriptor: .codex,
                desktopQuestionsReady: true), .expand)
        }
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .updateRequired, desktopQuestionsReady: true), .needsAttention)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .updateRequired, descriptor: .codex,
            desktopQuestionsReady: true), .update)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .configured, descriptor: .codex,
            desktopQuestionsReady: false), .authorize)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .disconnected, descriptor: .hermes,
            desktopQuestionsReady: true), .connect)
        let states: [String: LocalAgentHookConnectionState] = ["codex": .disconnected, "hermes": .disconnected]
        let grouped = LocalAgentRowPresentation.grouped([.codex, .hermes], states: states,
            desktopQuestionsReady: true)
        XCTAssertEqual(grouped.map(\.group), [.connected, .notConnected])
        XCTAssertEqual(grouped.first?.descriptors.map(\.source), ["codex"])
        XCTAssertEqual(states["codex"], .disconnected, "Desktop readiness never writes Hook state")
    }

    func testCoreDirectoryKeepsActiveAndExplicitlyOpenedToolsVisible() {
        let all = LocalAgentRegistry.all
        let ordered = LocalAgentDirectoryPresentation.ordered(all)
        XCTAssertEqual(Array(ordered.prefix(4).map(\.source)), ["claude-code", "codex", "hermes", "openclaw"])
        XCTAssertEqual(Set(ordered.map(\.source)), Set(all.map(\.source)))
        let other = ordered.filter { !LocalAgentDirectoryPresentation.coreSources.contains($0.source) }
        let sections = LocalAgentDirectoryPresentation.connectedSections(all,
            activeSources: [other[0].source], expandedSource: other[1].source)
        XCTAssertEqual(sections.primary.count, 6)
        XCTAssertTrue(sections.primary.contains { $0.source == other[0].source })
        XCTAssertTrue(sections.primary.contains { $0.source == other[1].source })
        XCTAssertEqual(sections.other.map(\.source), Array(other.dropFirst(2).map(\.source)))
        XCTAssertEqual(sections.primary.count + sections.other.count, all.count)
    }

    func testDirectoryDoesNotHideEverythingWhenOnlyOtherToolsAreConnected() {
        let other = LocalAgentRegistry.all.filter { !LocalAgentDirectoryPresentation.coreSources.contains($0.source) }
        let sections = LocalAgentDirectoryPresentation.connectedSections(other,
            activeSources: [], expandedSource: nil)
        XCTAssertEqual(sections.primary.map(\.source), other.map(\.source))
        XCTAssertTrue(sections.other.isEmpty)
    }

    func testEveryDiagnosticStateLandsInExactlyOneGroupWithOneAction() {
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .connected), .connected)
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .configured), .needsAttention)
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .updateRequired), .needsAttention)
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .disconnected), .notConnected)
        XCTAssertNil(LocalAgentRowPresentation.group(for: nil), "unknown rows do not jump between groups")

        XCTAssertEqual(LocalAgentRowPresentation.action(for: .connected, descriptor: .codex), .expand)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .configured, descriptor: .codex), .authorize)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .updateRequired, descriptor: .codex), .update)
        XCTAssertEqual(LocalAgentRowPresentation.action(for: .disconnected, descriptor: .codex), .connect)
    }

    func testGroupsKeepRegistryOrderInsideAndReadingOrderBetween() {
        let all = LocalAgentRegistry.all
        var states: [String: LocalAgentHookConnectionState] = Dictionary(
            uniqueKeysWithValues: all.enumerated().map { index, descriptor in
                let state: LocalAgentHookConnectionState
                switch index % 4 {
                case 0: state = .disconnected
                case 1: state = .connected
                case 2: state = .updateRequired
                default: state = .configured
                }
                return (descriptor.source, state)
            }
        )
        states["claude-code"] = .connected
        states["codex"] = .configured
        states["cursor"] = .disconnected
        let grouped = LocalAgentRowPresentation.grouped(all, states: states)

        XCTAssertEqual(grouped.map(\.group), [.needsAttention, .connected, .notConnected])
        for entry in grouped {
            let sources = entry.descriptors.map(\.source)
            let registryOrder = all.map(\.source).filter(sources.contains)
            XCTAssertEqual(sources, registryOrder, "\(String(describing: entry.group))")
        }
        XCTAssertEqual(grouped.flatMap(\.descriptors).count, all.count, "no row is lost or duplicated")
    }

    func testIncompleteSnapshotKeepsRegistryOrderWhileAllRowsLoad() {
        let all = LocalAgentRegistry.all
        let grouped = LocalAgentRowPresentation.grouped(all, states: [all[0].source: .connected])
        XCTAssertEqual(grouped.count, 1)
        XCTAssertNil(grouped[0].group)
        XCTAssertEqual(grouped[0].descriptors.map(\.source), all.map(\.source))
    }

    func testEnabledObserversWaitingForActivityJoinAddedGroupWithoutClaimingActivity() {
        let descriptors: [LocalAgentDescriptor] = [.claudeCode, .hermes, .codex, .openClaw]
        let states: [String: LocalAgentHookConnectionState] = [
            "claude-code": .connected, "hermes": .configured,
            "codex": .configured, "openclaw": .configured
        ]
        let awaitingActivitySources = Set(descriptors.compactMap { descriptor in
            LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: descriptor.source, installationState: .current,
                openClawRestartResult: .deferredUntilIdle
            ) ? descriptor.source : nil
        })
        let grouped = LocalAgentRowPresentation.grouped(
            descriptors, states: states, awaitingActivitySources: awaitingActivitySources
        )

        XCTAssertEqual(awaitingActivitySources, ["hermes", "openclaw"])
        XCTAssertEqual(grouped.map(\.group), [.needsAttention, .connected])
        XCTAssertEqual(grouped[0].descriptors.map(\.source), ["codex"])
        XCTAssertEqual(grouped[1].descriptors.map(\.source), ["claude-code", "hermes", "openclaw"])
        XCTAssertEqual(grouped.flatMap(\.descriptors).count, descriptors.count)
        XCTAssertEqual(LocalAgentRowPresentation.summary(
            descriptors: descriptors, states: states, language: .english,
            awaitingActivitySources: awaitingActivitySources
        ), "3 set up · 1 need action")
        XCTAssertEqual(states["hermes"], .configured)
        XCTAssertEqual(states["openclaw"], .configured)
        XCTAssertEqual(LocalAgentRowPresentation.statusLine(
            state: states["hermes"], descriptor: .hermes, language: .english,
            hermesPluginEnabled: true
        ), "Waiting for activity")
    }

    func testHermesActivationAndRecoveryStillNeedAttention() {
        for installationState: LocalAgentInstallationState in [.checking, .absent, .awaitingActivation, .updateRequired] {
            let waiting = LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: "hermes", installationState: installationState
            )
            XCTAssertFalse(waiting)
            XCTAssertEqual(LocalAgentRowPresentation.group(for: .configured, awaitingActivity: waiting), .needsAttention)
        }
        for feedback in [LocalAgentConnectionFeedback(error: "Activation failed"),
                         LocalAgentConnectionFeedback(hermesMayNeedRestart: true)] {
            XCTAssertFalse(LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: "hermes", installationState: .current, feedback: feedback
            ))
        }
        // A stale accepted request must not hide an updated or removed connection.
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .updateRequired, awaitingActivity: true), .needsAttention)
        XCTAssertEqual(LocalAgentRowPresentation.group(for: .disconnected, awaitingActivity: true), .notConnected)
        XCTAssertNil(LocalAgentRowPresentation.group(for: nil, awaitingActivity: true))
    }

    func testOnlyAcceptedGatewayRequestsRemoveRepeatedActivationInstructions() {
        for result: OpenClawGatewayRestartResult in [.requestAccepted, .deferredUntilIdle, .alreadyPending] {
            XCTAssertTrue(LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: "openclaw", installationState: .current, openClawRestartResult: result
            ))
            for language in [DevIslandLanguage.english, .simplifiedChinese] {
                XCTAssertNil(LocalAgentRowPresentation.activationGuidance(
                    for: .openClaw, state: .configured, language: language,
                    openClawRestartResult: result
                ))
            }
            XCTAssertFalse(LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: "openclaw", installationState: .current,
                feedback: .init(error: "Connection needs repair"), openClawRestartResult: result
            ))
        }
        for result: OpenClawGatewayRestartResult? in [nil, .timedOut, .outputLimitExceeded, .commandFailed,
                                                     .installationUnavailable, .executableUnavailable,
                                                     .unsupportedVersion, .authenticationUnavailable] {
            let waiting = LocalAgentRowPresentation.awaitsActivityWithoutAction(
                source: "openclaw", installationState: .current, openClawRestartResult: result
            )
            XCTAssertFalse(waiting)
            XCTAssertEqual(LocalAgentRowPresentation.group(for: .configured, awaitingActivity: waiting), .needsAttention)
            XCTAssertNotNil(LocalAgentRowPresentation.activationGuidance(
                for: .openClaw, state: .configured, language: .english,
                openClawRestartResult: result
            ))
        }
    }

    func testStatusLinesDescribeInstalledCapabilityWithoutLeakingTrustInternals() {
        let codex = LocalAgentDescriptor.codex
        let claude = LocalAgentDescriptor.claudeCode
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for state in [LocalAgentHookConnectionState.connected, .configured, .updateRequired, .disconnected] {
                let line = LocalAgentRowPresentation.statusLine(state: state, descriptor: codex, language: language)
                XCTAssertFalse(line.isEmpty)
                XCTAssertFalse(line.lowercased().contains("hash"), line)
                XCTAssertFalse(line.contains("trusted_hash"), line)
            }
        }
        let english = LocalAgentRowPresentation.statusLine(state: .connected, descriptor: claude, language: .english)
        let chinese = LocalAgentRowPresentation.statusLine(state: .connected, descriptor: claude, language: .simplifiedChinese)
        XCTAssertNotEqual(english, chinese)
        XCTAssertEqual(english, "Waiting for activity")
        XCTAssertEqual(
            LocalAgentRowPresentation.statusLine(state: nil, descriptor: claude, language: .english),
            "Checking…"
        )
    }

    func testSessionOnlyConnectorDoesNotPromiseApprovalSupportDuringSetup() {
        let cursor = LocalAgentRegistry.all.first { $0.source == "cursor" }!
        for state in [LocalAgentHookConnectionState.disconnected, .updateRequired, .connected] {
            let copy = LocalAgentRowPresentation.statusLine(state: state, descriptor: cursor, language: .english)
            XCTAssertFalse(copy.lowercased().contains("approval"), copy)
        }
    }

    func testPreviewAgentsStayVisibleWithoutChangingTheirReleaseStage() {
        let descriptors: [LocalAgentDescriptor] = [.hermes, .codex, .openClaw]
        let grouped = LocalAgentRowPresentation.grouped(descriptors, states: [
            "hermes": .connected, "codex": .disconnected, "openclaw": .configured
        ])
        XCTAssertEqual(grouped.first?.descriptors.map(\.source), ["openclaw"])
        XCTAssertEqual(grouped[1].descriptors.map(\.source), ["hermes"])
        XCTAssertEqual(grouped.last?.descriptors.map(\.source), ["codex"])
        XCTAssertEqual(grouped[1].descriptors.first?.releaseStage, .preview)
    }

    func testPreparedHermesOffersActivationWithoutOpeningDetails() {
        XCTAssertEqual(LocalAgentRowPresentation.action(
            for: .configured, descriptor: .hermes, hermesPluginEnabled: false
        ), .activate)
        XCTAssertEqual(LocalAgentRowPresentation.action(
            for: .configured, descriptor: .hermes, hermesPluginEnabled: true
        ), .expand)
        XCTAssertEqual(LocalAgentRowPresentation.action(
            for: .disconnected, descriptor: .hermes, hermesPluginEnabled: false
        ), .connect)
    }

    func testConfigurationAndHistoricalTaskPresenceCannotClaimActivity() {
        XCTAssertEqual(LocalAgentRowPresentation.statusLine(
            state: .connected, descriptor: .claudeCode, language: .english
        ), "Waiting for activity")
        XCTAssertEqual(LocalAgentRowPresentation.statusLine(
            state: .connected, descriptor: .claudeCode, language: .english, hasReceivedActivity: true
        ), "Activity received")
        XCTAssertEqual(LocalAgentRowPresentation.statusLine(
            state: .configured, descriptor: .hermes, language: .english,
            hermesPluginEnabled: false, hasReceivedActivity: true
        ), "Connect to enable the Hermes plugin.")
    }

    func testVendorSetupNeverOpensCodexAuthorizationForOtherAgents() throws {
        for source in ["hermes", "openclaw"] {
            let descriptor = try XCTUnwrap(LocalAgentRegistry.descriptor(for: source))
            XCTAssertEqual(LocalAgentRowPresentation.action(for: .configured, descriptor: descriptor),
                           source == "openclaw" ? .restartGateway : .expand)
            XCTAssertEqual(LocalAgentRowPresentation.action(for: .connected, descriptor: descriptor), .expand)
            for language in [DevIslandLanguage.english, .simplifiedChinese] {
                let guidance = try XCTUnwrap(LocalAgentRowPresentation.activationGuidance(
                    for: descriptor, state: .configured, language: language
                ))
                XCTAssertFalse(guidance.contains("Codex"))
                XCTAssertFalse(guidance.isEmpty)
            }
        }
        XCTAssertNil(LocalAgentRowPresentation.activationGuidance(for: .codex, state: .configured, language: .english))
    }

    func testOpenClawLegacyActivityDoesNotConfirmUpdatedPlugin() throws {
        let descriptor = try XCTUnwrap(LocalAgentRegistry.descriptor(for: "openclaw"))
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let awaiting = LocalAgentRowPresentation.statusLine(
                state: .configured, descriptor: descriptor, language: language,
                hasReceivedActivity: true, hasReceivedCurrentOpenClawPluginActivity: false)
            XCTAssertEqual(awaiting, language == .english
                ? "Activity received. The updated plugin has not been confirmed."
                : "已收到活动，尚未确认更新后的插件。")
            let cachedConnected = LocalAgentRowPresentation.statusLine(
                state: .connected, descriptor: descriptor, language: language,
                hasReceivedActivity: true, hasReceivedCurrentOpenClawPluginActivity: false)
            XCTAssertEqual(cachedConnected, language == .english
                ? "Waiting for activity from the updated plugin" : "等待更新后的插件活动")
        }
    }

    func testOpenClawCurrentPluginReceiptCannotOverrideInstallationState() throws {
        let descriptor = try XCTUnwrap(LocalAgentRegistry.descriptor(for: "openclaw"))
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let received = LocalAgentRowPresentation.statusLine(
                state: .connected, descriptor: descriptor, language: language,
                hasReceivedActivity: true, hasReceivedCurrentOpenClawPluginActivity: true)
            XCTAssertEqual(received, language == .english
                ? "Activity received from the current plugin" : "已收到当前插件活动")
            let changedFiles = LocalAgentRowPresentation.statusLine(
                state: .updateRequired, descriptor: descriptor, language: language,
                hasReceivedActivity: true, hasReceivedCurrentOpenClawPluginActivity: true)
            XCTAssertEqual(changedFiles, language == .english ? "Connection needs an update" : "连接需要更新")
        }
    }

    func testHermesReceiptReplacesSetupPromptWithoutClaimingStableSupport() {
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let awaiting = LocalAgentRowPresentation.statusLine(state: .configured, descriptor: .hermes, language: language)
            let received = LocalAgentRowPresentation.statusLine(state: .connected, descriptor: .hermes, language: language)
            XCTAssertNotEqual(awaiting, received)
            XCTAssertEqual(received, language == .english ? "Activity received" : "已收到活动")
            XCTAssertEqual(awaiting, language == .english
                           ? "Connect to enable the Hermes plugin." : "连接时会自动启用 Hermes 插件。")
            for state: LocalAgentHookConnectionState? in [nil, .connected, .disconnected, .updateRequired] {
                XCTAssertNil(LocalAgentRowPresentation.activationGuidance(for: .hermes, state: state, language: language))
            }
            XCTAssertNotNil(LocalAgentRowPresentation.activationGuidance(for: .hermes, state: .configured, language: language))
        }
    }

    func testHermesEnabledStateStillRequiresARealReceipt() throws {
        XCTAssertEqual(LocalAgentRowPresentation.statusLine(
            state: .configured, descriptor: .hermes, language: .english, hermesPluginEnabled: true
        ), "Waiting for activity")
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let ready = try XCTUnwrap(LocalAgentRowPresentation.activationGuidance(
                for: .hermes, state: .configured, language: language
            ))
            let enabled = try XCTUnwrap(LocalAgentRowPresentation.activationGuidance(
                for: .hermes, state: .configured, language: language, hermesPluginEnabled: true
            ))
            XCTAssertNotEqual(ready, enabled)
            XCTAssertFalse(ready.contains("--cli"))
            XCTAssertTrue(ready.contains(language == .english ? "runs inside Hermes" : "Hermes 进程内运行"))
        }
    }

    func testUnobservedOpenClawPluginDoesNotClaimThatLoadingRequiresARestart() throws {
        let descriptor = try XCTUnwrap(LocalAgentRegistry.descriptor(for: "openclaw"))
        XCTAssertEqual(
            LocalAgentRowPresentation.statusLine(state: .configured, descriptor: descriptor, language: .english),
            "Current plugin activity has not been confirmed."
        )
        XCTAssertEqual(
            LocalAgentRowPresentation.statusLine(state: .configured, descriptor: descriptor, language: .simplifiedChinese),
            "尚未确认当前插件活动。"
        )
        XCTAssertNotEqual(
            LocalAgentRowPresentation.statusLine(state: .configured, descriptor: descriptor, language: .english),
            LocalAgentRowPresentation.statusLine(state: .connected, descriptor: descriptor, language: .english)
        )
        XCTAssertEqual(LocalAgentRowPresentation.activationGuidance(for: descriptor, state: .configured, language: .english),
            "Activity from the current plugin has not been confirmed. Use OpenClaw normally to verify it. If activity does not appear, finish your work, then safely restart the Gateway. In-island approvals are optional below.")
        XCTAssertEqual(LocalAgentRowPresentation.activationGuidance(for: descriptor, state: .configured, language: .simplifiedChinese),
            "尚未确认当前插件活动，正常使用 OpenClaw 后会自动确认。若仍未显示活动，请在工作结束后安全重启 Gateway。可在下方单独开启岛内审批。")
    }

    func testPendingGatewayRestartDoesNotOfferDuplicatePrimaryRestart() {
        for result in [OpenClawGatewayRestartResult.requestAccepted, .deferredUntilIdle, .alreadyPending,
                       .timedOut, .outputLimitExceeded, .commandFailed] {
            XCTAssertEqual(LocalAgentRowPresentation.action(
                for: .configured, descriptor: .openClaw,
                openClawRestartPending: OpenClawRestartPresentation.waitsForActivity(result)), .expand)
        }
        XCTAssertEqual(LocalAgentRowPresentation.action(
            for: .configured, descriptor: .openClaw, openClawRestartPending: false), .restartGateway)
    }

    func testSummaryListsOnlyNonZeroCountsInReadingOrder() {
        XCTAssertEqual(
            LocalAgentRowPresentation.summary(connected: 4, needsAttention: 1, notConnected: 3, language: .english),
            "4 set up · 1 need action · 3 not connected"
        )
        XCTAssertEqual(
            LocalAgentRowPresentation.summary(connected: 0, needsAttention: 0, notConnected: 2, language: .english),
            "2 not connected"
        )
        XCTAssertEqual(
            LocalAgentRowPresentation.summary(connected: 4, needsAttention: 1, notConnected: 3, language: .simplifiedChinese),
            "4 个已配置 · 1 个需要处理 · 3 个未连接"
        )
        XCTAssertEqual(
            LocalAgentRowPresentation.summary(connected: 0, needsAttention: 0, notConnected: 0, language: .english),
            "Checking local Agents…"
        )
    }

    func testConfigurationCountIncludesPreviewWithoutClaimingStableSupport() {
        let descriptors = LocalAgentRegistry.all
        let states = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.source, LocalAgentHookConnectionState.connected) })
        XCTAssertEqual(LocalAgentRowPresentation.summary(
            descriptors: descriptors, states: states, language: .english
        ), "10 set up")
        let groups = LocalAgentRowPresentation.grouped(descriptors, states: states)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.descriptors.count, 10)
        XCTAssertEqual(groups.first?.descriptors.filter { $0.releaseStage == .preview }.count, 7)
    }

    func testSnapshotSummaryFoldsConfiguredAndUpdateRequiredIntoAttention() {
        let snapshot = LocalAgentHookHealthSnapshot(agents: [
            .init(source: "a", displayName: "A", state: .connected),
            .init(source: "b", displayName: "B", state: .configured),
            .init(source: "c", displayName: "C", state: .updateRequired),
            .init(source: "d", displayName: "D", state: .disconnected),
        ])
        XCTAssertEqual(
            LocalAgentRowPresentation.summary(snapshot, language: .english),
            "1 set up · 2 need action · 1 not connected"
        )
    }
}
