import AppKit
import SwiftUI
import XCTest
@testable import IslandCore
@testable import IslandAppLib

/// Synthetic, hidden hosts exercise the actual mutually-exclusive editor/list
/// branches and their Observation callbacks. No native session is contacted.
@MainActor
final class IslandPanelNavigationHostTests: XCTestCase {
    func testExplicitRevealLeavesEditorRetainsDraftAndRevokesOldSubmitWhileAutomaticAttentionDoesNot() async throws {
        let model = Model()
        let host = Host(model)
        defer { host.close() }
        try await host.settle()
        let editor = try XCTUnwrap(host.nativeViews.compactMap { $0 as? NativeQuestionNSTextView }.first)
        XCTAssertEqual(editor.string, Model.draft)
        XCTAssertTrue(editor.shortcutEnabled)

        model.coordinator.expand(highlighting: Model.target)
        try await host.settle()
        XCTAssertTrue(host.nativeViews.contains { $0 === editor }, "Automatic attention must keep the selected editor mounted")
        XCTAssertEqual(model.questions.entry(id: "group-A")?.currentDraft?.text, Model.draft)
        XCTAssertEqual(model.navigationEvents, 0)

        // Capture a callback before SwiftUI can dismantle its native editor.
        // An explicit reveal revokes this submission synchronously as well.
        let staleSubmit = editor.onSubmit
        model.coordinator.revealExplicitly(Model.target)
        staleSubmit()
        try await host.waitForTargetReveal()

        XCTAssertFalse(host.nativeViews.contains { $0 is NativeQuestionNSTextView })
        XCTAssertFalse(host.nativeViews.contains { $0 is NativeQuestionShortcutAnchor })
        XCTAssertNil(editor.delegate)
        XCTAssertEqual(model.questions.entry(id: "group-A")?.currentDraft?.text, Model.draft)
        XCTAssertEqual(model.sent, 0)
        XCTAssertGreaterThan(model.navigationEvents, 0)
        try host.assertTargetVisible()

        // Repeated notifications for the same task must still scroll after
        // the user has independently returned to the start of the list.
        let list = try XCTUnwrap(host.nativeViews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(list.documentView)
        let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - list.contentView.bounds.height
        list.contentView.scroll(to: NSPoint(x: 0, y: top))
        list.reflectScrolledClipView(list.contentView)
        model.coordinator.revealExplicitly(Model.target)
        try await host.waitForTargetReveal()
        try host.assertTargetVisible()
        XCTAssertEqual(model.sent, 0)
    }

    func testRevealDuringMeasurementWaitsUntilLiveListMounts() async throws {
        let model = Model()
        model.isLive = false
        let host = Host(model)
        defer { host.close() }
        try await host.settle()
        XCTAssertTrue(host.nativeViews.contains { $0 is NativeQuestionNSTextView })

        model.coordinator.revealExplicitly(Model.target)
        try await host.settle()
        XCTAssertFalse(host.nativeViews.contains { $0 is NativeQuestionNSTextView })
        model.isLive = true
        try await host.waitForTargetReveal()

        try host.assertTargetVisible()
        XCTAssertEqual(model.questions.entry(id: "group-A")?.currentDraft?.text, Model.draft)
        XCTAssertEqual(model.sent, 0)
    }

    func testMissingNotificationTargetReturnsToListAndClearsHighlightWithoutSending() async throws {
        let model = Model()
        let host = Host(model)
        defer { host.close() }
        try await host.settle()
        model.coordinator.revealExplicitly(.init(source: "codex", id: "expired-notification"))
        try await host.settle()

        XCTAssertFalse(host.nativeViews.contains { $0 is NativeQuestionNSTextView })
        XCTAssertFalse(host.nativeViews.contains { $0 is NativeQuestionShortcutAnchor })
        XCTAssertTrue(host.nativeViews.contains { $0 is NSScrollView })
        XCTAssertNil(model.coordinator.highlightedTask)
        XCTAssertEqual(model.questions.entry(id: "group-A")?.currentDraft?.text, Model.draft)
        XCTAssertEqual(model.sent, 0)
    }

    @MainActor
    private final class Model: ObservableObject {
        static let draft = "  保留这份草稿\nDo not send this answer.  "
        static let target = TaskIdentity(source: "codex", id: "session-B")
        static let command = "echo SYNTHETIC_NAVIGATION_TARGET_B"
        let coordinator = IslandCoordinator()
        let questions = CodexQuestionCoordinator()
        @Published var isLive = true
        var navigationEvents = 0
        var sent = 0
        let tasks: [AgentTask]
        let requests: [AgentActionRequest]

        init() {
            coordinator.expand()
            tasks = ["session-A", "session-B"].map {
                .init(id: $0, source: "codex", title: $0, status: .running,
                      createdAt: .distantPast, updatedAt: .distantPast, taskURL: "file:///synthetic/")
            }
            requests = (0..<5).map {
                .init(source: "codex", sessionId: "earlier-\($0)", kind: .permission,
                      title: "Earlier synthetic request \($0)", message: "Review this request", detail: "echo earlier-\($0)")
            } + [.init(source: "codex", sessionId: Self.target.id, kind: .permission,
                       title: "Synthetic session B", message: "Review the target request", detail: Self.command)]
            let group = CodexNativeQuestionGroup(id: "group-A", hostID: "local", conversationID: "session-A",
                turnID: "turn-A", sourceItemID: "item-A", kind: .asynchronous,
                questions: [.init(id: "question-A", header: "Answer", prompt: "Keep editing session A",
                                  options: [], allowsFreeText: true)])
            let snapshot = CodexQuestionSnapshot(hostID: "local", conversationID: "session-A", revision: 1,
                binding: .init(epoch: UUID(), ownerClientID: "synthetic-owner"), groups: [group],
                currentTurnID: "turn-A", currentTurnIsRunning: true)
            questions.configureTransport(sender: { [weak self] _ in
                self?.sent += 1
                return .accepted
            }, refresh: { _, _ in snapshot })
            questions.setCapabilities(blocking: true, asynchronous: true)
            questions.apply(snapshot: snapshot)
            questions.setText(groupID: group.id, questionID: "question-A", text: Self.draft)
        }
    }

    private struct Fixture: View {
        @ObservedObject var model: Model
        var body: some View {
            NotchPanelView(tasks: model.tasks, manusConnectionStatus: .connected, localAgentStatus: .listening,
                apiKeyStatus: .valid,
                layout: .init(hasNotch: false, barHeight: 28, notchHeight: 0, menuBarHeight: 28,
                              notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0),
                highlightedTask: model.coordinator.highlightedTask, revealCoordinator: model.coordinator,
                pendingActionRequests: model.requests, nativeQuestions: model.questions,
                onNavigation: { model.navigationEvents += 1 }, onTaskTap: { _ in },
                onSettingsTap: {}, onConnectTap: {}, isLive: model.isLive,
                navigation: .init(selectedNativeQuestionID: "group-A"))
                .transaction { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
                .environment(\.devIslandLanguage, .english)
                .frame(width: Host.size.width, height: Host.size.height, alignment: .top)
        }
    }

    @MainActor
    private final class Host {
        /// The room the island's window gives the widest, tallest panel.
        static let size = NSSize(width: NotchMetrics.panelMaxWidth, height: NotchMetrics.panelMaxHeight)
        let view: NSHostingView<Fixture>
        let window: NSWindow
        let model: Model

        init(_ model: Model) {
            self.model = model
            _ = NSApplication.shared
            view = NSHostingView(rootView: Fixture(model: model))
            view.frame = NSRect(origin: .zero, size: Self.size)
            window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: Self.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
        }

        func settle() async throws {
            for _ in 0..<8 {
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            view.layoutSubtreeIfNeeded()
        }

        // ScrollViewProxy can keep scrolling while lazy row heights settle,
        // even with the fixture's SwiftUI animations disabled. Wait for the
        // actual result, without changing scroll position or issuing a reveal.
        func waitForTargetReveal(file: StaticString = #filePath, line: UInt = #line) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + 1
            var previous: RevealGeometry?
            var stableSamples = 0
            while ProcessInfo.processInfo.systemUptime < deadline {
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let current = revealGeometry()
                if let current, current.isVisible {
                    stableSamples = current == previous ? stableSamples + 1 : 1
                    if stableSamples >= 3, ProcessInfo.processInfo.systemUptime < deadline { return }
                } else {
                    stableSamples = 0
                }
                previous = current
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTFail("Target reveal did not become visible and geometrically stable within 1 second. "
                    + "isLive=\(model.isLive), stableSamples=\(stableSamples), geometry=\(String(describing: previous))",
                    file: file, line: line)
        }

        private struct ViewportGeometry: Equatable {
            let identity: ObjectIdentifier
            let frameInHost: CGRect
            let bounds: CGRect
            let documentIdentity: ObjectIdentifier?
            let documentFrame: CGRect?
            let documentBounds: CGRect?
        }

        private struct RevealGeometry: Equatable {
            let targetIdentity: ObjectIdentifier
            let targetFrame: CGRect
            let hostBounds: CGRect
            let viewports: [ViewportGeometry]
            var isVisible: Bool {
                !viewports.isEmpty && hostBounds.intersects(targetFrame)
                    && viewports.allSatisfy { $0.frameInHost.intersects(targetFrame) }
            }
        }

        private func revealGeometry() -> RevealGeometry? {
            guard model.isLive, let command = targetCommand else { return nil }
            var viewports: [ViewportGeometry] = []
            var ancestor = command.superview
            while let current = ancestor {
                if let clip = current as? NSClipView {
                    let document = clip.documentView
                    viewports.append(.init(identity: ObjectIdentifier(clip),
                        frameInHost: view.convert(clip.bounds, from: clip), bounds: clip.bounds,
                        documentIdentity: document.map(ObjectIdentifier.init),
                        documentFrame: document?.frame, documentBounds: document?.bounds))
                }
                ancestor = current.superview
            }
            return .init(targetIdentity: ObjectIdentifier(command),
                         targetFrame: view.convert(command.bounds, from: command),
                         hostBounds: view.bounds, viewports: viewports)
        }

        var nativeViews: [NSView] {
            func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
            return descendants(view)
        }

        private var targetCommand: NSView? {
            nativeViews.first { child in
                let value = child.accessibilityValue()
                return (value as? String ?? (value as? NSAttributedString)?.string) == Model.command
            }
        }

        func assertTargetVisible(file: StaticString = #filePath, line: UInt = #line) throws {
            let command = try XCTUnwrap(targetCommand,
                "The revealed request must be mounted in the actual session list", file: file, line: line)
            let targetFrame = view.convert(command.bounds, from: command)
            XCTAssertTrue(view.bounds.intersects(targetFrame),
                          "The target below five earlier requests must scroll into view", file: file, line: line)
            var ancestor = command.superview
            var viewportCount = 0
            while let current = ancestor {
                if let viewport = current as? NSClipView {
                    viewportCount += 1
                    XCTAssertTrue(view.convert(viewport.bounds, from: viewport).intersects(targetFrame),
                                  "The target must intersect every enclosing scroll viewport", file: file, line: line)
                }
                ancestor = current.superview
            }
            XCTAssertGreaterThan(viewportCount, 0, "The target must belong to the rendered scroll list", file: file, line: line)
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }
}
