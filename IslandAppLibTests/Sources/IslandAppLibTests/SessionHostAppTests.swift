import AppKit
import SwiftUI
import XCTest
import IslandCore
@testable import IslandAppLib

/// The right end of a session card (contract v7.2.107): the icon of the
/// terminal or app the session runs in, and the Agent's name only where the
/// row has no mark of the Agent.
/// Render-only hosts: no window is shown.
@MainActor
final class SessionHostAppTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var previousLogos: URL?

    override func setUp() {
        super.setUp()
        previousLogos = AgentBrand.resourceDirectoryOverride
        AgentBrand.resourceDirectoryOverride = root.appendingPathComponent("IslandApp/Resources")
    }

    override func tearDown() {
        SessionHostApps.lookupOverride = nil
        AgentBrand.resourceDirectoryOverride = previousLogos
        super.tearDown()
    }

    // MARK: - Which app

    func testTheReportedTerminalIsTheHost() throws {
        let ghostty = try XCTUnwrap(SessionJumpContext(terminalBundleIdentifier: "com.mitchellh.ghostty"))
        XCTAssertEqual(SessionHostApp.bundleIdentifier(source: "claude-code", jumpContext: ghostty,
                                                       isInstalled: { _ in true }),
                       "com.mitchellh.ghostty")
        // Also for an Agent with a desktop app of its own: the session said
        // where it is.
        XCTAssertEqual(SessionHostApp.bundleIdentifier(source: "codex", jumpContext: ghostty,
                                                       isInstalled: { _ in true }),
                       "com.mitchellh.ghostty")
    }

    func testATerminalThatIsNotOnThisMacGivesNoHostRatherThanAnotherApp() throws {
        let gone = try XCTUnwrap(SessionJumpContext(terminalBundleIdentifier: "com.example.gone"))
        XCTAssertNil(SessionHostApp.bundleIdentifier(source: "codex", jumpContext: gone,
                                                     isInstalled: { $0 == "com.openai.codex" }),
                     "the Agent's own app is not where this session is")
    }

    func testASessionThatReportedNoTerminalHasAHostOnlyIfItsAgentNeverRunsInOne() {
        // Cursor's sessions are in Cursor.
        XCTAssertEqual(SessionHostApp.bundleIdentifier(source: "cursor", jumpContext: nil,
                                                       isInstalled: { _ in true }),
                       "com.todesktop.230313mzl4w4u92")
        XCTAssertNil(SessionHostApp.bundleIdentifier(source: "cursor", jumpContext: nil,
                                                     isInstalled: { _ in false }))
        // Codex has a desktop app and a command line: which of the two a
        // session is in is not known, so nothing is claimed.
        XCTAssertNil(SessionHostApp.bundleIdentifier(source: "codex", jumpContext: nil,
                                                     isInstalled: { _ in true }))
        XCTAssertNil(SessionHostApp.bundleIdentifier(source: "claude-code", jumpContext: nil,
                                                     isInstalled: { _ in true }))
        XCTAssertNil(SessionHostApp.bundleIdentifier(source: "no-such-agent", jumpContext: nil,
                                                     isInstalled: { _ in true }))
    }

    // MARK: - Looking it up

    func testAnAppIsLookedUpOnceAndAMissingOneAgainAfterAMinute() {
        var asked: [String] = []
        SessionHostApps.lookupOverride = { identifier in
            asked.append(identifier)
            return identifier == "com.example.here" ? self.app(identifier, name: "Here") : nil
        }
        for second in 0..<30 {
            let at = now.addingTimeInterval(Double(second))
            XCTAssertEqual(SessionHostApps.app(bundleIdentifier: "com.example.here", now: at)?.name, "Here")
            XCTAssertNil(SessionHostApps.app(bundleIdentifier: "com.example.gone", now: at))
        }
        XCTAssertEqual(asked, ["com.example.here", "com.example.gone"])
        let later = now.addingTimeInterval(SessionHostApps.missRetryInterval + 1)
        XCTAssertNil(SessionHostApps.app(bundleIdentifier: "com.example.gone", now: later))
        XCTAssertNotNil(SessionHostApps.app(bundleIdentifier: "com.example.here", now: later))
        XCTAssertEqual(asked, ["com.example.here", "com.example.gone", "com.example.gone"],
                       "the missing app may have been installed; the found one is not asked for again")
    }

    func testTheHostOfASessionComesWithItsNameAndIcon() throws {
        SessionHostApps.lookupOverride = { $0 == "com.apple.Terminal" ? self.app($0, name: "Terminal") : nil }
        let terminal = try XCTUnwrap(SessionJumpContext(terminalBundleIdentifier: "com.apple.Terminal"))
        let host = try XCTUnwrap(SessionHostApps.host(source: "claude-code", jumpContext: terminal, now: now))
        XCTAssertEqual(host.bundleIdentifier, "com.apple.Terminal")
        XCTAssertEqual(host.name, "Terminal")
        XCTAssertNil(SessionHostApps.host(source: "claude-code", jumpContext: nil, now: now))
    }

    func testTheNameIsFindersWithoutTheExtension() {
        XCTAssertEqual(SessionHostApps.displayName(of: URL(fileURLWithPath: "/nowhere/Some Terminal.app")),
                       "Some Terminal")
        XCTAssertEqual(SessionHostApps.displayName(of: URL(fileURLWithPath: "/nowhere/Tool")), "Tool")
    }

    // MARK: - Where the Agent's name is written

    func testTheAgentsNameIsWrittenOnlyWhereTheRowHasNoMarkOfIt() {
        XCTAssertFalse(TaskCardPresentation.namesAgent(restsOnOneLine: false, hasLogo: true),
                       "the tile is the Agent's mark")
        XCTAssertTrue(TaskCardPresentation.namesAgent(restsOnOneLine: true, hasLogo: true),
                      "a row at rest has a dot for a tile")
        XCTAssertTrue(TaskCardPresentation.namesAgent(restsOnOneLine: false, hasLogo: false),
                      "a monogram is not a mark anyone knows")
        XCTAssertTrue(TaskCardPresentation.namesAgent(restsOnOneLine: true, hasLogo: false))
    }

    // MARK: - On the card

    func testAFullCardHasNoAgentLabelAndARowAtRestKeepsIt() throws {
        XCTAssertNotNil(AgentBrand.logo(for: "codex"), "the test needs the Agent's logo")
        SessionHostApps.lookupOverride = { _ in nil }
        let working = task("working", status: .running)
        // Left of the time capsule, level with the first line: where the
        // label was.
        let labelArea = NSRect(x: 300, y: 8, width: 72, height: 18)
        XCTAssertFalse(try drawsAnything(in: labelArea) {
            TaskCard(task: working, now: self.now, isLive: false, onTap: {})
        }, "a card with the Agent's tile does not write its name again")
        XCTAssertTrue(try drawsAnything(in: labelArea) {
            TaskCard(task: self.task("unknown", source: "some-new-agent", status: .running),
                     now: self.now, isLive: false, onTap: {})
        }, "an Agent without a logo keeps its name")
        XCTAssertTrue(try drawsAnything(in: NSRect(x: 300, y: 11, width: 72, height: 18)) {
            TaskCard(task: self.task("rest", status: .completed), now: self.now, isLive: false,
                     restsOnOneLine: true, onTap: {})
        }, "a row at rest has no tile, so the name stays")
    }

    func testTheHostsIconIsDrawnBesideTheTimeAndTheSwitchTakesItAway() throws {
        SessionHostApps.lookupOverride = { $0 == "com.apple.Terminal" ? self.app($0, name: "Terminal") : nil }
        let terminal = try XCTUnwrap(SessionJumpContext(terminalBundleIdentifier: "com.apple.Terminal"))
        let hosted = task("hosted", status: .running, jumpContext: terminal)
        let unhosted = task("hosted", status: .running)
        let shown = try picture { TaskCard(task: hosted, now: self.now, isLive: false, onTap: {}) }
        let without = try picture { TaskCard(task: unhosted, now: self.now, isLive: false, onTap: {}) }
        XCTAssertNotEqual(shown, without, "the icon is drawn")

        var details = IslandSessionCardDetails.standard
        details.showsTerminal = false
        XCTAssertEqual(try picture(details) {
            TaskCard(task: hosted, now: self.now, isLive: false, onTap: {})
        }, without, "switched off, the card is one whose session reported no terminal")
    }

    func testTheSwitchIsStoredUnderItsOwnKeyAndOnByDefault() throws {
        let suite = "SessionHostAppTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(IslandSessionCardDetails.stored(in: defaults).showsTerminal)
        defaults.set(false, forKey: IslandSessionCardDetails.terminalKey)
        let stored = IslandSessionCardDetails.stored(in: defaults)
        XCTAssertFalse(stored.showsTerminal)
        var expected = IslandSessionCardDetails.standard
        expected.showsTerminal = false
        XCTAssertEqual(stored, expected, "only that one")
        XCTAssertEqual(IslandSessionCardDetails.terminalKey, "island.sessionCard.showTerminal")
    }

    /// Writes real cards with this Mac's own apps when asked, for looking
    /// at; otherwise skipped.
    func testWriteThePictureWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["DEV_ISLAND_SESSION_HOST_PATH"], !path.isEmpty else {
            throw XCTSkip("Set DEV_ISLAND_SESSION_HOST_PATH.")
        }
        SessionHostApps.lookupOverride = nil
        let hosts = ["com.apple.Terminal", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                     "com.anthropic.claudefordesktop"]
        let title = try XCTUnwrap(AgentSessionTitle(named: "Fix the login page"))
        var cards: [AnyView] = []
        for (index, identifier) in hosts.enumerated() {
            var card = task("picture-\(index)", source: index == 3 ? "claude-code" : "codex",
                            title: "web-app", status: index == 1 ? .completed : .running,
                            jumpContext: SessionJumpContext(terminalBundleIdentifier: identifier),
                            sessionTitle: title)
            if index == 0 {
                card.currentActivity = AgentToolActivity(tool: "Edit", subject: "login.tsx", detail: nil,
                                                         stage: .started)
            }
            cards.append(AnyView(TaskCard(task: card, now: now, isLive: false, namesProject: true,
                                          isUnread: index == 1, onTap: {})))
        }
        cards.append(AnyView(TaskCard(
            task: task("rest", title: "web-app", status: .completed,
                       jumpContext: SessionJumpContext(terminalBundleIdentifier: "com.mitchellh.ghostty"),
                       sessionTitle: title),
            now: now, isLive: false, namesProject: true, restsOnOneLine: true, onTap: {})))
        cards.append(AnyView(TaskCard(task: task("none", title: "web-app", status: .running, sessionTitle: title),
                                      now: now, isLive: false, namesProject: true, onTap: {})))
        let sheet = LocalizedAppRoot(language: .english) {
            VStack(spacing: 4) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in card }
            }
            .padding(10)
            .frame(width: 460)
            .background(Color.black)
        }
        let host = NSHostingView(rootView: sheet)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    // MARK: - Helpers

    private func task(_ id: String, source: String = "codex", title: String = "workspace", status: TaskStatus,
                      jumpContext: SessionJumpContext? = nil, sessionTitle: AgentSessionTitle? = nil) -> AgentTask {
        AgentTask(id: id, source: source, title: title, status: status,
                  createdAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-60),
                  taskURL: "https://devisland.app/test/\(id)", jumpContext: jumpContext,
                  sessionTitle: sessionTitle)
    }

    /// A stand-in app whose icon is a plain green square.
    private func app(_ identifier: String, name: String) -> SessionHostApp {
        let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.systemGreen.setFill()
            rect.fill()
            return true
        }
        return SessionHostApp(bundleIdentifier: identifier, name: name, icon: icon)
    }

    private func bitmap(_ details: IslandSessionCardDetails = .standard,
                        @ViewBuilder _ card: () -> some View) throws -> NSBitmapImageRep {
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
        return bitmap
    }

    /// The card's pixels on black, 420 pt wide.
    private func picture(_ details: IslandSessionCardDetails = .standard,
                         @ViewBuilder _ card: () -> some View) throws -> Data {
        try XCTUnwrap(try bitmap(details, card).tiffRepresentation)
    }

    /// Whether anything but the black behind the card is drawn in `area`
    /// (points, from the card's top left).
    private func drawsAnything(in area: NSRect, @ViewBuilder _ card: () -> some View) throws -> Bool {
        let bitmap = try bitmap(.standard, card)
        let scale = CGFloat(bitmap.pixelsWide) / 420
        for y in Int(area.minY * scale)..<Int(area.maxY * scale) {
            for x in Int(area.minX * scale)..<Int(area.maxX * scale) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.redComponent + color.greenComponent + color.blueComponent > 0.12 { return true }
            }
        }
        return false
    }
}
