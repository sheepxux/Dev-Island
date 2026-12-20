import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Only our hidden native host and in-memory display values are involved. This
/// never connects to a Gateway, launches OpenClaw or sends a native decision.
@MainActor
final class OpenClawApprovalLayoutTests: XCTestCase {
    private typealias Entry = OpenClawApprovalPresentationEntry

    func testExecutionShowsFullTargetAndCommandWithoutMovingFooter() throws {
        var decisions: [Entry.Choice] = []
        let command = (["python3 verify.py \\"] + (1...24).map {
            "  --check 'fixtures/第\($0)项/contains spaces/native-path.json' \\"
        } + ["  --last OPENCLAW_FULL_COMMAND_END"]).joined(separator: "\n")
        let cwd = "/Volumes/T7 Shield/本地项目/完整工作目录"
        let warning = "Review every argument. 原生警告必须完整显示。"
        let request = entry(.execution(.init(command: command, host: "node", nodeID: "native-node-42",
                                              cwd: cwd, warningText: warning)))
        let host = Host(entry: request, textSize: .larger) { _, choice in decisions.append(choice) }
        defer { host.close() }
        try host.captureIfRequested("01-openclaw-execution-top-en.png")

        let commandView = try host.nativeText(command)
        XCTAssertTrue(commandView.acceptsFirstResponder)
        for value in ["node", "native-node-42", cwd, warning] {
            XCTAssertNotNil(try host.nativeText(value), "The complete native target and warning must be present")
        }
        try assertScrollAndFixedFooter(host: host, finalText: commandView, expectedControls: 3)
        try host.captureIfRequested("02-openclaw-execution-tail-en.png")
        try assertNoKeyboardDecision(host)
        XCTAssertTrue(decisions.isEmpty)
    }

    func testPluginRetainsTitleSeverityToolAndFullDescriptionWithOnlyOfferedDecision() throws {
        var decisions: [Entry.Choice] = []
        let title = "Review publication through native_tool"
        let description = ((1...20).map {
            "第\($0)项：原生插件说明包含需要用户判断的完整内容。"
        } + ["OPENCLAW_FULL_PLUGIN_DESCRIPTION_END"]).joined(separator: "\n")
        let request = entry(.plugin(.init(title: title, description: description,
                                          severity: "provider-specific-risk", toolName: "native_tool")), choices: [.deny])
        let host = Host(entry: request) { _, choice in decisions.append(choice) }
        defer { host.close() }
        try host.captureIfRequested("03-openclaw-plugin-top-en.png")

        for value in [title, "provider-specific-risk", "native_tool"] {
            XCTAssertNotNil(try host.nativeText(value))
        }
        let descriptionView = try host.nativeText(description)
        XCTAssertTrue(descriptionView.acceptsFirstResponder)
        try assertScrollAndFixedFooter(host: host, finalText: descriptionView, expectedControls: 2)
        try host.captureIfRequested("04-openclaw-plugin-tail-en.png")
        try assertNoKeyboardDecision(host)
        XCTAssertTrue(decisions.isEmpty)
    }

    func testUnknownResponseKeepsOneFallbackAndNeverActivatesItWhileRendering() throws {
        var opened = 0
        var decisions: [Entry.Choice] = []
        let request = entry(.execution(.init(command: "echo native fixture", host: "gateway", nodeID: nil,
                                              cwd: nil, warningText: nil)), state: .unconfirmed)
        let host = Host(entry: request, onRespond: { _, choice in decisions.append(choice) }, onOpen: { opened += 1 })
        defer { host.close() }
        let scroll = try host.scrollView()
        let frames = host.footerFrames(below: host.frame(scroll))
        XCTAssertEqual(frames.count, 1)
        let fallback = try XCTUnwrap(frames.first)
        XCTAssertGreaterThan(fallback.width, 90)
        XCTAssertTrue(host.hostingView.bounds.contains(fallback))
        XCTAssertNotNil(try host.nativeText("Not provided by OpenClaw"))
        try assertNoKeyboardDecision(host)
        XCTAssertEqual(opened, 0)
        XCTAssertTrue(decisions.isEmpty)
        try host.captureIfRequested("05-openclaw-unconfirmed-en.png")
        // A hidden SwiftUI host has no virtual button AX tree. These checks
        // establish native layout and absence of a keyboard default, not a
        // real click or accessibility-activation callback.
    }

    func testNativeControlsStartPendingAndDisappearOnlyAfterActualDeadline() throws {
        var decisions: [Entry.Choice] = []
        let request = entry(.execution(.init(command: "echo deadline fixture", host: "gateway", nodeID: nil,
                                              cwd: "/fixture", warningText: nil)),
                            expiresAt: Date(timeIntervalSinceNow: 0.6))
        let host = Host(entry: request) { _, choice in decisions.append(choice) }
        defer { host.close() }
        let scroll = try host.scrollView()
        XCTAssertEqual(host.footerFrames(below: host.frame(scroll)).count, 3,
                       "A future deadline must not replace current wall time on the first render")
        RunLoop.current.run(until: request.expiresAt.addingTimeInterval(0.1))
        host.layout()
        XCTAssertEqual(host.footerFrames(below: host.frame(scroll)).count, 1,
                       "A mounted card must disable its decisions at expiry without waiting for a new coordinator snapshot")
        XCTAssertTrue(decisions.isEmpty)
    }

    private func assertScrollAndFixedFooter(host: Host, finalText: NSView, expectedControls: Int,
                                            file: StaticString = #filePath, line: UInt = #line) throws {
        let scroll = try host.scrollView()
        let document = try XCTUnwrap(scroll.documentView, file: file, line: line)
        let body = host.frame(scroll)
        let before = host.footerFrames(below: body)
        XCTAssertEqual(before.count, expectedControls, file: file, line: line)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentView.bounds.height * 2, file: file, line: line)
        for (index, rect) in before.enumerated() {
            XCTAssertTrue(host.hostingView.bounds.contains(rect), file: file, line: line)
            XCTAssertFalse(rect.intersects(body), file: file, line: line)
            XCTAssertFalse(before.dropFirst(index + 1).contains { rect.intersects($0) }, file: file, line: line)
        }
        let bottom = document.isFlipped
            ? max(0, document.bounds.maxY - scroll.contentView.bounds.height) : document.bounds.minY
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.layout()
        let after = host.footerFrames(below: body)
        XCTAssertEqual(after, before, "Footer controls must remain fixed when content scrolls", file: file, line: line)
        XCTAssertGreaterThan(host.frame(finalText).maxY, body.minY, file: file, line: line)
        XCTAssertLessThanOrEqual(host.frame(finalText).maxY, body.maxY + 1,
                                 "The last native content must be reachable", file: file, line: line)
    }

    private func assertNoKeyboardDecision(_ host: Host,
                                          file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertFalse(host.window.isVisible, file: file, line: line)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: host.window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36), file: file, line: line)
        XCTAssertFalse(host.window.performKeyEquivalent(with: event), file: file, line: line)
    }

    private func entry(_ content: Entry.Content, choices: Set<Entry.Choice> = [.once, .deny],
                       state: Entry.State = .pending, expiresAt: Date = Date(timeIntervalSinceNow: 60)) -> Entry {
        .init(identity: .init(kind: content.kind, nativeID: "isolated-layout-fixture", revision: "fixture-v1"),
              content: content, offeredChoices: choices, expiresAt: expiresAt, state: state)
    }

    @MainActor
    private final class Host {
        let window: NSWindow
        let hostingView: NSHostingView<AnyView>
        #if DEBUG
        private let previousBrandResourceDirectory: URL?
        #endif

        init(entry: Entry, textSize: IslandExpandedTextSize = .standard, onRespond: @escaping (OpenClawApprovalPresentationIdentity, Entry.Choice) -> Void,
             onOpen: @escaping () -> Void = {}) {
            _ = NSApplication.shared
            #if DEBUG
            previousBrandResourceDirectory = AgentBrand.resourceDirectoryOverride
            AgentBrand.resourceDirectoryOverride = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("IslandApp/Resources", isDirectory: true)
            #endif
            let size = NSSize(width: 420, height: 340)
            let content = LocalizedAppRoot(language: .english) {
                OpenClawApprovalSurface(entry: entry, contextTitle: "Local project · Native approval fixture",
                                        onRespond: onRespond, onOpenOpenClaw: onOpen)
                    .environment(\.islandExpandedTextSize, textSize)
                    .frame(width: 396)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.top, 8)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .background(Palette.notchBlack)
            }
            hostingView = NSHostingView(rootView: AnyView(content))
            hostingView.frame = NSRect(origin: .zero, size: size)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hostingView
            window.makeFirstResponder(hostingView)
            layout()
        }

        func layout() {
            hostingView.layoutSubtreeIfNeeded()
            hostingView.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
            hostingView.layoutSubtreeIfNeeded()
        }

        var nativeViews: [NSView] {
            var views = [hostingView as NSView]
            var index = 0
            while index < views.count {
                views.append(contentsOf: views[index].subviews)
                index += 1
            }
            return views
        }

        func nativeText(_ expected: String) throws -> NSView {
            try XCTUnwrap(nativeViews.first { view in
                let value = view.accessibilityValue()
                return (value as? String ?? (value as? NSAttributedString)?.string) == expected
            }, "Full native text must remain mounted")
        }

        func scrollView() throws -> NSScrollView {
            try XCTUnwrap(nativeViews.compactMap { $0 as? NSScrollView }.first)
        }

        func frame(_ view: NSView) -> NSRect { hostingView.convert(view.bounds, from: view) }

        func footerFrames(below body: NSRect) -> [NSRect] {
            var frames: [NSRect] = []
            for view in nativeViews {
                let rect = frame(view)
                guard rect.minY > body.maxY, rect.height >= 24, rect.height <= 40,
                      rect.width > 20, hostingView.bounds.contains(rect), !frames.contains(rect) else { continue }
                frames.append(rect)
            }
            return frames.sorted { $0.minX < $1.minX }
        }

        func captureIfRequested(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_OPENCLAW_SNAPSHOT_DIR"],
                  !path.isEmpty else { return }
            let disk = "/Volumes/T7 Shield"
            guard FileManager.default.fileExists(atPath: disk) else {
                XCTFail("T7 Shield must be mounted before writing fixture evidence")
                return
            }
            let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            guard directory.path.hasPrefix(disk + "/") else {
                XCTFail("Fixture evidence must stay on T7 Shield")
                return
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                XCTFail("Refusing to overwrite fixture evidence: \(destination.path)")
                return
            }
            layout()
            let bitmap = try XCTUnwrap(hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds))
            hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: destination, options: .atomic)
        }

        func close() {
            window.contentView = nil
            window.close()
            #if DEBUG
            AgentBrand.resourceDirectoryOverride = previousBrandResourceDirectory
            #endif
        }
    }
}
