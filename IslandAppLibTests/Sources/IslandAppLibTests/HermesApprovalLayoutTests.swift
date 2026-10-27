import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Renders only our own offscreen host. No native Hermes process, global key
/// event, system screenshot, or permission response is involved.
@MainActor
final class HermesApprovalLayoutTests: XCTestCase {
    func testLongNativeCommandScrollsWithoutMovingDecisionButtons() throws {
        var decisions: [HermesNativeApprovalChoice] = []
        let request = fixture(state: .pending)
        let host = HostedApproval(entry: request, textSize: .larger, onRespond: { decisions.append($0) })
        defer { host.close() }
        try host.captureIfRequested("01-hermes-approval-long-command-top-zh.png")

        let command = try host.nativeText(request.command)
        let detail = try host.nativeText(request.detail)
        let scroll = try XCTUnwrap(host.nativeViews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        let bodyFrame = host.hostingView.convert(scroll.bounds, from: scroll)
        let footerFrames = host.footerFrames(below: bodyFrame)

        XCTAssertEqual(footerFrames.count, 3, "Open Hermes, Deny and Allow once must all have native footer frames")
        XCTAssertEqual(host.text(command), request.command, "The native command must remain complete, including its final argument")
        XCTAssertEqual(host.text(detail), request.detail, "Multi-line native detail must remain complete")
        XCTAssertTrue(command.acceptsFirstResponder, "Full command text retains its native selection surface")
        XCTAssertGreaterThan(document.frame.height, scroll.contentView.bounds.height * 2,
                             "Long content belongs to the scroll document, not a truncated Text")
        for frame in footerFrames {
            assertVisible(frame, in: host)
            XCTAssertFalse(frame.intersects(bodyFrame), "The action footer must remain outside the scrolling command")
        }
        for (index, frame) in footerFrames.enumerated() {
            XCTAssertFalse(footerFrames.dropFirst(index + 1).contains { frame.intersects($0) })
        }
        XCTAssertFalse(host.window.isVisible, "The test must never show or activate a real window")

        // A normal keyboard equivalent cannot decide a Hermes approval.
        let commandReturn = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: host.window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(host.window.performKeyEquivalent(with: commandReturn))
        XCTAssertTrue(decisions.isEmpty)

        let bottom = document.isFlipped
            ? max(0, document.bounds.maxY - scroll.contentView.bounds.height) : document.bounds.minY
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.layout()
        let afterFrames = host.footerFrames(below: bodyFrame)
        XCTAssertEqual(afterFrames.count, footerFrames.count)
        for (after, before) in zip(afterFrames, footerFrames) {
            XCTAssertEqual(after.minY, before.minY, accuracy: 1)
            XCTAssertEqual(after.height, before.height, accuracy: 1)
            assertVisible(after, in: host)
        }
        XCTAssertTrue(host.text(command)?.contains("HERMES_FULL_COMMAND_END") == true)
        XCTAssertGreaterThan(host.frame(command).maxY, bodyFrame.minY)
        XCTAssertLessThanOrEqual(host.frame(command).maxY, bodyFrame.maxY + 1,
                                 "Scrolling to the end must reveal the final command argument")
        try host.captureIfRequested("02-hermes-approval-long-command-tail-zh.png")
    }

    func testUnknownReceiptKeepsOneVisibleNativeFallbackControl() throws {
        var opened = 0
        var decisions: [HermesNativeApprovalChoice] = []
        let host = HostedApproval(entry: fixture(state: .unconfirmed),
                                  onRespond: { decisions.append($0) }, onOpen: { opened += 1 })
        defer { host.close() }
        try host.captureIfRequested("03-hermes-approval-unconfirmed-zh.png")
        let scroll = try XCTUnwrap(host.nativeViews.compactMap { $0 as? NSScrollView }.first)
        let footerFrames = host.footerFrames(below: host.frame(scroll))
        XCTAssertEqual(footerFrames.count, 1, "Unknown outcomes retain only the native fallback control")
        let openFrame = try XCTUnwrap(footerFrames.first)
        assertVisible(openFrame, in: host)
        XCTAssertGreaterThan(openFrame.width, 70)
        XCTAssertEqual(opened, 0, "Merely displaying the fallback cannot activate Hermes")
        XCTAssertTrue(decisions.isEmpty)
        // SwiftUI does not expose its virtual button AX tree in a hidden host.
        // Native layout and the snapshot prove visibility; this fixture does
        // not claim to verify a click or accessibility activation callback.
    }

    private func assertVisible(_ frame: NSRect, in host: HostedApproval,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(frame.width, 20, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.height, 24, file: file, line: line)
        XCTAssertTrue(host.hostingView.bounds.insetBy(dx: -1, dy: -1).contains(frame),
                      "Action frame \(frame) exceeds the island's \(host.hostingView.bounds)", file: file, line: line)
    }

    private func fixture(state: HermesNativeApprovalState) -> HermesNativeApprovalEntry {
        let command = (["python3 tools/verify_observer.py \\"] + (1...24).map {
            "  --check 'fixtures/待审批命令/第\($0)项/包含空格的本地目录.json' \\"
        } + ["  --final-marker HERMES_FULL_COMMAND_END"]).joined(separator: "\n")
        let detail = """
        Hermes 请求运行以下验证命令，请先阅读完整内容。
        这是一段多行中文原生说明：命令参数、文件路径和最后一项都必须能查看，不能为了卡片高度省略。
        仅允许本次只针对当前请求；拒绝会把拒绝回复发给同一请求。
        """
        return .init(id: "layout-fixture", revision: "native-command-v1",
                     taskIdentity: .init(source: "hermes", id: "fixture-session"),
                     command: command, detail: detail, choices: [.once, .deny], state: state)
    }

    @MainActor
    private final class HostedApproval {
        let window: NSWindow
        let hostingView: NSHostingView<AnyView>
        #if DEBUG
        private let previousBrandResourceDirectory: URL?
        #endif

        init(entry: HermesNativeApprovalEntry,
             textSize: IslandExpandedTextSize = .standard,
             onRespond: @escaping (HermesNativeApprovalChoice) -> Void,
             onOpen: @escaping () -> Void = {}) {
            _ = NSApplication.shared
            #if DEBUG
            previousBrandResourceDirectory = AgentBrand.resourceDirectoryOverride
            AgentBrand.resourceDirectoryOverride = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("IslandApp/Resources", isDirectory: true)
            #endif
            let size = NSSize(width: 420, height: 320)
            let content = LocalizedAppRoot(language: .simplifiedChinese) {
                HermesApprovalSurface(entry: entry, contextTitle: "本地项目 · Hermes 原生审批布局验证",
                                      onRespond: onRespond, onOpenHermes: onOpen)
                    .environment(\.islandExpandedTextSize, textSize)
                    .frame(width: 396)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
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
            var result = [hostingView as NSView]
            var index = 0
            while index < result.count {
                result.append(contentsOf: result[index].subviews)
                index += 1
            }
            return result
        }

        func nativeText(_ expected: String) throws -> NSView {
            try XCTUnwrap(nativeViews.first { text($0) == expected }, "Complete native text must be mounted")
        }

        func frame(_ view: NSView) -> NSRect { hostingView.convert(view.bounds, from: view) }

        func text(_ view: NSView) -> String? {
            if let value = view.accessibilityValue() as? String { return value }
            return (view.accessibilityValue() as? NSAttributedString)?.string
        }

        /// SwiftUI mounts AppKit focus surfaces for its buttons even without
        /// exposing virtual AX buttons. Measure their actual footer rectangles
        /// through NSView geometry; no private SwiftUI class names are used.
        func footerFrames(below body: NSRect) -> [NSRect] {
            var frames: [NSRect] = []
            for view in nativeViews {
                let rect = frame(view)
                guard rect.minY > body.maxY, rect.height >= 24, rect.height <= 40,
                      rect.width > 20, hostingView.bounds.contains(rect),
                      !frames.contains(rect) else { continue }
                frames.append(rect)
            }
            return frames.sorted { $0.minX < $1.minX }
        }

        func captureIfRequested(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_HERMES_SNAPSHOT_DIR"],
                  !path.isEmpty else { return }
            let disk = "/Volumes/T7 Shield"
            guard FileManager.default.fileExists(atPath: disk) else {
                XCTFail("T7 Shield must be mounted before saving fixture snapshots")
                return
            }
            let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            guard directory.path.hasPrefix(disk + "/") else {
                XCTFail("Fixture snapshots must be saved on T7 Shield")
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
