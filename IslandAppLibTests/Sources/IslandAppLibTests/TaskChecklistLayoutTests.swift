import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// Hidden native hosts contain synthetic steps only; no real agent, settings,
/// navigation or approval action participates in this layout check.
@MainActor
final class TaskChecklistLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_158_400)

    func testExpandedStepStatesFitBothLanguagesAndReadingSizes() throws {
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for size in IslandExpandedTextSize.allCases {
                for status in [CodexTaskChecklist.Status.pending, .inProgress, .completed] {
                    let labels = language == .english
                        ? ["Inspect the interface", "Verify the changed behavior", "Summarize the result"]
                        : ["检查现有界面", "验证更改后的行为", "汇总验证结果"]
                    let fixture = try host(steps: labels.map { ($0, status) }, language: language, size: size)
                    defer { fixture.close() }
                    let scroll = try XCTUnwrap(fixture.verticalReader)
                    XCTAssertGreaterThan(fixture.frame(scroll).height, 36)
                    XCTAssertLessThan(fixture.frame(scroll).height, 180,
                                      "Three short steps should not reserve an empty 220-point reader")
                    XCTAssertLessThanOrEqual(fixture.surfaceHeight, 230)
                    for label in labels { _ = try fixture.nativeText(label) }
                    XCTAssertFalse(fixture.window.isVisible)
                    try fixture.capture("states-\(language.rawValue)-\(size.rawValue)-\(status.rawValue).png")
                }
            }
        }
    }

    func testMaximumStepCountAndLongBoundedTextScrollToLastStep() throws {
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            for size in IslandExpandedTextSize.allCases {
                let long = language == .english
                    ? String(repeating: "Synthetic bounded checklist text. ", count: 20)
                    : String(repeating: "合成的清单长文本只用于版面验证。", count: 30)
                var steps: [(String, CodexTaskChecklist.Status)] = [(long, .completed)]
                steps += (2...31).map { index in
                    (language == .english ? "Synthetic step \(index): verify the reported result without changing its state."
                        : "合成步骤 \(index)：验证已报告的结果，保持来源报告的状态。", index == 2 ? .inProgress : .pending)
                }
                steps.append(("SYNTHETIC_CHECKLIST_END", .pending))
                let fixture = try host(steps: steps, language: language, size: size)
                defer { fixture.close() }
                XCTAssertEqual(fixture.checklist.steps.count, 32)
                XCTAssertTrue(fixture.checklist.isTruncated)
                let scroll = try XCTUnwrap(fixture.verticalReader)
                XCTAssertEqual(fixture.frame(scroll).height, 220, accuracy: 1)
                let document = try XCTUnwrap(scroll.documentView)
                XCTAssertGreaterThan(document.bounds.height, 440)
                _ = try fixture.nativeText(TaskChecklistPresentation.displayText(fixture.checklist.steps[0]))
                XCTAssertLessThanOrEqual(fixture.surfaceHeight, 270,
                                         "Expanding a maximum checklist must not grow the island indefinitely")
                XCTAssertTrue(fixture.scrollViews.allSatisfy {
                    guard let document = $0.documentView else { return true }
                    return document.bounds.width <= $0.contentView.bounds.width + 1
                }, "Long step text wraps rather than introducing horizontal scrolling")
                try fixture.capture("long-top-\(language.rawValue)-\(size.rawValue).png")
                fixture.scrollToBottom(scroll)
                let tail = try fixture.nativeText("SYNTHETIC_CHECKLIST_END")
                XCTAssertTrue(fixture.frame(scroll).insetBy(dx: -1, dy: -1).contains(fixture.frame(tail)),
                              "The final step remains reachable in the bounded reader")
                try fixture.capture("long-tail-\(language.rawValue)-\(size.rawValue).png")
            }
        }
    }

    func testHiddenSurfaceCollapsesAndNeverReopensPreviousExpansion() throws {
        let fixture = try host(steps: [("Synthetic pending step", .pending)], language: .english, size: .larger)
        defer { fixture.close() }
        XCTAssertNotNil(fixture.verticalReader)
        fixture.model.isLive = false
        fixture.layout()
        XCTAssertNil(fixture.verticalReader)
        fixture.model.isLive = true
        fixture.layout()
        XCTAssertNil(fixture.verticalReader)
        XCTAssertFalse(fixture.window.isVisible)
    }

    private func host(steps: [(String, CodexTaskChecklist.Status)], language: DevIslandLanguage,
                      size: IslandExpandedTextSize) throws -> Host {
        let task = AgentTask(id: "synthetic-checklist", source: "codex", title: "Synthetic checklist layout",
            status: .running, createdAt: now.addingTimeInterval(-60), updatedAt: now, taskURL: "")
        let checklist = try XCTUnwrap(CodexTaskChecklist(taskIdentity: task.identity, turnID: "synthetic-turn",
            steps: steps.compactMap { CodexTaskChecklist.Step(text: $0.0, status: $0.1) }, updatedAt: now))
        return Host(task: task, checklist: checklist, language: language, size: size)
    }

    private final class Model: ObservableObject { @Published var isLive = true }
    private final class Measurement { var surfaceHeight: CGFloat = 0 }

    private struct Fixture: View {
        @ObservedObject var model: Model
        let task: AgentTask
        let checklist: CodexTaskChecklist
        let language: DevIslandLanguage
        let size: IslandExpandedTextSize
        let measurement: Measurement
        var body: some View {
            LocalizedAppRoot(language: language) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Synthetic layout fixture · 合成版面")
                        .font(Typo.islandMeta).foregroundStyle(Palette.textSecondary)
                    TaskChecklistView(task: task, checklist: checklist, isLive: model.isLive, initiallyExpanded: true)
                        .environment(\.islandExpandedTextSize, size)
                        .frame(width: 396)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.onChange(of: geometry.size, initial: true) { _, value in
                                    measurement.surfaceHeight = value.height
                                }
                            }
                        }
                }
                .padding(12)
                .frame(width: 420, height: 310, alignment: .top)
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
        let checklist: CodexTaskChecklist

        init(task: AgentTask, checklist: CodexTaskChecklist, language: DevIslandLanguage, size: IslandExpandedTextSize) {
            _ = NSApplication.shared
            self.checklist = checklist
            view = NSHostingView(rootView: AnyView(EmptyView()))
            view.frame = NSRect(x: 0, y: 0, width: 420, height: 310)
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: 310),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view.rootView = AnyView(Fixture(model: model, task: task, checklist: checklist,
                language: language, size: size, measurement: measurement))
            window.contentView = view
            layout()
        }

        var nativeViews: [NSView] {
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            return descendants(view)
        }
        var scrollViews: [NSScrollView] { nativeViews.compactMap { $0 as? NSScrollView } }
        var verticalReader: NSScrollView? { scrollViews.first { $0.hasVerticalScroller } }
        var surfaceHeight: CGFloat { measurement.surfaceHeight }
        func frame(_ child: NSView) -> CGRect { view.convert(child.bounds, from: child) }
        func nativeText(_ expected: String) throws -> NSView {
            try XCTUnwrap(nativeViews.first { child in
                let value = child.accessibilityValue()
                return (value as? String ?? (value as? NSAttributedString)?.string) == expected
            }, "The complete synthetic step text remains available in its native selectable view")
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
                ? max(document.bounds.minY, document.bounds.maxY - scroll.contentView.bounds.height) : document.bounds.minY
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
            layout()
        }
        func capture(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_CHECKLIST_SNAPSHOT_DIR"], !path.isEmpty else { return }
            let volume = "/Volumes/T7 Shield"
            let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
            guard FileManager.default.fileExists(atPath: volume), directory.path.hasPrefix(volume + "/") else {
                return XCTFail("Fixture evidence requires mounted T7 Shield")
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: file.path) else { return XCTFail("Refusing to overwrite fixture evidence") }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file, options: .atomic)
        }
        func close() { window.contentView = nil; window.close() }
    }
}
