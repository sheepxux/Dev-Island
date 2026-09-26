import XCTest
import IslandCore
@testable import IslandAppLib

final class LocalAgentConnectionRowsPresentationTests: XCTestCase {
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
            XCTAssertEqual(LocalAgentRowPresentation.action(for: .configured, descriptor: descriptor), .expand)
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

    func testPreviewSetupExplainsTheRemainingVendorStep() throws {
        let descriptor = try XCTUnwrap(LocalAgentRegistry.descriptor(for: "openclaw"))
        XCTAssertEqual(
            LocalAgentRowPresentation.statusLine(state: .configured, descriptor: descriptor, language: .english),
            "Restart Gateway to finish connecting"
        )
        XCTAssertEqual(
            LocalAgentRowPresentation.statusLine(state: .configured, descriptor: descriptor, language: .simplifiedChinese),
            "重启 Gateway 后完成连接"
        )
        XCTAssertNotEqual(
            LocalAgentRowPresentation.statusLine(state: .configured, descriptor: descriptor, language: .english),
            LocalAgentRowPresentation.statusLine(state: .connected, descriptor: descriptor, language: .english)
        )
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
