import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib

/// In-memory receipt views in an invisible host. No agent, connection or
/// approval is created; these exercise the actual SwiftUI timer and viewport.
@MainActor
final class IslandReceiptVisibilityTests: XCTestCase {
    func testHiddenEditorCancelsTimerAndReturningGivesFullReadingInterval() async throws {
        let model = Model(receipts: ["Hook"])
        let host = Host(model)
        defer { host.close() }
        try await pause(0.08, host: host)
        model.showsList = false
        try await pause(0.35, host: host)
        XCTAssertTrue(model.finished.isEmpty, "An unmounted tray must not expire behind the Codex editor")

        model.showsList = true
        try await pause(0.10, host: host)
        XCTAssertTrue(model.finished.isEmpty, "The return needs a fresh full interval, not its previous deadline")
        try await waitUntil(host: host) { model.finished == ["Hook"] }
    }

    func testScrollViewportDoesNotExpireSimultaneousOffscreenReceipts() async throws {
        let model = Model(receipts: ["Hook", "Codex", "Hermes", "OpenClaw"])
        let host = Host(model)
        defer { host.close() }
        try await waitUntil(host: host) { model.finished == ["Hook"] }
        try await pause(0.30, host: host)
        XCTAssertEqual(model.finished, ["Hook"], "A partly clipped row and the rows below it have not been read")
        XCTAssertFalse(IslandReceiptCompletionPolicy(pendingAttentionCount: 0, hasHookReceipt: false,
            hasCodexReceipt: true, hasHermesReceipt: true, hasOpenClawReceipt: true).canCollapse)

        model.scrollTarget = "OpenClaw"
        try await pause(0.10, host: host)
        XCTAssertFalse(model.finished.contains("OpenClaw"))
        try await waitUntil(host: host) { model.finished.contains("OpenClaw") }
        XCTAssertFalse(model.finished.contains("Codex"), "Scrolling past a receipt is not reading it")
    }

    func testPanelHiddenWhileReceiptMountedCancelsItsCompletion() async throws {
        let model = Model(receipts: ["Hermes"])
        let host = Host(model)
        defer { host.close() }
        try await pause(0.08, host: host)
        model.isLive = false
        try await pause(0.35, host: host)
        XCTAssertTrue(model.finished.isEmpty)
        model.isLive = true
        try await pause(0.10, host: host)
        XCTAssertTrue(model.finished.isEmpty)
        try await waitUntil(host: host) { model.finished == ["Hermes"] }
    }

    func testViewportRequiresCompleteFiniteRow() {
        XCTAssertTrue(IslandReceiptVisibility.contains(CGRect(x: 0, y: 72, width: 300, height: 72), viewportHeight: 144))
        for row in [CGRect(x: 0, y: 78, width: 300, height: 72),
                    CGRect(x: 0, y: -20, width: 300, height: 72),
                    CGRect(x: 0, y: 150, width: 300, height: 72),
                    CGRect.zero] {
            XCTAssertFalse(IslandReceiptVisibility.contains(row, viewportHeight: 144))
        }
    }

    private func pause(_ seconds: Double, host: Host) async throws {
        host.layout()
        try await Task.sleep(for: .seconds(seconds))
        host.layout()
    }

    private func waitUntil(host: Host, _ predicate: () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !predicate(), ContinuousClock.now < deadline { try await pause(0.04, host: host) }
        XCTAssertTrue(predicate(), "Visible receipt timer did not complete", file: file, line: line)
    }

    private final class Model: ObservableObject {
        let receipts: [String]
        @Published var showsList = true
        @Published var isLive = true
        @Published var scrollTarget: String?
        @Published var finished: [String] = []
        init(receipts: [String]) { self.receipts = receipts }
    }

    private struct Fixture: View {
        @ObservedObject var model: Model
        @Namespace private var viewport

        var body: some View {
            Group {
                if model.showsList {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            VStack(spacing: 6) {
                                ForEach(model.receipts, id: \.self) { identity in
                                    Text(identity).frame(maxWidth: .infinity).frame(height: 72)
                                        .modifier(IslandReceiptDisplayTimer(identity: identity, isLive: model.isLive,
                                            viewport: viewport, viewportHeight: 144, duration: .milliseconds(200),
                                            onElapsed: { model.finished.append(identity) }))
                                        .id(identity)
                                }
                            }
                        }
                        .frame(height: 144)
                        .coordinateSpace(name: viewport)
                        .onChange(of: model.scrollTarget) { _, target in
                            if let target { proxy.scrollTo(target, anchor: .bottom) }
                        }
                    }
                } else {
                    Text("Question editor").frame(height: 144)
                }
            }
            .frame(width: 320, height: 144)
        }
    }

    @MainActor
    private final class Host {
        let window: NSWindow
        let view: NSHostingView<Fixture>
        init(_ model: Model) {
            view = NSHostingView(rootView: Fixture(model: model))
            view.frame = NSRect(x: 0, y: 0, width: 320, height: 144)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 320, height: 144),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            layout()
        }
        func layout() { view.layoutSubtreeIfNeeded(); view.displayIfNeeded() }
        func close() { window.contentView = nil; window.close() }
    }
}
