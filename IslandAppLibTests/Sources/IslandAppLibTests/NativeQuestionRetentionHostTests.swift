import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Hidden hosts exercise NotchPanelView's actual Observation/lifetime bridge.
/// Snapshots are synthetic; no transport, vendor session or answer is involved.
@MainActor
final class NativeQuestionRetentionHostTests: XCTestCase {
    func testVisibleListTransfersRetentionToReceiptUntilPanelFinishesHiding() async throws {
        let model = Model()
        let host = Host(model)
        defer { host.close() }
        try await host.settle()
        XCTAssertEqual(model.questions.entry(id: Model.oldGroup.id)?.currentState, .editing)
        XCTAssertFalse(model.suppressesCollapse)
        XCTAssertTrue(model.holdsForPendingRequest,
                      "A question waits: the real panel holds itself open, on a signal of its own")

        model.confirmOldQuestionAndBeginNextTurn()
        try await host.settle()

        XCTAssertEqual(model.questions.entry(id: Model.oldGroup.id)?.currentState, .answered,
                       "The mounted list must retain the old entry across its receipt transition")
        XCTAssertEqual(model.questions.entry(id: Model.oldGroup.id)?.availability, .turnEnded)
        XCTAssertTrue(model.suppressesCollapse,
                      "With no sends or other receipts, this proves the real panel created its native answer receipt")
        XCTAssertNotNil(model.questions.entry(id: Model.newGroup.id))

        XCTAssertTrue(model.holdsForPendingRequest, "the next turn's question waits now")

        model.isLive = false
        try await host.settle()

        XCTAssertFalse(model.isPanelHidden)
        XCTAssertFalse(model.suppressesCollapse)
        XCTAssertFalse(model.holdsForPendingRequest, "a panel that is no longer live holds nothing")
        XCTAssertNotNil(model.questions.entry(id: Model.oldGroup.id),
                        "A fading receipt still owns retention although its live timer has stopped")

        model.isPanelHidden = true
        try await host.settle()

        XCTAssertNil(model.questions.entry(id: Model.oldGroup.id),
                     "Once truly hidden, the panel must release its answered historical entry")
        XCTAssertEqual(model.questions.entries.map(\.id), [Model.newGroup.id])
    }

    func testSelectedTerminalQuestionSurvivesTurnChangeUntilPanelUnmounts() async throws {
        let model = Model(selectedTerminalQuestion: true)
        let host = Host(model)
        defer { host.close() }
        try await host.settle()
        XCTAssertEqual(model.questions.entry(id: Model.oldGroup.id)?.currentState, .answered)
        XCTAssertFalse(model.suppressesCollapse,
                       "An already-terminal selection must not invent a fresh answer receipt")
        XCTAssertFalse(model.holdsForPendingRequest, "an answered question no longer waits")

        model.confirmOldQuestionAndBeginNextTurn()
        try await host.settle()

        XCTAssertEqual(model.questions.entry(id: Model.oldGroup.id)?.availability, .turnEnded)
        XCTAssertFalse(model.suppressesCollapse,
                       "Selection alone, rather than a receipt or draft, owns this retained entry")
        model.isMounted = false
        try await host.settle()

        XCTAssertNil(model.questions.entry(id: Model.oldGroup.id),
                     "The real panel's onDisappear must release its presentation owner")
        XCTAssertEqual(model.questions.entries.map(\.id), [Model.newGroup.id])
    }

    @MainActor
    private final class Model: ObservableObject {
        static let oldGroup = group(id: "old-group", turn: "old-turn")
        static let newGroup = group(id: "new-group", turn: "new-turn")
        let questions = CodexQuestionCoordinator()
        let coordinator = IslandCoordinator()
        let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "retention-host")
        let initialSelection: String?
        @Published var isLive = true
        @Published var isPanelHidden = false
        @Published var isMounted = true
        var suppressesCollapse = false
        var holdsForPendingRequest = false

        init(selectedTerminalQuestion: Bool = false) {
            initialSelection = selectedTerminalQuestion ? Self.oldGroup.id : nil
            coordinator.expand()
            questions.setCapabilities(blocking: true, asynchronous: true)
            questions.apply(snapshot: snapshot(revision: 1, groups: [Self.oldGroup],
                currentTurn: Self.oldGroup.turnID, answered: false))
            if selectedTerminalQuestion {
                questions.apply(snapshot: snapshot(revision: 2, groups: [Self.oldGroup],
                    currentTurn: Self.oldGroup.turnID, answered: true))
            }
        }

        func confirmOldQuestionAndBeginNextTurn() {
            questions.apply(snapshot: snapshot(revision: 3, groups: [Self.newGroup],
                currentTurn: Self.newGroup.turnID, answered: true))
        }

        private func snapshot(revision: Int, groups: [CodexNativeQuestionGroup],
                              currentTurn: String, answered: Bool) -> CodexQuestionSnapshot {
            .init(hostID: "local", conversationID: "retention-thread", revision: revision,
                  binding: binding, groups: groups,
                  answeredQuestionIDs: answered ? [Self.oldGroup.questions[0].id] : [],
                  currentTurnID: currentTurn, currentTurnIsRunning: true)
        }

        private static func group(id: String, turn: String) -> CodexNativeQuestionGroup {
            .init(id: id, hostID: "local", conversationID: "retention-thread", turnID: turn,
                  sourceItemID: "item-" + id, kind: .asynchronous,
                  questions: [.init(id: "question-" + id, header: "Retention fixture",
                                    prompt: "Question for " + turn, options: [], allowsFreeText: true)])
        }
    }

    private struct Fixture: View {
        @ObservedObject var model: Model

        var body: some View {
            Group {
                if model.isMounted {
                    NotchPanelView(tasks: [], manusConnectionStatus: .connected,
                        localAgentStatus: .listening, apiKeyStatus: .valid,
                        layout: .init(hasNotch: false, barHeight: 28, notchHeight: 0, menuBarHeight: 28,
                                      notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0),
                        highlightedTask: nil, revealCoordinator: model.coordinator,
                        nativeQuestions: model.questions,
                        onAutomaticCollapseSuppressionChanged: { model.suppressesCollapse = $0 },
                        onPendingRequestHoldChanged: { model.holdsForPendingRequest = $0 },
                        onTaskTap: { _ in }, onSettingsTap: {}, onConnectTap: {},
                        isLive: model.isLive, isPanelHidden: model.isPanelHidden,
                        navigation: .init(selectedNativeQuestionID: model.initialSelection))
                } else {
                    Color.clear
                }
            }
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .environment(\.devIslandLanguage, .english)
            .frame(width: 420, height: 400, alignment: .top)
        }
    }

    @MainActor
    private final class Host {
        let view: NSHostingView<Fixture>
        let window: NSWindow

        init(_ model: Model) {
            _ = NSApplication.shared
            view = NSHostingView(rootView: Fixture(model: model))
            view.frame = NSRect(x: 0, y: 0, width: 420, height: 400)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
        }

        func settle() async throws {
            for _ in 0..<4 {
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            view.layoutSubtreeIfNeeded()
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }
}
