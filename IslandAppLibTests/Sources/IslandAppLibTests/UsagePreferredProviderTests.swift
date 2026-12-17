import AppKit
import IslandCore
import SwiftUI
import XCTest
@testable import IslandAppLib

/// Usage & Limits › "Provider Shown First" (contract v7.2.115): the
/// provider that stands first in the usage strip and that the collapsed
/// island shows. Automatic is what Dev Island did before the choice.
@MainActor
final class UsagePreferredProviderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ kind: AgentUsageWindow.Kind, _ used: Double, minutes: Int) throws -> AgentUsageWindow {
        try XCTUnwrap(AgentUsageWindow(kind: kind, usedPercent: used, durationMinutes: minutes,
                                       resetsAt: now.addingTimeInterval(3_600)))
    }

    private func snapshot(_ provider: AgentUsageSnapshot.Provider, _ short: Double,
                          _ long: Double) throws -> AgentUsageSnapshot {
        try XCTUnwrap(AgentUsageSnapshot(provider: provider, observedAt: now.addingTimeInterval(-60),
                                         windows: [try window(.primary, short, minutes: 300),
                                                   try window(.secondary, long, minutes: 10_080)]))
    }

    private func reading(_ provider: AgentUsageSnapshot.Provider, _ name: String, _ short: Double,
                         _ long: Double) throws -> IslandBarUsage.Reading {
        IslandBarUsage.Reading(source: provider.rawValue, name: name,
                               snapshot: try snapshot(provider, short, long), referenceDate: now)
    }

    private func readings() throws -> [IslandBarUsage.Reading] {
        [try reading(.codex, "Codex", 10, 31), try reading(.claudeCode, "Claude Code", 3, 14),
         try reading(.antigravity, "Antigravity", 3, 1)]
    }

    private func shown(_ readings: [IslandBarUsage.Reading], preferred: UsagePreferredProvider,
                       active: String? = nil) -> IslandBarUsage? {
        IslandBarUsage.shown(isOn: true, state: .running, readings: readings, threshold: 80,
                             activeSource: active, preferredSource: preferred.source)
    }

    // MARK: - The preference

    func testAutomaticIsTheDefaultAndAnUnknownValueReadsAsIt() throws {
        XCTAssertEqual(UsagePreferredProvider.defaultValue, .automatic)
        XCTAssertEqual(UsagePreferredProvider.preferenceKey, "devIsland.usage.preferredProvider")
        XCTAssertEqual(UsagePreferredProvider.allCases, [.automatic, .codex, .claudeCode, .antigravity])
        XCTAssertEqual(UsagePreferredProvider.stored(nil), .automatic)
        XCTAssertEqual(UsagePreferredProvider.stored("nonsense"), .automatic)
        XCTAssertEqual(UsagePreferredProvider.stored("claude-code"), .claudeCode)

        let suite = "UsagePreferredProviderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UsagePreferredProvider.current(in: defaults), .automatic, "nothing stored")
        UsagePreferences.registerDefaults(in: defaults)
        XCTAssertEqual(UsagePreferredProvider.current(in: defaults), .automatic, "the registered default")
        defaults.set(UsagePreferredProvider.antigravity.rawValue, forKey: UsagePreferredProvider.preferenceKey)
        XCTAssertEqual(UsagePreferredProvider.current(in: defaults), .antigravity)
        defaults.set(7, forKey: UsagePreferredProvider.preferenceKey)
        XCTAssertEqual(UsagePreferredProvider.current(in: defaults), .automatic, "a value of the wrong kind")
    }

    /// The stored values are the Agents' source ids, which are also the
    /// usage providers' own: nothing is translated between the two.
    func testEachChoiceNamesItsProvidersSource() {
        XCTAssertNil(UsagePreferredProvider.automatic.source)
        XCTAssertNil(UsagePreferredProvider.automatic.providerName)
        XCTAssertEqual(UsagePreferredProvider.codex.source, AgentUsageSnapshot.Provider.codex.rawValue)
        XCTAssertEqual(UsagePreferredProvider.claudeCode.source, AgentUsageSnapshot.Provider.claudeCode.rawValue)
        XCTAssertEqual(UsagePreferredProvider.antigravity.source, AgentUsageSnapshot.Provider.antigravity.rawValue)
        XCTAssertEqual(UsagePreferredProvider.allCases.compactMap(\.providerName),
                       ["Codex", "Claude Code", "Antigravity"])
    }

    func testSettingsOffersAutomaticAndTheProvidersThatAreOn() {
        let two = UsagePreferredProvider.sources(codex: true, claudeCode: false, antigravity: true)
        XCTAssertEqual(two, ["codex", "antigravity"])
        XCTAssertEqual(UsagePreferredProvider.choices(among: two), [.automatic, .codex, .antigravity])
        XCTAssertEqual(UsagePreferredProvider.choices(among: []), [.automatic])
        XCTAssertEqual(UsagePreferredProvider.sources(codex: true, claudeCode: true, antigravity: true),
                       ["codex", "claude-code", "antigravity"])
    }

    /// A provider whose usage was turned off leads nothing: the choice
    /// reads as automatic, and counts again when the provider is back.
    func testAChoiceWhoseProviderIsOffReadsAsAutomatic() {
        XCTAssertEqual(UsagePreferredProvider.claudeCode.effective(among: ["codex", "antigravity"]), .automatic)
        XCTAssertEqual(UsagePreferredProvider.claudeCode.effective(among: ["codex", "claude-code"]), .claudeCode)
        XCTAssertEqual(UsagePreferredProvider.automatic.effective(among: ["codex"]), .automatic)
    }

    // MARK: - The order of the strip

    func testTheChosenProviderStandsFirstAndTheOthersKeepTheirOrder() {
        let sources = ["codex", "claude-code", "antigravity"]
        func order(_ choice: UsagePreferredProvider, _ list: [String] = sources) -> [String] {
            choice.ordered(list) { $0 }
        }
        XCTAssertEqual(order(.automatic), sources)
        XCTAssertEqual(order(.codex), sources)
        XCTAssertEqual(order(.claudeCode), ["claude-code", "codex", "antigravity"])
        XCTAssertEqual(order(.antigravity), ["antigravity", "codex", "claude-code"])
        XCTAssertEqual(order(.claudeCode, ["codex", "antigravity"]), ["codex", "antigravity"],
                       "a provider that is not listed moves nothing")
        XCTAssertEqual(order(.antigravity, []), [])
    }

    /// Drawn: choosing the last provider gives the strip that listing it
    /// first gives, and automatic leaves the strip as it was.
    func testTheStripIsDrawnInThatOrder() throws {
        let codex = try provider(.codex, "Codex", 10, 31)
        let claude = try provider(.claudeCode, "Claude Code", 3, 14)
        let antigravity = try provider(.antigravity, "Antigravity", 44, 1)

        let usual = try strip([codex, claude, antigravity], preferred: .automatic)
        let chosen = try strip([codex, claude, antigravity], preferred: .antigravity)
        let listedFirst = try strip([antigravity, codex, claude], preferred: .automatic)
        XCTAssertGreaterThan(try ink(usual), 200, "the strip was drawn")
        XCTAssertEqual(chosen.representation(using: .png, properties: [:]),
                       listedFirst.representation(using: .png, properties: [:]))
        XCTAssertNotEqual(chosen.representation(using: .png, properties: [:]),
                          usual.representation(using: .png, properties: [:]))
        XCTAssertEqual(try strip([codex, claude, antigravity], preferred: .codex)
                        .representation(using: .png, properties: [:]),
                       usual.representation(using: .png, properties: [:]),
                       "the first provider chosen changes nothing")
    }

    /// Where there is room for one provider only, it is the chosen one.
    func testANarrowStripKeepsTheChosenProvider() throws {
        let codex = try provider(.codex, "Codex", 10, 31)
        let claude = try provider(.claudeCode, "Claude Code", 3, 14)
        // Room for one provider with its countdowns, not for two.
        let narrow: CGFloat = 240
        let both = try strip([codex, claude], preferred: .claudeCode, width: narrow)
        let alone = try strip([claude], preferred: .automatic, width: narrow)
        let other = try strip([codex], preferred: .automatic, width: narrow)
        XCTAssertGreaterThan(try ink(alone), 100)
        XCTAssertEqual(both.representation(using: .png, properties: [:]),
                       alone.representation(using: .png, properties: [:]))
        XCTAssertNotEqual(both.representation(using: .png, properties: [:]),
                          other.representation(using: .png, properties: [:]))
    }

    // MARK: - Settings

    /// The row in both languages at the Settings window's width: the menu
    /// keeps its place at the right and the explanation wraps under the
    /// title instead of pushing the row wider.
    func testTheSettingsRowFitsInBothLanguages() throws {
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let size = NSSize(width: 560, height: 150)
            let host = NSHostingView(rootView: LocalizedAppRoot(language: language) {
                Form {
                    Section { UsagePreferredProviderRow(sources: ["codex", "claude-code", "antigravity"]) }
                }
                .formStyle(.grouped)
                .frame(width: size.width, height: size.height)
            })
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered,
                                  defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer {
                window.contentView = nil
                window.close()
            }
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            XCTAssertFalse(window.isVisible)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let directory = ProcessInfo.processInfo.environment["DEV_ISLAND_VISUAL_SNAPSHOT_DIR"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("settings-row-\(language.rawValue).png"))
            }
            // SwiftUI draws the grouped row itself (there is no native
            // pop-up to ask), so the check is on what was drawn: text at
            // the leading end, the chosen value at the trailing end, and
            // nothing running off either side.
            let scale = CGFloat(bitmap.pixelsWide) / size.width
            func dark(_ columns: Range<CGFloat>) throws -> Int {
                var count = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in Int(columns.lowerBound * scale)..<Int(columns.upperBound * scale) {
                        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                        if color.redComponent + color.greenComponent + color.blueComponent < 1.5 { count += 1 }
                    }
                }
                return count
            }
            XCTAssertGreaterThan(try dark(20..<300), 400, "\(language): the title and what it does")
            XCTAssertGreaterThan(try dark(420..<540), 40, "\(language): the chosen value")
            XCTAssertEqual(try dark(0..<12), 0, "\(language): nothing at the leading edge")
            XCTAssertEqual(try dark(548..<560), 0, "\(language): nothing at the trailing edge")
        }
    }

    // MARK: - The collapsed island

    func testAutomaticFollowsTheSessionAsBefore() throws {
        let all = try readings()
        XCTAssertEqual(shown(all, preferred: .automatic, active: "claude-code")?.source, "claude-code")
        XCTAssertEqual(shown(all, preferred: .automatic, active: "antigravity")?.source, "antigravity")
        XCTAssertEqual(shown(all, preferred: .automatic)?.source, "codex", "no session: the fullest window")
    }

    func testAChosenProviderIsShownWhateverSessionIsInFront() throws {
        let all = try readings()
        let usage = try XCTUnwrap(shown(all, preferred: .claudeCode, active: "codex"))
        XCTAssertEqual(usage.source, "claude-code")
        XCTAssertEqual(usage.label, "7d")
        XCTAssertEqual(usage.percent, "14%", "its fuller window, as for any provider")
        XCTAssertEqual(shown(all, preferred: .antigravity, active: "codex")?.percent, "3%")
        XCTAssertEqual(shown(all, preferred: .codex)?.source, "codex")
    }

    /// A limit at the alert line is worth more than a preference: the
    /// island shows it, whichever provider it belongs to.
    func testAWindowAtTheAlertLineStillComesFirst() throws {
        let tight = [try reading(.codex, "Codex", 10, 86), try reading(.claudeCode, "Claude Code", 3, 14)]
        let usage = try XCTUnwrap(shown(tight, preferred: .claudeCode, active: "claude-code"))
        XCTAssertEqual(usage.source, "codex")
        XCTAssertEqual(usage.percent, "86%")
        XCTAssertEqual(usage.level, .high)
    }

    /// A chosen provider with nothing to show (its usage is off, or its
    /// reading has no number yet) leaves the island to the session.
    func testAChosenProviderWithNoReadingLeavesTheIslandToTheSession() throws {
        let two = [try reading(.codex, "Codex", 10, 31), try reading(.claudeCode, "Claude Code", 3, 14)]
        XCTAssertEqual(shown(two, preferred: .antigravity, active: "claude-code")?.source, "claude-code")
        let waiting = two + [IslandBarUsage.Reading(source: "antigravity", name: "Antigravity", snapshot: nil,
                                                    referenceDate: now)]
        XCTAssertEqual(shown(waiting, preferred: .antigravity, active: "claude-code")?.source, "claude-code")
        XCTAssertEqual(shown(waiting, preferred: .antigravity)?.source, "codex")
    }

    // MARK: - Helpers

    private func provider(_ kind: AgentUsageSnapshot.Provider, _ name: String, _ short: Double,
                          _ long: Double) throws -> UsageHeaderStrip.Provider {
        UsageHeaderStrip.Provider(id: kind.rawValue, name: name, snapshot: try snapshot(kind, short, long),
                                  referenceDate: now)
    }

    /// The strip alone, drawn off screen on black. Nothing is shown and no
    /// preference is read: providers, order and value mode are all given.
    private func strip(_ providers: [UsageHeaderStrip.Provider], preferred: UsagePreferredProvider,
                       width: CGFloat = 520) throws -> NSBitmapImageRep {
        let size = NSSize(width: width, height: 28)
        let host = NSHostingView(rootView: LocalizedAppRoot(language: .english) {
            UsageHeaderStrip(stateSummary: "", providersOverride: providers, isLive: false,
                             onOpenUsage: {}, valueModeOverride: .used, preferredProviderOverride: preferred)
                .frame(width: size.width, height: size.height, alignment: .leading)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
        })
        host.frame = NSRect(origin: .zero, size: size)
        // A window that is never ordered in: it gives the view a backing
        // store to draw into and puts nothing on screen.
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["DEV_ISLAND_VISUAL_SNAPSHOT_DIR"] {
            let name = "strip-\(preferred.rawValue)-\(providers.map(\.id).joined(separator: "+"))-\(Int(width)).png"
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
        }
        return bitmap
    }

    /// Pixels that are not the black ground.
    private func ink(_ bitmap: NSBitmapImageRep) throws -> Int {
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                if color.redComponent + color.greenComponent + color.blueComponent > 0.3 { count += 1 }
            }
        }
        return count
    }
}
