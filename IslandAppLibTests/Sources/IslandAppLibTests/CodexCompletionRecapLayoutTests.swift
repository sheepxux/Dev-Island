import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Synthetic, hidden NSHostingView fixtures: never launch an Agent, change a
/// real preference, read a conversation or send a decision/navigation action.
@MainActor
final class CodexCompletionRecapLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)

    func testShortReplyFitsCompactlyWhileLongReplyAndCodeHaveBoundedScrollInBothSizes() throws {
        let short = "完整的合成短回复。"
        let code = "verify " + String(repeating: "--synthetic-argument ", count: 30) + "CODE_END"
        let long = "## 合成验证结果\n\n```sh\n\(code)\n```\n\n"
            + (1...25).map { "第 \($0) 项：这是用于版面验证的合成说明，所有内容都可以阅读和选择。" }.joined(separator: "\n\n")
            + "\n\nFINAL_REPLY_END"
        for size in IslandExpandedTextSize.allCases {
            let shortHost = try host(markdown: short, size: size)
            defer { shortHost.close() }
            let shortScroll = try XCTUnwrap(shortHost.verticalReader)
            XCTAssertLessThan(shortHost.frame(shortScroll).height, 100,
                              "One short reply must not reserve a 220-point empty reader")
            _ = try shortHost.nativeText(short)
            try shortHost.capture("01-synthetic-short-reply-zh-\(size.rawValue).png")

            let longHost = try host(markdown: long, size: size)
            defer { longHost.close() }
            let reader = try XCTUnwrap(longHost.verticalReader)
            XCTAssertEqual(longHost.frame(reader).height, 220, accuracy: 1)
            let document = try XCTUnwrap(reader.documentView)
            XCTAssertGreaterThan(document.frame.height, 440)
            let codeText = try longHost.nativeText(code)
            XCTAssertTrue(codeText.acceptsFirstResponder, "The complete long code remains selectable")
            let horizontal = try XCTUnwrap(longHost.scrollViews.first {
                guard let doc = $0.documentView else { return false }
                return doc.bounds.width > $0.contentView.bounds.width + 100
            })
            let codeDocument = try XCTUnwrap(horizontal.documentView)
            horizontal.contentView.scroll(to: NSPoint(
                x: codeDocument.bounds.maxX - horizontal.contentView.bounds.width, y: 0))
            horizontal.reflectScrolledClipView(horizontal.contentView)
            XCTAssertGreaterThan(horizontal.contentView.bounds.minX, 100)
            try longHost.capture("02-synthetic-long-reply-code-zh-\(size.rawValue).png")

            longHost.scrollToBottom(reader)
            let tail = try longHost.nativeText("FINAL_REPLY_END")
            XCTAssertTrue(longHost.frame(reader).insetBy(dx: -1, dy: -1).contains(longHost.frame(tail)),
                          "The final paragraph must be reachable inside the bounded reader")
            XCTAssertLessThanOrEqual(longHost.surfaceHeight, 315,
                                     "Disclosure, reader and full-reply footer fit without growing the island indefinitely")
            XCTAssertEqual(longHost.openCount, 0)
            XCTAssertFalse(longHost.window.isVisible)
            try longHost.capture("03-synthetic-long-reply-tail-zh-\(size.rawValue).png")
        }
    }

    func testTruncatedReplyShowsTheFallbackAndHidingClearsTheRenderedReader() throws {
        let fixture = try host(markdown: String(repeating: "合成最终回复。", count: 700), size: .larger)
        defer { fixture.close() }
        XCTAssertTrue(fixture.recap.isTruncated)
        let reader = try XCTUnwrap(fixture.verticalReader)
        fixture.scrollToBottom(reader)
        let notice = try fixture.nativeText("预览已缩短，请在 Codex 中查看完整回复。")
        XCTAssertTrue(fixture.frame(reader).insetBy(dx: -1, dy: -1).contains(fixture.frame(notice)))
        try fixture.capture("04-synthetic-truncated-reply-zh-larger.png")
        fixture.model.isLive = false
        fixture.layout()
        XCTAssertNil(fixture.verticalReader, "Hiding releases the expanded reading surface")
        fixture.model.isLive = true
        fixture.layout()
        XCTAssertNil(fixture.verticalReader, "Reopening must not reopen the old expanded reply")
        XCTAssertEqual(fixture.openCount, 0)
    }

    func testSeededDocumentKeepsItsMeasuredHeightAfterInitialIdentityReconciliation() throws {
        let long = (1...30).map { "合成段落 \($0)：检查首次内容测量不会被同一回复的初始化覆盖。" }.joined(separator: "\n\n")
        for size in IslandExpandedTextSize.allCases {
            let fixture = try host(markdown: long, size: size)
            defer { fixture.close() }
            let scroll = try XCTUnwrap(fixture.verticalReader)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertGreaterThan(document.bounds.height, 440)
            XCTAssertEqual(fixture.frame(scroll).height, 220, accuracy: 1)
            // A second ordinary layout leaves both content and identity
            // unchanged. No render completion should be needed to repair it.
            fixture.layout()
            XCTAssertEqual(fixture.frame(scroll).height, 220, accuracy: 1)
            XCTAssertEqual(fixture.openCount, 0)
            XCTAssertFalse(fixture.window.isVisible)
        }
    }

    // MARK: - Completion card height (contract v7.2.109)

    private var longReply: String {
        (1...30).map { "合成段落 \($0)：检查阅读区按设置的高度打开，更长的内容在里面滚动。" }.joined(separator: "\n\n")
            + "\n\nFINAL_REPLY_END"
    }

    func testTheReaderOpensToTheHeightTheOwnerSet() throws {
        for setting in [40, 90, 220, 300] as [CGFloat] {
            let fixture = try host(markdown: longReply, size: .standard, heightSetting: setting)
            defer { fixture.close() }
            let reader = try XCTUnwrap(fixture.verticalReader)
            XCTAssertEqual(fixture.frame(reader).height, setting, accuracy: 1, "at \(setting)")
            XCTAssertEqual(fixture.surfaceHeight - fixture.frame(reader).height,
                           IslandCompletionCardHeight.rest, accuracy: 1,
                           "the rows around the reader are what the limit counts with")
            fixture.scrollToBottom(reader)
            let tail = try fixture.nativeText("FINAL_REPLY_END")
            XCTAssertTrue(fixture.frame(reader).insetBy(dx: -1, dy: -1).contains(fixture.frame(tail)),
                          "at \(setting) the end of the reply is still reached by scrolling")
            XCTAssertEqual(fixture.openCount, 0)
            XCTAssertFalse(fixture.window.isVisible)
        }
    }

    func testAShortReplyKeepsItsOwnHeightWhateverTheSetting() throws {
        for setting in [40, 220, 300] as [CGFloat] {
            let fixture = try host(markdown: "完整的合成短回复。", size: .standard, heightSetting: setting)
            defer { fixture.close() }
            let reader = try XCTUnwrap(fixture.verticalReader)
            XCTAssertLessThanOrEqual(fixture.frame(reader).height, 44 + 1, "at \(setting)")
            XCTAssertGreaterThanOrEqual(fixture.frame(reader).height, min(setting, 44) - 1, "at \(setting)")
        }
    }

    func testInALowListTheOpenReplyStillFitsWhole() throws {
        let listHeight: CGFloat = 228
        let fixture = try host(markdown: longReply, size: .standard, heightSetting: 300, listHeight: listHeight)
        defer { fixture.close() }
        let reader = try XCTUnwrap(fixture.verticalReader)
        XCTAssertEqual(fixture.frame(reader).height,
                       IslandCompletionCardHeight.limit(setting: 300, listHeight: listHeight), accuracy: 1)
        XCTAssertLessThanOrEqual(fixture.surfaceHeight, listHeight - 4 + 1)
    }

    func testWriteTheReaderAtEachHeightWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_COMPLETION_CARD_HEIGHT_PATH"],
              !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_COMPLETION_CARD_HEIGHT_PATH to write the pictures.")
        }
        for setting in [40, 90, 220, 300] as [CGFloat] {
            let fixture = try host(markdown: longReply, size: .standard, heightSetting: setting)
            defer { fixture.close() }
            let bitmap = try XCTUnwrap(fixture.view.bitmapImageRepForCachingDisplay(in: fixture.view.bounds))
            fixture.view.cacheDisplay(in: fixture.view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: path + "-\(Int(setting)).png"))
        }
    }

    private func host(markdown: String, size: IslandExpandedTextSize,
                      heightSetting: CGFloat? = nil, listHeight: CGFloat? = nil) throws -> Host {
        let task = AgentTask(id: "synthetic-recap", source: "codex", title: "合成回复布局验证",
            status: .completed, createdAt: now.addingTimeInterval(-60), updatedAt: now, taskURL: "")
        let recap = try XCTUnwrap(CodexCompletionRecap(taskIdentity: task.identity, turnID: "synthetic-turn",
            markdown: markdown, completedAt: now))
        return Host(task: task, recap: recap, now: now, textSize: size,
                    heightSetting: heightSetting, listHeight: listHeight)
    }

    private final class Model: ObservableObject { @Published var isLive = true }
    private final class Measurement { var surfaceHeight: CGFloat = 0 }

    private struct Fixture: View {
        @ObservedObject var model: Model
        let task: AgentTask
        let recap: CodexCompletionRecap
        let now: Date
        let textSize: IslandExpandedTextSize
        /// Nil leaves the setting unset, as on a Mac where it was never moved.
        let heightSetting: CGFloat?
        let listHeight: CGFloat?
        let hostHeight: CGFloat
        let document: PlanMarkdownDocument
        let measurement: Measurement
        let onOpen: () -> Void
        var body: some View {
            LocalizedAppRoot(language: .simplifiedChinese) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("合成布局验证 · 非真实回复").font(.system(size: 10)).foregroundStyle(.gray)
                    CodexCompletionRecapSurface(task: task, recap: recap, isLive: model.isLive,
                        onOpen: onOpen, referenceDate: now, initialDocument: document)
                        .environment(\.islandExpandedTextSize, textSize)
                        .transformEnvironment(\.islandCompletionCardHeight) { value in
                            if let heightSetting { value = heightSetting }
                        }
                        .transformEnvironment(\.islandPanelListMaxHeight) { value in
                            if let listHeight { value = listHeight }
                        }
                        .frame(width: 396)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                                    measurement.surfaceHeight = size.height
                                }
                            }
                        }
                }
                .padding(12)
                .frame(width: 420, height: hostHeight, alignment: .top)
                .background(Palette.notchBlack)
            }
        }
    }

    @MainActor
    private final class Host {
        let window: NSWindow
        let view: NSHostingView<AnyView>
        let model = Model()
        let measurement = Measurement()
        let recap: CodexCompletionRecap
        var openCount = 0

        init(task: AgentTask, recap: CodexCompletionRecap, now: Date, textSize: IslandExpandedTextSize,
             heightSetting: CGFloat? = nil, listHeight: CGFloat? = nil) {
            _ = NSApplication.shared
            self.recap = recap
            // The fixture as it always was, taller only for a setting over
            // the 220 pt it was drawn for.
            let hostHeight = max(365, (heightSetting ?? 0) + 145)
            view = NSHostingView(rootView: AnyView(EmptyView()))
            view.frame = NSRect(x: 0, y: 0, width: 420, height: hostHeight)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: hostHeight),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view.rootView = AnyView(Fixture(model: model, task: task, recap: recap, now: now, textSize: textSize,
                heightSetting: heightSetting, listHeight: listHeight, hostHeight: hostHeight,
                document: CodexCompletionRecapPresentation.removingLinks(from: .render(recap.markdown)),
                measurement: measurement,
                onOpen: { [weak self] in self?.openCount += 1 }))
            window.contentView = view
            layout()
        }

        var nativeViews: [NSView] {
            func children(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
            return children(view)
        }
        var scrollViews: [NSScrollView] { nativeViews.compactMap { $0 as? NSScrollView } }
        var verticalReader: NSScrollView? { scrollViews.first { $0.hasVerticalScroller } }
        var surfaceHeight: CGFloat { measurement.surfaceHeight }
        func frame(_ child: NSView) -> CGRect { view.convert(child.bounds, from: child) }
        func nativeText(_ expected: String) throws -> NSView {
            try XCTUnwrap(nativeViews.first { child in
                let value = child.accessibilityValue()
                return (value as? String ?? (value as? NSAttributedString)?.string) == expected
            }, "The complete synthetic text must be available in its native selectable view")
        }
        func layout() {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            view.layoutSubtreeIfNeeded()
        }
        func scrollToBottom(_ scroll: NSScrollView) {
            guard let document = scroll.documentView else { return }
            let bottom = document.isFlipped
                ? max(document.bounds.minY, document.bounds.maxY - scroll.contentView.bounds.height)
                : document.bounds.minY
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
            layout()
        }
        func capture(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_CODEX_RECAP_SNAPSHOT_DIR"],
                  !path.isEmpty else { return }
            let volume = "/Volumes/T7 Shield"
            guard FileManager.default.fileExists(atPath: volume) else {
                return XCTFail("T7 Shield must be mounted before saving fixture evidence")
            }
            let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
            guard directory.path.hasPrefix(volume + "/") else { return XCTFail("Fixture evidence must stay on T7 Shield") }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: destination.path) else { return XCTFail("Refusing to overwrite fixture evidence") }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: destination, options: .atomic)
        }
        func close() { window.contentView = nil; window.close() }
    }
}
