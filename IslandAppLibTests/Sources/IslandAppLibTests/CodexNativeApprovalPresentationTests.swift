import AppKit
import SwiftUI
import XCTest
@testable import IslandCore
@testable import IslandAppLib

final class CodexNativeApprovalPresentationTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "synthetic-owner")

    func testMixedQueueKeepsExistingPositionAndDoesNotCountWaitingSessionTwice() {
        let approval = entry()
        let hook = AgentActionRequest(source: "claude-code", sessionId: "other", kind: .permission,
                                      title: "Synthetic approval", message: "Fixture")
        var queue = IslandAttentionQueue()
        queue.reconcile([.codexApproval(approval.id)])
        let task = AgentTask(id: thread, source: "codex", title: "Fixture", status: .waiting,
            createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        let snapshot = IslandAttentionPresentation(tasks: [task], requests: [hook], nativeEntries: [],
                                                  codexApprovals: [approval], queue: queue)
        XCTAssertEqual(snapshot.items.map(\.id), [.codexApproval(approval.id), .action(hook.id)])
        XCTAssertEqual(snapshot.count, 2)
        XCTAssertFalse(snapshot.isKeyboardPrimary(hook))
        XCTAssertEqual(snapshot.items.first?.taskIdentity, task.identity)
        XCTAssertEqual(TaskFamilyPresentation(tasks: [task]).roots.count, 1)
    }

    func testRefreshingRequestPreservesCountAndHandoffWithoutSchedulingReminder() {
        var refreshing = entry(); refreshing.isCurrent = false
        let snapshot = IslandAttentionPresentation(tasks: [], requests: [], nativeEntries: [],
                                                  codexApprovals: [refreshing], queue: .init())
        XCTAssertEqual(snapshot.items.count, 1)
        XCTAssertEqual(snapshot.count, 1, "A normal refresh must not flicker the attention badge to Running")
        XCTAssertTrue(reminders([refreshing]).requests.isEmpty)
        XCTAssertEqual(reminders([entry()]).requests.count, 1)
        XCTAssertTrue(reminders([entry()], connected: false).requests.isEmpty)
    }

    func testRepeatedProjectionAndTemporaryRefreshDoNotReopenIsland() {
        var tracker = CodexNativeApprovalAttentionTracker()
        let pending = entry()
        XCTAssertEqual(tracker.consume([pending]), pending.taskIdentity)
        XCTAssertNil(tracker.consume([pending]))
        var refreshing = pending; refreshing.isCurrent = false
        XCTAssertNil(tracker.consume([refreshing]))
        XCTAssertNil(tracker.consume([pending]))
        XCTAssertNil(tracker.consume([]))
        XCTAssertNil(tracker.consume([pending]), "Reconnection cannot reannounce an unchanged request")
        XCTAssertEqual(tracker.consume([entry(id: "new-request")]), pending.taskIdentity)
    }

    func testNativeRemovalBeforeReminderDeadlinePreventsNotification() {
        var policy = PendingRequestReminderPolicy()
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(policy.reconcile(reminders([entry()]).requests, enabled: true, minutes: 1, now: now).isEmpty)
        XCTAssertNotNil(policy.nextDeadline)
        XCTAssertTrue(policy.reconcile([], enabled: true, minutes: 1, now: now.addingTimeInterval(61)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    func testSocketReplacementDoesNotRepeatAnAlreadyDeliveredReminder() {
        let original = entry()
        let replacement = CodexNativeApproval(id: "replacement-binding", requestFingerprint: original.requestFingerprint,
            conversationID: thread, kind: .command,
            binding: .init(epoch: UUID(), ownerClientID: "new-owner"), isCurrent: true)
        var policy = PendingRequestReminderPolicy()
        let now = Date(timeIntervalSince1970: 1_000)
        _ = policy.reconcile(reminders([original]).requests, enabled: true, minutes: 1, now: now)
        XCTAssertEqual(policy.reconcile(reminders([original]).requests, enabled: true, minutes: 1,
                                       now: now.addingTimeInterval(60)).count, 1)
        _ = policy.reconcile([], enabled: true, minutes: 1, now: now.addingTimeInterval(61))
        XCTAssertTrue(policy.reconcile(reminders([replacement]).requests, enabled: true, minutes: 1,
                                       now: now.addingTimeInterval(180)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    @MainActor
    func testApprovalOnlyPanelDoesNotFallThroughToEmptyState() throws {
        let coordinator = CodexQuestionCoordinator()
        coordinator.apply(snapshot: .init(hostID: "local", conversationID: thread, revision: 1,
            binding: binding, groups: [], nativeApprovals: .init(entries: [entry(kind: .permissions)], authoritative: true)))
        let layout = NotchMetrics.Layout(hasNotch: false, barHeight: 28, notchHeight: 0,
            menuBarHeight: 28, notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0)
        let panel = NotchPanelView(tasks: [], manusConnectionStatus: .disconnected,
            localAgentStatus: .listening, apiKeyStatus: .notConfigured, layout: layout, highlightedTask: nil,
            nativeQuestions: coordinator, onTaskTap: { _ in }, onSettingsTap: {}, onConnectTap: {}, isLive: false)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            panel.frame(width: 440, height: 330).background(Palette.notchBlack)
        })
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 440, height: 330),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = host
        host.frame.size = NSSize(width: 440, height: 330)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        // A real native scroll container exists only in the session-list branch.
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        XCTAssertTrue(descendants(host).contains { $0 is NSScrollView })
        try capture(host, name: "approval-only-panel.png")
    }

    @MainActor
    func testBilingualRowsFitBothReadingSizes() throws {
        _ = NSApplication.shared
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for size in IslandExpandedTextSize.allCases {
                for current in [true, false] {
                    var approval = entry(kind: .connector); approval.isCurrent = current
                    let view = NSHostingView(rootView: LocalizedAppRoot(language: language) {
                        CodexNativeApprovalRow(entry: approval,
                            sessionTitle: "Synthetic session · 合成审批界面 · 长标题阅读验证",
                            isKeyboardPrimary: true, onOpen: { XCTFail("Layout must never navigate") })
                            .environment(\.islandExpandedTextSize, size)
                            .frame(width: 396)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .background(Palette.notchBlack)
                    })
                    let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: 260),
                        styleMask: .borderless, backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    defer { window.contentView = nil; window.close() }
                    window.contentView = view
                    view.frame.size = view.fittingSize
                    view.layoutSubtreeIfNeeded()
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
                    XCTAssertEqual(view.fittingSize.width, 420, accuracy: 1)
                    XCTAssertGreaterThan(view.fittingSize.height, 100)
                    XCTAssertLessThan(view.fittingSize.height, 260, "Handoff must fit without clipping")
                    try capture(view, name: "\(language.rawValue)-\(size.rawValue)-\(current ? "pending" : "refreshing").png")
                }
            }
        }
    }

    private func entry(id: String = "synthetic-request", kind: CodexNativeApprovalKind = .command) -> CodexNativeApproval {
        .init(id: id, requestFingerprint: id, conversationID: thread, kind: kind, binding: binding, isCurrent: true)
    }

    private func reminders(_ entries: [CodexNativeApproval], connected: Bool = true) -> PendingRequestReminderSnapshot {
        .init(requests: [], nativeEntries: [], codexConnected: connected, hermesEntries: [], hermesReady: false,
              openClawEntries: [], openClawReady: false, now: .now, codexApprovals: entries)
    }

    @MainActor
    private func capture(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_NATIVE_APPROVAL_SNAPSHOT_DIR"] else { return }
        let volume = "/Volumes/T7 Shield"
        let directory = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: volume), directory.path.hasPrefix(volume + "/") else {
            return XCTFail("Snapshot evidence requires mounted T7 Shield")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file, options: .atomic)
    }
}
