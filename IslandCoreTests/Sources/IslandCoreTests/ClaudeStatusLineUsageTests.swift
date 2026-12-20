import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class ClaudeStatusLineUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ percent: Double, in seconds: TimeInterval) -> ClaudeStatusLineReport.Window {
        .init(usedPercent: percent, resetsAt: now.addingTimeInterval(seconds))
    }

    private func report(
        fiveHour: ClaudeStatusLineReport.Window? = nil,
        sevenDay: ClaudeStatusLineReport.Window? = nil,
        session: String? = nil,
        api: Double? = nil
    ) -> ClaudeStatusLineReport {
        .init(fiveHour: fiveHour, sevenDay: sevenDay, sessionID: session, apiDurationMilliseconds: api)
    }

    /// The example Claude Code documents, with the fields Dev Island must
    /// not keep filled in.
    private func documentedPayload(
        fiveHour: String = #"{"used_percentage": 23.5, "resets_at": 1800003600}"#,
        sevenDay: String = #"{"used_percentage": 41.2, "resets_at": 1800400000}"#
    ) -> Data {
        Data(#"""
        {
          "cwd": "/Users/someone/secret-project",
          "session_id": "abc123",
          "session_name": "a private title",
          "transcript_path": "/Users/someone/.claude/projects/x/transcript.jsonl",
          "model": {"id": "claude-opus", "display_name": "Opus"},
          "workspace": {"current_dir": "/Users/someone/secret-project"},
          "cost": {"total_cost_usd": 0.01234, "total_api_duration_ms": 2300},
          "rate_limits": {
            "five_hour": \#(fiveHour),
            "seven_day": \#(sevenDay),
            "spend_limit": {"used_percentage": 62.8, "resets_at": 1740787200, "used_usd": 314.12}
          }
        }
        """#.utf8)
    }

    // MARK: - Reading a payload

    func testReadsOnlyTheTwoLimitsAndWhatTellsANewResponseFromARepeat() throws {
        let report = try XCTUnwrap(ClaudeStatusLineReport(payload: documentedPayload()))
        XCTAssertEqual(report, ClaudeStatusLineReport(
            fiveHour: .init(usedPercent: 23.5, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)),
            sevenDay: .init(usedPercent: 41.2, resetsAt: Date(timeIntervalSince1970: 1_800_400_000)),
            sessionID: "abc123",
            apiDurationMilliseconds: 2_300
        ))
        // Nothing else has anywhere to go.
        XCTAssertEqual(Mirror(reflecting: report).children.compactMap(\.label).sorted(),
                       ["apiDurationMilliseconds", "fiveHour", "sessionID", "sevenDay"])
        let description = String(describing: report)
        for content in ["secret-project", "private title", "transcript", "Opus", "0.01234", "314.12"] {
            XCTAssertFalse(description.contains(content), content)
        }
    }

    func testAPayloadWithoutLimitsIsAReportWithNoWindows() throws {
        let report = try XCTUnwrap(ClaudeStatusLineReport(payload: Data(#"{"session_id":"s","model":{}}"#.utf8)))
        XCTAssertNil(report.fiveHour)
        XCTAssertNil(report.sevenDay)
        XCTAssertEqual(report.sessionID, "s")
    }

    func testOneUnusableFieldDoesNotCostTheRestOfTheReport() throws {
        // More than the documented 100 can only mean the limit is reached.
        for over in ["100.4", "101", "250", "1e9"] {
            let report = try XCTUnwrap(ClaudeStatusLineReport(payload: documentedPayload(
                fiveHour: #"{"used_percentage": \#(over), "resets_at": 1800003600}"#)), over)
            XCTAssertEqual(report.fiveHour?.usedPercent, 100, over)
        }
        for unusable in [
            #"{"used_percentage": "23.5", "resets_at": 1800003600}"#,
            #"{"used_percentage": -1, "resets_at": 1800003600}"#,
            #"{"used_percentage": 20, "resets_at": 0}"#,
            #"{"used_percentage": 20}"#,
            #"{"resets_at": 1800003600}"#,
            "null", "[]", #""soon""#,
        ] {
            let report = try XCTUnwrap(ClaudeStatusLineReport(payload: documentedPayload(fiveHour: unusable)), unusable)
            XCTAssertNil(report.fiveHour, unusable)
            XCTAssertEqual(report.sevenDay?.usedPercent, 41.2, unusable)
        }
        let odd = try XCTUnwrap(ClaudeStatusLineReport(payload: Data(
            #"{"session_id": 7, "cost": "free", "rate_limits": {"seven_day": {"used_percentage": 5, "resets_at": 1800400000}}}"#.utf8)))
        XCTAssertNil(odd.sessionID)
        XCTAssertNil(odd.apiDurationMilliseconds)
        XCTAssertEqual(odd.sevenDay?.usedPercent, 5)
    }

    func testWhatIsNotAJSONObjectOrIsTooLargeIsNotAReport() {
        XCTAssertNil(ClaudeStatusLineReport(payload: Data()))
        XCTAssertNil(ClaudeStatusLineReport(payload: Data("not json".utf8)))
        XCTAssertNil(ClaudeStatusLineReport(payload: Data("[1,2]".utf8)))
        let padding = String(repeating: " ", count: ClaudeStatusLineReport.maximumBytes)
        XCTAssertNil(ClaudeStatusLineReport(payload: Data((padding + "{}").utf8)))
        let longID = String(repeating: "a", count: ClaudeStatusLineReport.maximumSessionIDBytes + 1)
        XCTAssertNil(ClaudeStatusLineReport(payload: Data(#"{"session_id":"\#(longID)"}"#.utf8))?.sessionID)
    }

    // MARK: - One snapshot from many sessions

    func testTheFirstReportBecomesTheSnapshot() throws {
        var usage = ClaudeUsageAccumulator()
        XCTAssertTrue(usage.accept(report(fiveHour: window(23.5, in: 3_600), sevenDay: window(41.2, in: 400_000)), at: now))
        let snapshot = try XCTUnwrap(usage.snapshot)
        XCTAssertEqual(snapshot.provider, .claudeCode)
        XCTAssertEqual(snapshot.observedAt, now)
        XCTAssertEqual(snapshot.windows.map(\.kind), [.primary, .secondary])
        XCTAssertEqual(snapshot.windows.map(\.durationMinutes), [300, 10_080])
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [23.5, 41.2])
        XCTAssertEqual(snapshot.windows.map(\.resetsAt), [now.addingTimeInterval(3_600), now.addingTimeInterval(400_000)])
    }

    func testAReportWithNoLimitsChangesNothing() {
        var usage = ClaudeUsageAccumulator()
        XCTAssertFalse(usage.accept(report(session: "a", api: 1), at: now))
        XCTAssertNil(usage.snapshot)
    }

    /// An idle session's status line runs again on a timer and repeats what
    /// it learned hours ago.
    func testAnIdleSessionRepeatingOldNumbersCanNeitherLowerThemNorMakeThemLookCurrent() throws {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(20, in: 3_600), session: "idle", api: 100), at: now)
        usage.accept(report(fiveHour: window(60, in: 3_600), session: "busy", api: 100), at: now.addingTimeInterval(60))
        let before = try XCTUnwrap(usage.snapshot)

        let later = now.addingTimeInterval(1_200)
        XCTAssertFalse(usage.accept(report(fiveHour: window(20, in: 3_600), session: "idle", api: 100), at: later))
        XCTAssertEqual(usage.snapshot, before, "the same API time: nothing new was learned")
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 60)
        XCTAssertEqual(usage.snapshot?.observedAt, now.addingTimeInterval(60))
        XCTAssertTrue(try XCTUnwrap(usage.snapshot).isStale(at: now.addingTimeInterval(60 + 901)))
    }

    func testASessionSeenForTheFirstTimeCanAddButNotTakeAway() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(60, in: 3_600), session: "a", api: 1), at: now)
        XCTAssertFalse(usage.accept(report(fiveHour: window(10, in: 3_600), session: "b", api: 5), at: now.addingTimeInterval(5)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 60)
        XCTAssertEqual(usage.snapshot?.observedAt, now)

        XCTAssertTrue(usage.accept(report(fiveHour: window(70, in: 3_600), session: "c", api: 5), at: now.addingTimeInterval(9)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 70)
        XCTAssertEqual(usage.snapshot?.observedAt, now.addingTimeInterval(9))
    }

    /// The same session with a changed API time has a new response: its
    /// numbers are the provider's latest, even when lower.
    func testALiveReportIsTakenAsItIsAndConfirmsUnchangedNumbers() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(60, in: 3_600), session: "a", api: 100), at: now)

        XCTAssertTrue(usage.accept(report(fiveHour: window(60, in: 3_600), session: "a", api: 250), at: now.addingTimeInterval(30)))
        XCTAssertEqual(usage.snapshot?.observedAt, now.addingTimeInterval(30), "confirmed by a new response")

        XCTAssertTrue(usage.accept(report(fiveHour: window(35, in: 3_600), session: "a", api: 400), at: now.addingTimeInterval(60)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 35)
    }

    /// Two relays can arrive out of order, and a session that starts over
    /// counts its API time from zero again. Neither is a new response.
    func testAnAPITimeThatWentDownIsNotANewResponse() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(40, in: 3_600), session: "a", api: 100), at: now)
        usage.accept(report(fiveHour: window(60, in: 3_600), session: "a", api: 250), at: now.addingTimeInterval(1))

        XCTAssertFalse(usage.accept(report(fiveHour: window(40, in: 3_600), session: "a", api: 100),
                                    at: now.addingTimeInterval(2)), "the older report, arriving late")
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 60)
        XCTAssertEqual(usage.snapshot?.observedAt, now.addingTimeInterval(1))

        // The next real response is later than both.
        XCTAssertTrue(usage.accept(report(fiveHour: window(55, in: 3_600), session: "a", api: 400),
                                   at: now.addingTimeInterval(3)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 55)
    }

    /// What alerts may be announced from: only a change a new response
    /// confirmed. Every other change is counted, so alerts can start over.
    func testChangesNoNewResponseConfirmedAreCounted() {
        var usage = ClaudeUsageAccumulator()
        XCTAssertEqual(usage.unconfirmedChanges, 0)
        usage.accept(report(fiveHour: window(41, in: 3_600), session: "idle", api: 100), at: now)
        XCTAssertEqual(usage.unconfirmedChanges, 1, "the first report may be old news")

        usage.accept(report(fiveHour: window(62, in: 3_600), session: "busy", api: 900), at: now.addingTimeInterval(1))
        XCTAssertEqual(usage.unconfirmedChanges, 2, "so may a raise from a session never heard before")

        usage.accept(report(fiveHour: window(62, in: 3_600), session: "idle", api: 100), at: now.addingTimeInterval(2))
        XCTAssertEqual(usage.unconfirmedChanges, 2, "a repeat changes nothing")

        usage.accept(report(fiveHour: window(63, in: 3_600), session: "busy", api: 950), at: now.addingTimeInterval(3))
        usage.accept(report(fiveHour: window(63, in: 3_600), session: "busy", api: 990), at: now.addingTimeInterval(4))
        XCTAssertEqual(usage.unconfirmedChanges, 2, "a new response is confirmed")

        usage.reset()
        XCTAssertNil(usage.snapshot)
        XCTAssertEqual(usage.unconfirmedChanges, 2, "the count never goes back")
        usage.accept(report(fiveHour: window(10, in: 3_600), session: "busy", api: 999), at: now.addingTimeInterval(5))
        XCTAssertEqual(usage.unconfirmedChanges, 3)
    }

    func testAfterTheHeldWindowEndedAnyReportOfTheNextOneIsTaken() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(90, in: 600), session: "a", api: 1), at: now)
        let later = now.addingTimeInterval(900)
        XCTAssertTrue(usage.accept(report(fiveHour: .init(usedPercent: 4, resetsAt: later.addingTimeInterval(17_000)),
                                          session: "never seen", api: 1), at: later))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 4)
        XCTAssertEqual(usage.snapshot?.observedAt, later)
    }

    func testWithoutASessionOrAPITimeAReportIsNeverTakenForLive() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(60, in: 3_600)), at: now)
        XCTAssertFalse(usage.accept(report(fiveHour: window(30, in: 3_600)), at: now.addingTimeInterval(10)))
        XCTAssertFalse(usage.accept(report(fiveHour: window(30, in: 3_600), session: "a"), at: now.addingTimeInterval(20)))
        XCTAssertFalse(usage.accept(report(fiveHour: window(30, in: 3_600), session: "a"), at: now.addingTimeInterval(30)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 60)
        XCTAssertEqual(usage.snapshot?.observedAt, now)
    }

    func testALaterWindowReplacesAndAnEarlierOneIsIgnored() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(90, in: 600)), at: now)

        let later = now.addingTimeInterval(120)
        XCTAssertTrue(usage.accept(report(fiveHour: .init(usedPercent: 3, resetsAt: now.addingTimeInterval(600 + 18_000))), at: later))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 3)
        XCTAssertEqual(usage.snapshot?.windows.first?.resetsAt, now.addingTimeInterval(18_600))

        XCTAssertFalse(usage.accept(report(fiveHour: .init(usedPercent: 99, resetsAt: now.addingTimeInterval(600))),
                                    at: later.addingTimeInterval(10)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 3)
    }

    /// The alert policy tells one window from the next by its reset time.
    func testASecondOfDifferenceInTheResetTimeIsStillTheSameWindow() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(sevenDay: window(40, in: 400_000)), at: now)
        XCTAssertTrue(usage.accept(report(sevenDay: window(45, in: 400_030)), at: now.addingTimeInterval(5)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 45)
        XCTAssertEqual(usage.snapshot?.windows.first?.resetsAt, now.addingTimeInterval(400_000))
        XCTAssertTrue(usage.accept(report(sevenDay: window(46, in: 399_970)), at: now.addingTimeInterval(9)))
        XCTAssertEqual(usage.snapshot?.windows.first?.resetsAt, now.addingTimeInterval(400_000))
    }

    func testAWindowThatHasEndedOrEndsImpossiblyLateIsNotAccepted() {
        var usage = ClaudeUsageAccumulator()
        XCTAssertFalse(usage.accept(report(fiveHour: window(50, in: -1)), at: now))
        XCTAssertFalse(usage.accept(report(fiveHour: window(50, in: 0)), at: now))
        XCTAssertFalse(usage.accept(report(fiveHour: window(50, in: 18_000 + 901)), at: now))
        XCTAssertFalse(usage.accept(report(sevenDay: window(50, in: 604_800 + 901)), at: now))
        XCTAssertNil(usage.snapshot)
        XCTAssertTrue(usage.accept(report(fiveHour: window(50, in: 18_000 + 899)), at: now))
        XCTAssertFalse(usage.accept(report(fiveHour: window(60, in: 100)), at: Date(timeIntervalSince1970: .infinity)))
    }

    /// Claude Code stops reporting a window once its reset time has passed.
    func testAnEndedWindowLeavesWhenTheNextReportNoLongerHasIt() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(80, in: 600), sevenDay: window(40, in: 400_000), session: "a", api: 1), at: now)

        let afterReset = now.addingTimeInterval(700)
        XCTAssertTrue(usage.accept(report(sevenDay: window(41, in: 400_000), session: "a", api: 2), at: afterReset))
        XCTAssertEqual(usage.snapshot?.windows.map(\.kind), [.secondary])
        XCTAssertEqual(usage.snapshot?.observedAt, afterReset)
    }

    func testOnlyABoundedNumberOfSessionsIsRemembered() {
        var usage = ClaudeUsageAccumulator()
        usage.accept(report(fiveHour: window(60, in: 3_600), session: "first", api: 1), at: now)
        for index in 0..<ClaudeUsageAccumulator.maximumSessions {
            usage.accept(report(session: "s\(index)", api: 1), at: now.addingTimeInterval(Double(index + 1)))
        }
        // "first" was the oldest and is forgotten: its next report is that of
        // a session never seen, which cannot lower a number.
        XCTAssertFalse(usage.accept(report(fiveHour: window(10, in: 3_600), session: "first", api: 9),
                                    at: now.addingTimeInterval(200)))
        XCTAssertEqual(usage.snapshot?.windows.first?.usedPercent, 60)
    }

    // MARK: - The store

    func testWhileItIsOffTheStoreKeepsNothingAndAnswersNothing() {
        let store = ClaudeStatusLineUsageStore()
        XCTAssertFalse(store.isEnabled)
        XCTAssertEqual(store.accept(payload: documentedPayload(), now: now), "")
        XCTAssertNil(store.snapshot)
    }

    func testTheStoreAnswersWithTheLineForClaudeCodeAndForgetsWhenTurnedOff() {
        let store = ClaudeStatusLineUsageStore()
        let changes = Counter()
        store.setChangeHandler { changes.increment() }
        store.setEnabled(true)
        XCTAssertEqual(changes.value, 1)

        XCTAssertEqual(store.accept(payload: documentedPayload(), now: now), "5h 23% | 7d 41%")
        XCTAssertEqual(store.snapshot?.provider, .claudeCode)
        XCTAssertEqual(changes.value, 2)

        XCTAssertEqual(store.accept(payload: documentedPayload(), now: now.addingTimeInterval(5)), "5h 23% | 7d 41%")
        XCTAssertEqual(changes.value, 2, "a repeat is not a change")
        XCTAssertEqual(store.accept(payload: Data("{".utf8), now: now), "")

        store.setEnabled(false)
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(changes.value, 3)
        store.setEnabled(false)
        XCTAssertEqual(changes.value, 3)
    }

    func testTheLineIsPlainASCIIAndNeverRoundsUpToTheLimit() throws {
        func text(_ fiveHour: Double, _ sevenDay: Double?, age: TimeInterval = 0,
                  showing kinds: Set<AgentUsageWindow.Kind> = [.primary, .secondary]) throws -> String {
            var windows = [try XCTUnwrap(AgentUsageWindow(kind: .primary, usedPercent: fiveHour,
                durationMinutes: 300, resetsAt: now.addingTimeInterval(600)))]
            if let sevenDay {
                windows.append(try XCTUnwrap(AgentUsageWindow(kind: .secondary, usedPercent: sevenDay,
                    durationMinutes: 10_080, resetsAt: now.addingTimeInterval(9_000))))
            }
            let snapshot = try XCTUnwrap(AgentUsageSnapshot(provider: .claudeCode, observedAt: now, windows: windows))
            return ClaudeStatusLineUsageStore.statusLineText(for: snapshot, showing: kinds,
                                                             at: now.addingTimeInterval(age))
        }
        XCTAssertEqual(try text(0, 0.4), "5h 0% | 7d 0%")
        XCTAssertEqual(try text(99.96, 100), "5h 99% | 7d 100%")
        XCTAssertEqual(try text(12.9, nil), "5h 12%")
        XCTAssertEqual(try text(12.9, 50, age: 601), "7d 50%", "a window that has ended is not shown")
        XCTAssertEqual(try text(12.9, 50, showing: [.secondary]), "7d 50%")
        XCTAssertEqual(try text(12.9, 50, showing: []), "")
        XCTAssertEqual(ClaudeStatusLineUsageStore.statusLineText(for: nil, showing: [.primary], at: now), "")
        XCTAssertTrue(try text(99.96, 100).unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) })
    }

    /// The line Dev Island prints in a session is about that session's own
    /// limits. One that has none, such as a session on an API key, is not
    /// shown another session's; an idle one keeps its line.
    func testASessionIsShownOnlyTheWindowsItReportedItself() {
        let store = ClaudeStatusLineUsageStore()
        store.setEnabled(true)
        XCTAssertEqual(store.accept(payload: documentedPayload(), now: now), "5h 23% | 7d 41%")

        let noLimits = Data(#"{"session_id":"api-key","cost":{"total_api_duration_ms":5}}"#.utf8)
        XCTAssertEqual(store.accept(payload: noLimits, now: now.addingTimeInterval(1)), "")

        let onlyWeekly = documentedPayload(fiveHour: "null",
                                           sevenDay: #"{"used_percentage": 30, "resets_at": 1800400000}"#)
        XCTAssertEqual(store.accept(payload: onlyWeekly, now: now.addingTimeInterval(2)), "7d 41%",
                       "its own window, at the best known number")

        // Half an hour on, with nothing new: the idle session's line stays.
        XCTAssertEqual(store.accept(payload: documentedPayload(), now: now.addingTimeInterval(1_800)), "5h 23% | 7d 41%")
        XCTAssertEqual(store.reading.snapshot, store.snapshot)
        XCTAssertEqual(store.reading.unconfirmedChanges, 1)
    }

    // MARK: - Claude Code's settings

    private func temporarySettings(_ contents: String?) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-status-line-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("settings.json")
        if let contents { try Data(contents.utf8).write(to: url) }
        return url
    }

    private func root(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testWithNoStatusLineDevIslandBecomesItAndRemovalLeavesNoTrace() throws {
        let url = try temporarySettings(#"{"model": "opus", "hooks": {"Stop": []}}"# + "\n")
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .absent)

        try ClaudeStatusLineInstaller.install(settingsURL: url)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .installed(wrapsExisting: false))
        let installed = try root(at: url)
        XCTAssertEqual(installed["statusLine"] as? [String: String], [
            "type": "command",
            "command": #""${HOME}/Library/Application Support/island-app/bin/dev-island-hook" --route /usage/claude-code --event StatusLine --port 7824 2>/dev/null || true"#,
        ])
        XCTAssertEqual(installed["model"] as? String, "opus")
        XCTAssertNotNil(installed["hooks"])

        try ClaudeStatusLineInstaller.install(settingsURL: url)
        XCTAssertEqual(try root(at: url)["statusLine"] as? [String: String], installed["statusLine"] as? [String: String])

        try ClaudeStatusLineInstaller.uninstall(settingsURL: url)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .absent)
        let removed = try root(at: url)
        XCTAssertNil(removed["statusLine"])
        XCTAssertEqual(removed["model"] as? String, "opus")
        XCTAssertEqual(try Data(contentsOf: url).last, UInt8(ascii: "\n"), "the file's final newline stays")
    }

    /// What "only the status line is changed" does and does not mean: the
    /// file is written out again as a whole, as it is when hooks are
    /// connected, so its layout is not kept; every value is.
    func testTheFileIsWrittenOutAgainWithEveryValueKept() throws {
        let contents = "{\"zeta\":1,   \"statusLine\":{\"type\":\"command\",\"command\":\"mine\"},\n\"alpha\":[true,null,\"x\"]}"
        let url = try temporarySettings(contents)
        let before = try root(at: url)
        try ClaudeStatusLineInstaller.install(settingsURL: url)
        XCTAssertNotEqual(try String(contentsOf: url, encoding: .utf8), contents)
        try ClaudeStatusLineInstaller.uninstall(settingsURL: url)
        XCTAssertTrue(NSDictionary(dictionary: try root(at: url)).isEqual(to: before))
        XCTAssertNotEqual(try String(contentsOf: url, encoding: .utf8), contents, "the layout is not restored")
    }

    /// With no status line of the user's, the whole entry is Dev Island's:
    /// it goes as a whole, with anything added to it since.
    func testRemovingDevIslandsOwnStatusLineRemovesTheWholeEntry() throws {
        let url = try temporarySettings("{}")
        try ClaudeStatusLineInstaller.install(settingsURL: url)
        var edited = try root(at: url)
        var statusLine = try XCTUnwrap(edited["statusLine"] as? [String: Any])
        statusLine["padding"] = 2
        edited["statusLine"] = statusLine
        try JSONSerialization.data(withJSONObject: edited).write(to: url)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .installed(wrapsExisting: false))
        try ClaudeStatusLineInstaller.uninstall(settingsURL: url)
        XCTAssertTrue(try root(at: url).isEmpty)
    }

    func testAMissingSettingsFileIsCreatedWithOnlyTheStatusLine() throws {
        let url = try temporarySettings(nil)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .absent)
        try ClaudeStatusLineInstaller.uninstall(settingsURL: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try ClaudeStatusLineInstaller.install(settingsURL: url)
        XCTAssertEqual(Array(try root(at: url).keys), ["statusLine"])
    }

    func testAnExistingStatusLineIsWrappedAndComesBackExactly() throws {
        let original = #"jq -r '"[\(.model.display_name)] \(.context_window.used_percentage // 0)% context"'"#
        let settings: [String: Any] = [
            "statusLine": ["type": "command", "command": original, "padding": 2, "refreshInterval": 30],
            "env": ["A": "b"],
        ]
        let url = try temporarySettings(String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self))
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .foreign)

        try ClaudeStatusLineInstaller.install(settingsURL: url)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .installed(wrapsExisting: true))
        let wrapped = try XCTUnwrap(try root(at: url)["statusLine"] as? [String: Any])
        let command = try XCTUnwrap(wrapped["command"] as? String)
        XCTAssertTrue(command.hasPrefix("dev_island_in=$(cat); "))
        XCTAssertTrue(command.contains("--route /usage/claude-code --event StatusLine --port 7824; } >/dev/null 2>&1 & "))
        XCTAssertEqual(ClaudeStatusLineInstaller.original(inWrapping: command), original)
        XCTAssertEqual(wrapped["padding"] as? Int, 2)
        XCTAssertEqual(wrapped["refreshInterval"] as? Int, 30)
        XCTAssertEqual(wrapped["type"] as? String, "command")

        // A second install does not wrap the wrapper.
        try ClaudeStatusLineInstaller.install(settingsURL: url)
        XCTAssertEqual(try XCTUnwrap(try root(at: url)["statusLine"] as? [String: Any])["command"] as? String, command)

        try ClaudeStatusLineInstaller.uninstall(settingsURL: url)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), .foreign)
        let restored = try root(at: url)
        XCTAssertTrue(NSDictionary(dictionary: restored).isEqual(to: settings), "everything is as it was")
    }

    func testAnyCommandSurvivesBeingWrapped() throws {
        for original in [
            "~/.claude/statusline.sh",
            "/Users/someone/.vibe-island/bin/vibe-island-statusline",
            #"echo 'it'\''s' "$HOME" `date` $(whoami) \\ ; exit 3"#,
            "printf '%s\\n' \"a\nb\"",
            "'", "''", "'\\''", "\\'", "a'", "'a", "状态 'é' 🙂",
            // A quote and the mark after it are one character to Swift, and
            // two to the shell.
            "'\u{301}", "echo '\u{301}x'", "\u{301}'", "'\u{FE0F}'", "'\u{1F3FB}", "'\u{E31}", "e\u{301}", "\u{E9}",
        ] {
            let wrapped = try XCTUnwrap(ClaudeStatusLineInstaller.wrappingCommand(original), original)
            let restored = try XCTUnwrap(ClaudeStatusLineInstaller.original(inWrapping: wrapped), original)
            // Byte for byte: "é" and "e" with an accent are equal to Swift.
            XCTAssertEqual(Array(restored.utf8), Array(original.utf8), original)
            XCTAssertEqual(ClaudeStatusLineInstaller.state(of: ["type": "command", "command": wrapped]),
                           .installed(wrapsExisting: true), original)
            // Inside the quoted word, every quote is the escaped form.
            let quoted = Array(ClaudeStatusLineInstaller.shellQuoted(original).unicodeScalars)
            let inner = quoted.dropFirst().dropLast()
            XCTAssertEqual(inner.filter { $0 == "'" }.count, 3 * original.unicodeScalars.filter { $0 == "'" }.count,
                           original)
        }
        XCTAssertNil(ClaudeStatusLineInstaller.shellUnquoted("'a'b'"), "a quote that is not escaped ends the word")
        XCTAssertNil(ClaudeStatusLineInstaller.shellUnquoted("'a"))
        XCTAssertNil(ClaudeStatusLineInstaller.shellUnquoted("a"))
        XCTAssertNil(ClaudeStatusLineInstaller.original(
            inWrapping: ClaudeStatusLineInstaller.wrapperPrefix() + "'a'; rm -rf x"))
    }

    func testAStatusLineDevIslandShouldNotTouchIsLeftByteForByte() throws {
        let cases: [(String, ClaudeStatusLineInstaller.State, ClaudeStatusLineInstaller.EditError)] = [
            (#"{"statusLine": "~/.claude/statusline.sh"}"#, .unsupported, .unsupportedStatusLine),
            (#"{"statusLine": {"type": "script", "command": "x"}}"#, .unsupported, .unsupportedStatusLine),
            (#"{"statusLine": {"type": "command"}}"#, .unsupported, .unsupportedStatusLine),
            (#"{"statusLine": {"type": "command", "command": "  "}}"#, .unsupported, .unsupportedStatusLine),
            (#"{"statusLine": {"type": "command", "command": "x --route /usage/claude-code --port 1"}}"#,
             .modified, .modifiedStatusLine),
            (#"{"statusLine": {"type": "command", "#, .unreadable, .unreadableSettings),
            ("[]", .unreadable, .unreadableSettings),
        ]
        for (contents, state, error) in cases {
            let url = try temporarySettings(contents)
            XCTAssertEqual(ClaudeStatusLineInstaller.state(settingsURL: url), state, contents)
            XCTAssertThrowsError(try ClaudeStatusLineInstaller.install(settingsURL: url), contents) {
                XCTAssertEqual($0 as? ClaudeStatusLineInstaller.EditError, error, contents)
            }
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), contents, "install left it alone")
            switch state {
            case .modified, .unreadable:
                XCTAssertThrowsError(try ClaudeStatusLineInstaller.uninstall(settingsURL: url), contents)
            default:
                XCTAssertNoThrow(try ClaudeStatusLineInstaller.uninstall(settingsURL: url), contents)
            }
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), contents, "uninstall left it alone")
        }
        let tooLong = String(repeating: "a", count: ClaudeStatusLineInstaller.maximumOriginalBytes + 1)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(of: ["type": "command", "command": tooLong]), .unsupported)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(of: ["type": "command", "command": "a\u{0}b"]), .unsupported)
    }

    func testAnotherToolsStatusLineIsNotDevIslandsToRemove() throws {
        let contents = #"{"statusLine": {"type": "command", "command": "/opt/other/statusline"}}"#
        let url = try temporarySettings(contents)
        try ClaudeStatusLineInstaller.uninstall(settingsURL: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), contents)
    }

    // MARK: - The command, run by a real shell

    private struct ShellResult {
        let output: String
        let status: Int32
        let seconds: TimeInterval
    }

    /// A home directory whose launcher is `script`, or which has none.
    private func home(launcher script: String?) throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-status-home-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let launcher = LocalHookLauncher.url(homeDirectory: home)
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let script {
            try Data(script.utf8).write(to: launcher)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        }
        return home
    }

    private func run(_ command: String, shell: String, home: URL, input: String) throws -> ShellResult {
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", command]
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let started = Date()
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        // Reading to the end is what Claude Code does: it returns only when
        // nothing holds the pipe open any more.
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ShellResult(output: String(decoding: output, as: UTF8.self), status: process.terminationStatus,
                           seconds: Date().timeIntervalSince(started))
    }

    private var shells: [String] {
        ["/bin/sh", "/bin/bash", "/bin/zsh", "/bin/dash"].filter { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func testTheWrapperRunsTheUsersCommandUnchangedAndDoesNotWaitForDevIsland() throws {
        let input = #"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":1,"resets_at":2}}}"#
        let original = #"printf 'mine:'; cat; printf '%s' 'it'"'"'s'; exit 3"#
        let command = try XCTUnwrap(ClaudeStatusLineInstaller.wrappingCommand(original))
        XCTAssertGreaterThanOrEqual(shells.count, 3)
        for shell in shells {
            // A launcher that takes two seconds and prints: neither its time
            // nor its output may reach Claude Code.
            let home = try home(launcher: "#!/bin/sh\ncat > \"$HOME/received\"\necho \"$*\" > \"$HOME/arguments\"\nsleep 2\necho relay-output\n")
            let result = try run(command, shell: shell, home: home, input: input)
            XCTAssertEqual(result.output, "mine:\(input)\nit's", shell)
            XCTAssertEqual(result.status, 3, shell)
            XCTAssertLessThan(result.seconds, 1.5, "\(shell) waited for the relay")

            let received = home.appendingPathComponent("received")
            let deadline = Date().addingTimeInterval(5)
            while (try? String(contentsOf: received, encoding: .utf8)) != input + "\n", Date() < deadline {
                usleep(50_000)
            }
            XCTAssertEqual(try String(contentsOf: received, encoding: .utf8), input + "\n", shell)
            XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("arguments"), encoding: .utf8),
                           "--route /usage/claude-code --event StatusLine --port 7824\n", shell)
        }
    }

    /// The proof that matters is the shell's own: each command prints and
    /// exits the same wrapped as it does bare. Checking the quoting against
    /// itself would pass a quote the shell reads differently.
    func testTheShellRunsEveryWrappedCommandAsItRanItBare() throws {
        let input = #"{"a":1}"#
        let originals = [
            #"printf '%s\n' "$(cat)""#,
            #"printf '%s\n' 'it'"'"'s' "two  words" \\ '$(echo NOT-RUN)' '`echo NOT-RUN`'"#,
            "printf '%s\\n' '\u{301}$(echo INJECTED)'",
            "printf '%s\\n' '\u{FE0F}`echo INJECTED`'",
            "printf '%s\\n' '\u{1F3FB}'\"'\"'\u{E31}$(echo INJECTED)'",
            "printf '%s\\n' \"quote ' inside\" 'a\nb'",
            "printf '状态 %s\\n' 'é' 'e\u{301}' '🙂'",
            "cat >/dev/null; exit 7",
            "false",
        ]
        for shell in shells {
            for original in originals {
                let bare = try run(original, shell: shell, home: try home(launcher: nil), input: input)
                let command = try XCTUnwrap(ClaudeStatusLineInstaller.wrappingCommand(original))
                let wrapped = try run(command, shell: shell, home: try home(launcher: nil), input: input)
                XCTAssertEqual(Array(wrapped.output.utf8), Array(bare.output.utf8), "\(shell): \(original)")
                XCTAssertEqual(wrapped.status, bare.status, "\(shell): \(original)")
            }
        }
        // The cases above are only a proof if the bare runs did not inject.
        let bare = try run(originals[2], shell: "/bin/sh", home: try home(launcher: nil), input: input)
        XCTAssertEqual(bare.output, "\u{301}$(echo INJECTED)\n")
    }

    func testWithDevIslandGoneTheUsersStatusLineStillRuns() throws {
        let command = try XCTUnwrap(ClaudeStatusLineInstaller.wrappingCommand("printf 'mine:'; cat"))
        for shell in shells {
            let result = try run(command, shell: shell, home: try home(launcher: nil), input: "{}")
            XCTAssertEqual(result.output, "mine:{}\n", shell)
            XCTAssertEqual(result.status, 0, shell)

            let alone = try run(ClaudeStatusLineInstaller.ownCommand(), shell: shell,
                                home: try home(launcher: nil), input: "{}")
            XCTAssertEqual(alone.output, "", shell)
            XCTAssertEqual(alone.status, 0, shell)
        }
    }

    // MARK: - The launcher and the listener, end to end

    private func availableLoopbackPort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard named == 0 else { throw POSIXError(.EIO) }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    /// A home with the real launcher and, unless withheld, the header file
    /// that proves a request comes from this user.
    private func launcherHome(authorized: Bool = true) throws -> URL {
        let home = try home(launcher: nil)
        try LocalHookLauncher.ensureInstalled(at: LocalHookLauncher.url(homeDirectory: home))
        if authorized {
            let file = home.appendingPathComponent(LocalHookAuthorizationStore.relativeHeaderFilePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try localHookTestAuthorization.headerFileData.write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        return home
    }

    private func listening(_ server: LocalHookServer) async throws {
        let deadline = Date().addingTimeInterval(4)
        while await server.statusSnapshot() != .listening, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let status = await server.statusSnapshot()
        XCTAssertEqual(status, .listening)
    }

    private func livePayload(fiveHour: Double, sevenDay: Double) -> String {
        let soon = Int(Date().timeIntervalSince1970) + 3_600
        return #"{"cwd":"/secret","session_id":"s1","cost":{"total_api_duration_ms":10},"rate_limits":{"five_hour":{"used_percentage":\#(fiveHour),"resets_at":\#(soon)},"seven_day":{"used_percentage":\#(sevenDay),"resets_at":\#(soon + 86_400)}}}"#
    }

    func testClaudeCodesStatusLineReachesTheIslandThroughTheRealLauncher() async throws {
        let store = ClaudeStatusLineUsageStore()
        store.setEnabled(true)
        let port = try availableLoopbackPort()
        let server = LocalHookServer(port: port, retryPolicy: .production,
                                     authorization: localHookTestAuthorization, claudeUsage: store)
        await server.start(agents: [.claudeCode], onEvent: { _, _ in })
        do {
            try await listening(server)
            let own = ClaudeStatusLineInstaller.ownCommand(port: port)

            // Alone: the island's answer is the status line.
            let alone = try run(own, shell: "/bin/sh", home: try launcherHome(), input: livePayload(fiveHour: 23.5, sevenDay: 41.2))
            XCTAssertEqual(alone.output, "5h 23% | 7d 41%")
            XCTAssertEqual(alone.status, 0)
            XCTAssertEqual(store.snapshot?.windows.map(\.usedPercent), [23.5, 41.2])
            XCTAssertEqual(store.snapshot?.provider, .claudeCode)

            // Wrapping: the user's line is all Claude Code sees, and the
            // island still hears.
            let wrapping = try XCTUnwrap(ClaudeStatusLineInstaller.wrappingCommand("printf mine", port: port))
            let wrapped = try run(wrapping, shell: "/bin/sh", home: try launcherHome(),
                                  input: livePayload(fiveHour: 64, sevenDay: 41.2))
            XCTAssertEqual(wrapped.output, "mine")
            let deadline = Date().addingTimeInterval(4)
            while store.snapshot?.windows.first?.usedPercent != 64, Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(store.snapshot?.windows.first?.usedPercent, 64)

            // Without this user's proof nothing is accepted or answered.
            let stranger = try run(own, shell: "/bin/sh", home: try launcherHome(authorized: false),
                                   input: livePayload(fiveHour: 99, sevenDay: 99))
            XCTAssertEqual(stranger.output, "")
            XCTAssertEqual(stranger.status, 0)
            XCTAssertEqual(store.snapshot?.windows.first?.usedPercent, 64)

            // Switched off: the same request is neither kept nor answered.
            store.setEnabled(false)
            let off = try run(own, shell: "/bin/sh", home: try launcherHome(), input: livePayload(fiveHour: 70, sevenDay: 50))
            XCTAssertEqual(off.output, "")
            XCTAssertNil(store.snapshot)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    /// Whatever answers on the port, the launcher prints only a short run of
    /// printable ASCII into the user's terminal.
    func testTheLauncherPrintsOnlyAShortPrintableLineWhoeverAnswers() throws {
        let port = try availableLoopbackPort()
        let body = "\u{1B}]0;title\u{07}\u{1B}[31mred\u{1B}[0m\nsecond line \u{00E9}\u{0007} "
            + String(repeating: "x", count: 400)
        let responder = try OneShotResponder(port: port, body: body)
        defer { responder.stop() }
        let result = try run(ClaudeStatusLineInstaller.ownCommand(port: port), shell: "/bin/sh",
                             home: try launcherHome(), input: "{}")
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output.utf8.count, LocalHooksInstaller.statusLineMaximumOutputBytes)
        XCTAssertTrue(result.output.hasPrefix("]0;title[31mred[0msecond line  xxx"), result.output)
        XCTAssertTrue(result.output.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) })
    }

    func testTheLauncherRefusesAStatusLineCallItWasNotBuiltFor() throws {
        let home = try launcherHome()
        for arguments in [
            "--route /usage/claude-code --event Stop --port 1",
            "--route /usage/claude-code --event StatusLine --port 12x",
            "--route /usage/claude-code --event StatusLine",
            "--route /usage/other --event StatusLine --port 1",
        ] {
            let result = try run("\(LocalHookLauncher.shellPath) \(arguments)", shell: "/bin/sh", home: home, input: "{}")
            XCTAssertEqual(result.output, "", arguments)
            XCTAssertEqual(result.status, 0, arguments)
        }
        // An option that lost its value must end the launcher, not spin it:
        // a line cut short by hand would otherwise leave a busy process
        // behind on every update.
        for arguments in ["--route /usage/claude-code --event StatusLine --port",
                          "--route /hooks/claude-code --event Stop --port", "--route", "--event"] {
            let process = Process()
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = home.path
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "\(LocalHookLauncher.shellPath) \(arguments)"]
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            let deadline = Date().addingTimeInterval(5)
            while process.isRunning, Date() < deadline { usleep(20_000) }
            XCTAssertFalse(process.isRunning, arguments)
            if process.isRunning { process.terminate() } else { XCTAssertEqual(process.terminationStatus, 0, arguments) }
        }
        let script = LocalHooksInstaller.launcherScript()
        XCTAssertTrue(script.contains(#"case "$ROUTE" in /usage/claude-code|/usage/antigravity) STATUS_LINE=1 ;; esac"#))
        XCTAssertTrue(script.contains(#"if [ "$STATUS_LINE" = 1 ]; then"#))
        XCTAssertTrue(script.contains("-sf -m 1 -X POST"))
        XCTAssertTrue(script.contains("| LC_ALL=C /usr/bin/tr -cd ' -~' | /usr/bin/head -c 120"))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

/// A listener that answers one HTTP request with a fixed body, standing in
/// for whatever might hold the port when Dev Island does not.
private final class OneShotResponder: @unchecked Sendable {
    private let descriptor: Int32

    init(port: Int, body: String) throws {
        descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = UInt16(port).bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(descriptor, 1) == 0 else {
            close(descriptor)
            throw POSIXError(.EADDRINUSE)
        }
        let listener = descriptor
        let payload = Data(body.utf8)
        Thread.detachNewThread {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            defer { close(connection) }
            // Read the request's head and body before answering.
            var buffer = [UInt8](repeating: 0, count: 65_536)
            _ = read(connection, &buffer, buffer.count)
            var response = Data("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(payload)
            response.withUnsafeBytes { _ = write(connection, $0.baseAddress, $0.count) }
        }
    }

    func stop() { close(descriptor) }
}
