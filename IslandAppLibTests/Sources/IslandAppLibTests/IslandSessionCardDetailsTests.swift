import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Display › Session Cards (contract v7.2.100): each detail of a session
/// card has a switch. All are on until one is turned off, and a card with a
/// detail turned off is drawn exactly as a card that never had it.
/// Render-only hosts: no window is shown.
@MainActor
final class IslandSessionCardDetailsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    private let plain = NotchMetrics.Layout(hasNotch: false, barHeight: 30, notchHeight: 0, menuBarHeight: 30,
                                            notchWidth: NotchMetrics.fallbackWidth, topMargin: 0)
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "IslandSessionCardDetailsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    // MARK: - What is stored

    func testEverythingIsShownUntilASwitchIsTurnedOff() {
        XCTAssertEqual(IslandSessionCardDetails.stored(in: defaults), .standard)
        let all: [(String, KeyPath<IslandSessionCardDetails, Bool>)] = [
            (IslandSessionCardDetails.projectNameKey, \.showsProjectName),
            (IslandSessionCardDetails.branchKey, \.showsBranch),
            (IslandSessionCardDetails.modelKey, \.showsModel),
            (IslandSessionCardDetails.effortKey, \.showsEffort),
            (IslandSessionCardDetails.subagentsKey, \.showsSubagents),
            (IslandSessionCardDetails.activityKey, \.showsActivity),
            (IslandSessionCardDetails.terminalKey, \.showsTerminal),
        ]
        XCTAssertEqual(Set(all.map(\.0)).count, 7, "seven switches, seven keys")
        for (key, path) in all {
            XCTAssertTrue(IslandSessionCardDetails.standard[keyPath: path])
            defaults.set(false, forKey: key)
            let stored = IslandSessionCardDetails.stored(in: defaults)
            XCTAssertFalse(stored[keyPath: path], key)
            // Only that one.
            for (_, other) in all where other != path { XCTAssertTrue(stored[keyPath: other], key) }
            defaults.removeObject(forKey: key)
        }
    }

    func testTheModelAndTheEffortAreChosenSeparately() throws {
        let label = try XCTUnwrap(AgentModelLabel(model: "gpt-6.2-astra", effort: "high"))
        var details = IslandSessionCardDetails.standard
        XCTAssertEqual(details.modelText(label), "gpt-6.2-astra high")
        details.showsEffort = false
        XCTAssertEqual(details.modelText(label), "gpt-6.2-astra")
        details.showsModel = false
        XCTAssertNil(details.modelText(label))
        details.showsEffort = true
        XCTAssertEqual(details.modelText(label), "high")
        // A model without an effort has nothing to show for the effort alone.
        XCTAssertNil(details.modelText(try XCTUnwrap(AgentModelLabel(model: "gpt-6.2-astra"))))
        XCTAssertNil(details.modelText(nil))
    }

    // MARK: - A detail turned off is a card without it

    func testACardWithoutItsModelIsDrawnAsOneThatHasNone() throws {
        let label = try XCTUnwrap(AgentModelLabel(model: "gpt-6.2-astra", effort: "high"))
        let task = task("model", status: .completed, phase: "Reply finished")
        let shown = try picture { TaskCard(task: task, now: self.now, isLive: false, model: label, onTap: {}) }
        let without = try picture { TaskCard(task: task, now: self.now, isLive: false, onTap: {}) }
        XCTAssertNotEqual(shown, without, "the model is drawn")
        var details = IslandSessionCardDetails.standard
        details.showsModel = false
        details.showsEffort = false
        XCTAssertEqual(try picture(details) {
            TaskCard(task: task, now: self.now, isLive: false, model: label, onTap: {})
        }, without)
        // Effort off alone: the model stays, so the card is neither.
        details.showsModel = true
        let modelOnly = try picture(details) {
            TaskCard(task: task, now: self.now, isLive: false, model: label, onTap: {})
        }
        XCTAssertNotEqual(modelOnly, shown)
        XCTAssertNotEqual(modelOnly, without)
    }

    func testACardWithoutActivityDetailsShowsNoToolCall() throws {
        var working = task("activity", status: .running)
        let quiet = working
        working.currentActivity = AgentToolActivity(tool: "Read", subject: "sidebar.tsx", detail: "741 lines",
                                                    stage: .finished)
        let shown = try picture { TaskCard(task: working, now: self.now, isLive: false, onTap: {}) }
        let without = try picture { TaskCard(task: quiet, now: self.now, isLive: false, onTap: {}) }
        XCTAssertNotEqual(shown, without, "the tool call is drawn")
        var details = IslandSessionCardDetails.standard
        details.showsActivity = false
        XCTAssertEqual(try picture(details) {
            TaskCard(task: working, now: self.now, isLive: false, onTap: {})
        }, without)
    }

    func testACardWithoutItsProjectNameKeepsItsOwnTitle() throws {
        let titled = task("project", status: .running,
                          sessionTitle: try XCTUnwrap(AgentSessionTitle(named: "auth-refactor")))
        let shown = try picture { TaskCard(task: titled, now: self.now, isLive: false, namesProject: true, onTap: {}) }
        let without = try picture { TaskCard(task: titled, now: self.now, isLive: false, onTap: {}) }
        XCTAssertNotEqual(shown, without, "the project is drawn")
        var details = IslandSessionCardDetails.standard
        details.showsProjectName = false
        XCTAssertEqual(try picture(details) {
            TaskCard(task: titled, now: self.now, isLive: false, namesProject: true, onTap: {})
        }, without)

        // A session with no title of its own is still called by its project.
        let untitled = task("untitled", status: .running)
        XCTAssertEqual(
            try picture(details) {
                TaskCard(task: untitled, now: self.now, isLive: false, namesProject: true, onTap: {})
            },
            try picture { TaskCard(task: untitled, now: self.now, isLive: false, namesProject: true, onTap: {}) })
        let parts = TaskCardPresentation.titleParts(for: untitled, namesProject: false, projectContextTitle: nil,
                                                    language: .english)
        XCTAssertEqual(parts.session, "workspace")
    }

    func testAPanelWithoutSubagentsIsAsTallAsOneWhoseSessionStartedNone() throws {
        let parent = task("root", status: .running)
        let family = [parent,
                      task("explorer", title: "Explorer", status: .running, parent: "root"),
                      task("worker", title: "Worker", status: .completed, parent: "root")]
        let shown = try panelHeight(family, details: .standard)
        let alone = try panelHeight([parent], details: .standard)
        XCTAssertGreaterThan(shown, alone + 10, "the subagents are listed under their session")
        var details = IslandSessionCardDetails.standard
        details.showsSubagents = false
        XCTAssertEqual(try panelHeight(family, details: details), alone, accuracy: 0.5)
    }

    // MARK: - Wiring

    func testTheIslandReadsTheSwitchesAndTheBranchFollowsItsOwn() throws {
        let root = try source("IslandAppLib/Views/Island/IslandRootView.swift")
        XCTAssertTrue(root.contains(".environment(\\.islandSessionCardDetails, cardDetails)"))
        for key in ["projectNameKey", "branchKey", "modelKey", "effortKey", "subagentsKey", "activityKey",
                    "terminalKey"] {
            XCTAssertTrue(root.contains("@AppStorage(IslandSessionCardDetails.\(key))"), key)
        }
        // The branch is read from a real checkout, so it is held here by
        // its source: one place decides whether a card has a branch.
        let card = try source("IslandAppLib/Views/NotchPanel/TaskCard.swift")
        XCTAssertTrue(card.contains(
            "details.showsBranch ? (branchOverride ?? branchCache.branch(forTaskURL: task.taskURL)) : nil"))
        XCTAssertEqual(card.components(separatedBy: "branchCache.branch(").count - 1, 1)
        XCTAssertFalse(card.contains("model?.displayText"), "every place asks the switches")
    }

    /// Opt-in: the Display pane with the Session Cards rows, written to
    /// `DEV_ISLAND_SESSION_CARDS_PANE_PATH`.
    func testWriteThePaneWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_SESSION_CARDS_PANE_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_SESSION_CARDS_PANE_PATH to write the pane.")
        }
        // The preview cards under the switches draw the Agents' own logos.
        let previousLogos = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IslandApp/Resources")
        defer { AgentBrand.resourceDirectoryOverride = previousLogos }
        let size = NSSize(width: 720, height: 1_700)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .simplifiedChinese) {
            SettingsView(previewStore: TaskStore.presentationFixture(), initialPane: .display)
                .frame(width: size.width, height: size.height)
                .defaultAppStorage(defaults)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    // MARK: - Helpers

    private func task(_ id: String, title: String = "workspace", status: TaskStatus, phase: String? = nil,
                      parent: String? = nil, sessionTitle: AgentSessionTitle? = nil) -> AgentTask {
        AgentTask(id: id, source: "codex", title: title, status: status, currentPhase: phase,
                  createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-60),
                  taskURL: "https://devisland.app/test/\(id)",
                  parentIdentity: parent.map { TaskIdentity(source: "codex", id: $0) },
                  sessionTitle: sessionTitle)
    }

    /// The card's pixels on black, 420 pt wide.
    private func picture(_ details: IslandSessionCardDetails = .standard,
                         @ViewBuilder _ card: () -> some View) throws -> Data {
        let size = NSSize(width: 420, height: 90)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            ZStack(alignment: .top) {
                Color.black
                card().environment(\.islandSessionCardDetails, details)
            }
            .frame(width: size.width, height: size.height)
        })
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.tiffRepresentation)
    }

    private func panelHeight(_ tasks: [AgentTask], details: IslandSessionCardDetails) throws -> CGFloat {
        final class Measured { var height: CGFloat = 0 }
        let measured = Measured()
        let ordered = TaskPresentationPolicy.ordered(tasks)
        let presentation = IslandPresentationSnapshot(tasks: ordered, pendingActionRequests: [], now: now)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            NotchPanelView(
                tasks: ordered, manusConnectionStatus: .disconnected, localAgentStatus: .listening,
                apiKeyStatus: .notConfigured, layout: self.plain, highlightedTask: nil, pendingActionRequests: [],
                onTaskTap: { _ in }, onSettingsTap: {}, onConnectTap: {}, drawsBackdrop: false,
                presentationState: presentation.state, presentationSummary: presentation.summary,
                presentationFamilies: presentation.families, isLive: false)
                .onPreferenceChange(PanelContentHeightKey.self) { measured.height = $0 }
                .environment(\.islandSessionCardDetails, details)
        })
        host.frame = NSRect(x: 0, y: 0, width: NotchMetrics.panelMaxWidth, height: NotchMetrics.panelMaxHeight)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        window.contentView = nil
        window.close()
        return measured.height
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
