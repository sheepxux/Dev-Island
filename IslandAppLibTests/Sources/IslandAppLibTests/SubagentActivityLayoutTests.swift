import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Synthetic render-only hosts. These tests create no TaskStore, connect to
/// no Agent, send no Hook or decision, and never show or activate a window.
@MainActor
final class SubagentActivityLayoutTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_791_000_000)

    /// As on Vibe Island's card, the first line is one bold line: a long
    /// title is cut with an ellipsis and stays whole in the tooltip and for
    /// VoiceOver, so every row keeps the same height.
    func testLongSessionTitlesStayOnOneLineLikeEveryRow() throws {
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for textSize in IslandExpandedTextSize.allCases {
                let short = task("short", title: "Session")
                let long = task("long", title: language == .english
                    ? "Review the accessibility of the complete checkout flow, correct its focus order and verify every keyboard interaction"
                    : "检查整个结账流程的无障碍体验，修正键盘焦点顺序，验证每个交互并整理所有修改的测试结果")
                let folder = task("folder-reference", title: "workspace")
                let geometry = Frames()
                let host = Host(height: 310, textSize: textSize, language: language) {
                    VStack(spacing: 0) {
                        TaskCard(task: short, now: referenceDate, isLive: false, onTap: {})
                            .modifier(Measure(name: "short", frames: geometry))
                        TaskCard(task: long, now: referenceDate, isLive: false, onTap: {})
                            .modifier(Measure(name: "long", frames: geometry))
                        TaskCard(task: folder, now: referenceDate, isLive: false,
                                 projectContextTitle: "workspace", onTap: {})
                            .modifier(Measure(name: "reference", frames: geometry))
                    }
                    .frame(width: 400)
                }
                defer { host.close() }
                let shortFrame = try XCTUnwrap(geometry.values["short"])
                let longFrame = try XCTUnwrap(geometry.values["long"])
                let referenceFrame = try XCTUnwrap(geometry.values["reference"])
                for frame in [shortFrame, longFrame, referenceFrame] { assertVisible(frame, in: host) }
                XCTAssertEqual(longFrame.height, shortFrame.height, accuracy: 1,
                               "A long title is cut on its one line; the row does not grow")
                XCTAssertEqual(referenceFrame.height, shortFrame.height, accuracy: 1,
                               "Ordinary and folder-reference rows keep their compact height")
                XCTAssertLessThanOrEqual(longFrame.width, 400 + 1, "and it never widens the list")
                XCTAssertGreaterThanOrEqual(referenceFrame.minY, longFrame.maxY - 1)
                XCTAssertFalse(host.window.isVisible)
                try host.captureIfRequested("06-session-titles-\(language.rawValue)-\(textSize.rawValue).png")
            }
        }
    }

    func testChineseFamilyCollapsedAndExpandedFitAtLargerReadingSize() throws {
        let parent = task("root")
        let family = TaskFamilyPresentation(tasks: [parent,
            task("explorer", title: "Explorer", parent: "root"),
            task("worker", title: "Worker", parent: "explorer", status: .completed),
            task("other", title: "Codex subagent", parent: "root", status: .failed)])
        var heights: [CGFloat] = []
        for expanded in [false, true] {
            let geometry = Frames()
            let host = Host(height: 300, textSize: .larger) {
                VStack(spacing: 0) {
                    TaskCard(task: parent, now: referenceDate, isLive: false, onTap: {})
                        .modifier(Measure(name: "parent", frames: geometry))
                    SubagentActivityView(children: family.children(of: parent.identity),
                                         isLive: false, initiallyExpanded: expanded)
                        .modifier(Measure(name: "children", frames: geometry))
                }
                .frame(width: 400)
            }
            defer { host.close() }
            let parentFrame = try XCTUnwrap(geometry.values["parent"])
            let childrenFrame = try XCTUnwrap(geometry.values["children"])
            assertVisible(parentFrame, in: host)
            assertVisible(childrenFrame, in: host)
            XCTAssertGreaterThanOrEqual(childrenFrame.minY, parentFrame.maxY - 1)
            heights.append(childrenFrame.height)
            XCTAssertFalse(host.window.isVisible)
            try host.captureIfRequested(expanded
                ? "02-synthetic-subagents-expanded-zh-larger.png"
                : "01-synthetic-subagents-collapsed-zh-larger.png")
        }
        XCTAssertGreaterThan(heights[1], heights[0] + 60,
                             "The expanded family must actually lay out its three descendant rows")
    }

    func testParentPendingSurfaceKeepsItsFamilyBelowTheDecisionControls() throws {
        let parent = task("root", status: .waiting)
        let family = TaskFamilyPresentation(tasks: [parent,
            task("explorer", title: "Explorer", parent: "root"),
            task("worker", title: "Worker", parent: "root", status: .completed)])
        let request = approval(for: parent, command: "printf SYNTHETIC_PARENT_REVIEW")
        var decisions = 0
        for textSize in IslandExpandedTextSize.allCases {
            let geometry = Frames()
            let host = Host(height: 392, textSize: textSize) {
                VStack(spacing: 0) {
                    ActionRequestSurface(request: request, contextTitle: parent.title,
                                         now: referenceDate, isLive: false,
                                         onDecision: { _ in decisions += 1 })
                        .modifier(Measure(name: "parent", frames: geometry))
                    SubagentActivityView(children: family.children(of: parent.identity),
                                         isLive: false, initiallyExpanded: true)
                        .modifier(Measure(name: "children", frames: geometry))
                }
                .frame(width: 400)
            }
            defer { host.close() }
            let parentFrame = try XCTUnwrap(geometry.values["parent"])
            let childrenFrame = try XCTUnwrap(geometry.values["children"])
            let command = try host.nativeText("printf SYNTHETIC_PARENT_REVIEW")
            assertVisible(parentFrame, in: host)
            assertVisible(childrenFrame, in: host)
            XCTAssertGreaterThanOrEqual(childrenFrame.minY, parentFrame.maxY - 1,
                                       "Family activity must remain outside the parent's decision card")
            let footer = host.controlFrames(below: host.frame(command), within: parentFrame)
            XCTAssertEqual(footer.count, 2, "The parent's Deny and Allow controls must remain mounted and visible")
            for frame in footer { XCTAssertFalse(frame.intersects(childrenFrame)) }
            XCTAssertEqual(decisions, 0)
            XCTAssertFalse(host.window.isVisible)
            try host.captureIfRequested("03-synthetic-parent-pending-family-zh-\(textSize.rawValue).png")
        }
    }

    func testActualChildPendingRequestRemainsReachableOutsideCollapsedFamily() throws {
        let parent = task("root", status: .waiting)
        let activity = task("explorer", title: "Explorer", parent: "root")
        let child = task("child-request", title: "Worker", parent: "root", status: .waiting)
        let parentRequest = approval(for: parent, command: "printf SYNTHETIC_PARENT_REVIEW")
        let childRequest = approval(for: child, command: "printf SYNTHETIC_CHILD_REVIEW")
        let tasks = [parent, activity, child]
        let requests = [parentRequest, childRequest]
        let family = TaskFamilyPresentation(tasks: tasks)
        let attention = IslandAttentionPresentation(tasks: tasks, requests: requests,
                                                    nativeEntries: [], queue: .init())
        XCTAssertEqual(Set(attention.items.compactMap(\.taskIdentity)), [parent.identity, child.identity])
        XCTAssertEqual(family.children(of: parent.identity, excluding: attention.representedTaskIDs).map(\.id),
                       [activity.identity], "An actual child request must have its own decision row")

        var decisions = 0
        let host = Host(height: 420, width: 440, textSize: .larger) {
            NotchPanelView(tasks: tasks, manusConnectionStatus: .disconnected,
                localAgentStatus: .listening, apiKeyStatus: .notConfigured,
                layout: .init(hasNotch: false, barHeight: 28, notchHeight: 0,
                              menuBarHeight: 28, notchWidth: 200, topMargin: 0),
                highlightedTask: nil, pendingActionRequests: requests, onTaskTap: { _ in },
                onActionDecision: { _, _ in decisions += 1; return false },
                onSettingsTap: {}, onConnectTap: {}, isLive: false)
        }
        defer { host.close() }
        _ = try host.nativeText("printf SYNTHETIC_PARENT_REVIEW")
        try host.captureIfRequested("04-synthetic-parent-and-child-pending-top-zh-larger.png")
        let scroll = try XCTUnwrap(host.nativeViews.compactMap { $0 as? NSScrollView }
            .max { $0.contentView.bounds.height < $1.contentView.bounds.height })
        let document = try XCTUnwrap(scroll.documentView)
        let bottom = document.isFlipped
            ? max(document.bounds.minY, document.bounds.maxY - scroll.contentView.bounds.height)
            : document.bounds.minY
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.layout()
        let command = try host.nativeText("printf SYNTHETIC_CHILD_REVIEW")
        let viewport = host.frame(scroll)
        XCTAssertTrue(viewport.insetBy(dx: -1, dy: -1).contains(host.frame(command)),
                      "The child's actual command must remain reachable while family disclosure is collapsed")
        let footer = host.controlFrames(below: host.frame(command), within: viewport)
        XCTAssertEqual(footer.count, 2, "The child's independent decision footer must be visible after scrolling")
        XCTAssertEqual(decisions, 0, "Rendering and scrolling never sends a response")
        XCTAssertFalse(host.window.isVisible)
        try host.captureIfRequested("05-synthetic-parent-and-child-pending-tail-zh-larger.png")
    }

    private func task(_ id: String, title: String = "检查登录流程并整理验证结果（合成任务）",
                      parent: String? = nil, status: TaskStatus = .running) -> AgentTask {
        AgentTask(id: id, source: "codex", title: title, status: status,
                  createdAt: referenceDate.addingTimeInterval(-60), updatedAt: referenceDate,
                  taskURL: "", parentIdentity: parent.map { .init(source: "codex", id: $0) })
    }

    private func approval(for task: AgentTask, command: String) -> AgentActionRequest {
        AgentActionRequest(source: "codex", sessionId: task.id, kind: .permission,
                           title: "确认命令（合成请求）", message: "请阅读后选择；本测试不会发送决定。",
                           detail: command, createdAt: referenceDate, timeout: 60)
    }

    private func assertVisible(_ frame: CGRect, in host: Host,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(frame.height, 20, file: file, line: line)
        XCTAssertTrue(host.view.bounds.insetBy(dx: -1, dy: -1).contains(frame),
                      "Fixture content \(frame) exceeds its host \(host.view.bounds)", file: file, line: line)
    }

    private final class Frames { var values: [String: CGRect] = [:] }

    private struct MeasuredFrames: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
        }
    }

    private struct Measure: ViewModifier {
        let name: String
        let frames: Frames
        func body(content: Content) -> some View {
            content.background {
                GeometryReader { geometry in
                    Color.clear.preference(key: MeasuredFrames.self,
                                           value: [name: geometry.frame(in: .named("synthetic-family-fixture"))])
                }
            }
            .onPreferenceChange(MeasuredFrames.self) { frames.values.merge($0, uniquingKeysWith: { _, latest in latest }) }
        }
    }

    @MainActor
    private final class Host {
        let window: NSWindow
        let view: NSHostingView<AnyView>
        private let defaultsName: String
        private let defaults: UserDefaults
        #if DEBUG
        private let previousBrandResourceDirectory: URL?
        #endif

        init<Content: View>(height: CGFloat, width: CGFloat = 420, textSize: IslandExpandedTextSize,
                            language: DevIslandLanguage = .simplifiedChinese,
                            @ViewBuilder content: () -> Content) {
            _ = NSApplication.shared
            let suiteName = "DevIsland.SubagentLayoutFixture.\(UUID())"
            defaultsName = suiteName
            let preferences = UserDefaults(suiteName: suiteName)!
            defaults = preferences
            preferences.set(textSize.rawValue, forKey: IslandExpandedTextSize.preferenceKey)
            #if DEBUG
            previousBrandResourceDirectory = AgentBrand.resourceDirectoryOverride
            AgentBrand.resourceDirectoryOverride = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("IslandApp/Resources", isDirectory: true)
            #endif
            let root = LocalizedAppRoot(language: language) {
                VStack(spacing: 6) {
                    Text("合成布局验证 · 非真实任务").font(.system(size: 10)).foregroundStyle(.gray)
                    content()
                        .environment(\.islandExpandedTextSize, textSize)
                }
                .padding(.top, 8)
                .frame(width: width, height: height, alignment: .top)
                .coordinateSpace(name: "synthetic-family-fixture")
                .background(Palette.notchBlack)
            }
            .defaultAppStorage(preferences)
            view = NSHostingView(rootView: AnyView(root))
            view.frame = NSRect(x: 0, y: 0, width: width, height: height)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            layout()
        }

        func layout() {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            view.layoutSubtreeIfNeeded()
        }

        var nativeViews: [NSView] {
            func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
            return descendants(view)
        }

        func frame(_ child: NSView) -> CGRect { view.convert(child.bounds, from: child) }

        func nativeText(_ expected: String) throws -> NSView {
            try XCTUnwrap(nativeViews.first { child in
                let value = child.accessibilityValue()
                return (value as? String ?? (value as? NSAttributedString)?.string) == expected
            }, "The full synthetic command must be mounted in its native reading surface")
        }

        func controlFrames(below body: CGRect, within container: CGRect) -> [CGRect] {
            var frames: [CGRect] = []
            for child in nativeViews {
                let rect = frame(child)
                guard rect.minY > body.maxY, rect.height >= 24, rect.height <= 40,
                      rect.width > 20, container.insetBy(dx: -1, dy: -1).contains(rect),
                      !frames.contains(rect) else { continue }
                frames.append(rect)
            }
            return frames.sorted { $0.minX < $1.minX }
        }

        func captureIfRequested(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_SUBAGENT_SNAPSHOT_DIR"],
                  !path.isEmpty else { return }
            let disk = "/Volumes/T7 Shield"
            guard FileManager.default.fileExists(atPath: disk) else {
                XCTFail("T7 Shield must be mounted before saving synthetic fixture snapshots")
                return
            }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
                .standardizedFileURL.resolvingSymlinksInPath()
            guard directory.path.hasPrefix(disk + "/") else {
                XCTFail("Synthetic fixture snapshots must stay on T7 Shield")
                return
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                XCTFail("Refusing to overwrite fixture evidence")
                return
            }
            layout()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: destination, options: .atomic)
        }

        func close() {
            window.contentView = nil
            window.close()
            defaults.removePersistentDomain(forName: defaultsName)
            #if DEBUG
            AgentBrand.resourceDirectoryOverride = previousBrandResourceDirectory
            #endif
        }
    }
}
