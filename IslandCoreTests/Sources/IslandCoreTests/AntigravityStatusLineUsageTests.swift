import Darwin
import Foundation
import XCTest
@testable import IslandCore

/// Antigravity's limits, as its terminal CLI hands them to a status line
/// command. Google publishes one quota bucket ID, `gemini-weekly`; every
/// other ID in these tests is made up, and says so by its name.
final class AntigravityStatusLineUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3_600
    private let day: TimeInterval = 86_400

    private func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private func bucket(_ id: String, left: Double, in seconds: TimeInterval) -> AntigravityStatusLineReport.Bucket {
        .init(id: id, remainingFraction: left, resetsAt: now.addingTimeInterval(seconds))
    }

    private func usage(_ buckets: [AntigravityStatusLineReport.Bucket], session: String? = nil,
                       tokens: Double? = nil, at time: Date? = nil) -> StatusLineUsageReport {
        AntigravityStatusLineReport(buckets: buckets, sessionID: session, tokenTotal: tokens)
            .usageReport(at: time ?? now)
    }

    /// The example Google documents, with the fields Dev Island must not
    /// keep filled in.
    private func documentedPayload(quota: String? = nil) -> Data {
        let quota = quota ?? #"""
        {"gemini-weekly": {"remaining_fraction": 0.9378, "reset_time": "2026-07-06T07:50:32Z", "reset_in_seconds": 560580}}
        """#
        return Data(#"""
        {
          "cwd": "/home/user/secret-project",
          "session_id": "12345678-abcd-ef01-2345-6789abcdef01",
          "conversation_id": "12345678-abcd-ef01-2345-6789abcdef01",
          "transcript_path": "/home/user/.gemini/antigravity/brain/x/transcript.jsonl",
          "conversation_title": "a private title",
          "model": {"id": "Gemini 4 Argon (Medium)", "display_name": "Gemini 4 Argon (Medium)", "effort": "medium"},
          "workspace": {"current_dir": "/home/user/secret-project", "project_dir": "/home/user/secret-project"},
          "version": "1.4.5",
          "context_window": {"total_input_tokens": 88244, "total_output_tokens": 61074, "context_window_size": 1048576,
                             "used_percentage": 14.24, "remaining_percentage": 85.76},
          "product": "antigravity",
          "quota": \#(quota),
          "agent_state": "idle",
          "plan_tier": "Pro",
          "email": "developer@example.com",
          "cost": {"total_usd": 0.4213, "subagent_usd": 0, "estimated": false}
        }
        """#.utf8)
    }

    // MARK: - Reading a payload

    func testReadsOnlyTheQuotaBucketsAndWhatTellsANewResponseFromARepeat() throws {
        let report = try XCTUnwrap(AntigravityStatusLineReport(payload: documentedPayload(), now: now))
        XCTAssertEqual(report, AntigravityStatusLineReport(
            buckets: [.init(id: "gemini-weekly", remainingFraction: 0.9378,
                            resetsAt: try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-06T07:50:32Z")))],
            sessionID: "12345678-abcd-ef01-2345-6789abcdef01",
            tokenTotal: 149_318))
        // Nothing else of the payload has anywhere to go.
        let kept = String(describing: report)
        for secret in ["secret-project", "private title", "developer@example.com", "transcript", "Pro", "Argon"] {
            XCTAssertFalse(kept.contains(secret), secret)
        }
    }

    func testAPayloadWithoutQuotaIsAReportWithNoBuckets() throws {
        let report = try XCTUnwrap(AntigravityStatusLineReport(
            payload: Data(#"{"conversation_id":"c","model":null}"#.utf8), now: now))
        XCTAssertEqual(report.buckets, [])
        XCTAssertEqual(report.sessionID, "c", "the conversation's ID stands in when session_id is absent")
        XCTAssertNil(report.tokenTotal)
        XCTAssertEqual(report.usageReport(at: now).readings, [])
    }

    func testOneUnusableBucketDoesNotCostTheRest() throws {
        let soon = iso(now.addingTimeInterval(2 * hour))
        let report = try XCTUnwrap(AntigravityStatusLineReport(payload: documentedPayload(quota: #"""
        {
          "ok-weekly": {"remaining_fraction": 0.5, "reset_time": "\#(soon)"},
          "switched-off": {"remaining_fraction": 0.1, "reset_time": "\#(soon)", "disabled": true},
          "an-amount": {"remaining_amount": 120, "reset_time": "\#(soon)"},
          "no-reset": {"remaining_fraction": 0.4},
          "seconds-only": {"remaining_fraction": 0.25, "reset_in_seconds": 600},
          "bad-time": {"remaining_fraction": 0.3, "reset_time": "tomorrow"},
          "wrong-type": "full",
          "below-nothing": {"remaining_fraction": -0.2, "reset_time": "\#(soon)"},
          "above-all": {"remaining_fraction": 1.7, "reset_time": "\#(soon)"},
          "not-a-number": {"remaining_fraction": "half", "reset_time": "\#(soon)"},
          "\#(String(repeating: "x", count: AntigravityStatusLineReport.maximumBucketIDBytes + 1))":
            {"remaining_fraction": 0.5, "reset_time": "\#(soon)"}
        }
        """#), now: now))
        XCTAssertEqual(report.buckets, [
            bucket("above-all", left: 1, in: 2 * hour),
            bucket("below-nothing", left: 0, in: 2 * hour),
            bucket("ok-weekly", left: 0.5, in: 2 * hour),
            bucket("seconds-only", left: 0.25, in: 600),
        ])
        // A quota of an unexpected shape costs only the quota.
        let odd = try XCTUnwrap(AntigravityStatusLineReport(
            payload: Data(#"{"session_id":"s","quota":[1,2],"context_window":"none"}"#.utf8), now: now))
        XCTAssertEqual(odd, AntigravityStatusLineReport(buckets: [], sessionID: "s"))
    }

    func testWhatIsNotAJSONObjectOrIsTooLargeIsNotAReport() {
        XCTAssertNil(AntigravityStatusLineReport(payload: Data(), now: now))
        XCTAssertNil(AntigravityStatusLineReport(payload: Data("not json".utf8), now: now))
        XCTAssertNil(AntigravityStatusLineReport(payload: Data("[1,2]".utf8), now: now))
        let padding = String(repeating: " ", count: AntigravityStatusLineReport.maximumBytes)
        XCTAssertNil(AntigravityStatusLineReport(payload: Data((padding + "{}").utf8), now: now))
        let longID = String(repeating: "a", count: AntigravityStatusLineReport.maximumSessionIDBytes + 1)
        XCTAssertNil(AntigravityStatusLineReport(payload: Data(#"{"session_id":"\#(longID)"}"#.utf8), now: now)?.sessionID)
    }

    // MARK: - Which window a bucket is

    func testABucketNamedWeeklyIsTheWeekAndAnyOtherIsFiveHoursOnlyWhileItResetsWithinFive() {
        let readings = usage([
            bucket("gemini-weekly", left: 0.9, in: 3 * day),
            // Weekly by its name even in its last hour.
            bucket("other-weekly", left: 0.6, in: 0.5 * hour),
            bucket("made-up-short", left: 0.75, in: 4 * hour),
            // Resets too late to be a five-hour window, and is not named
            // weekly: not known, so not shown.
            bucket("made-up-unknown", left: 0.1, in: 2 * day),
        ]).readings
        XCTAssertEqual(readings.map(\.series), ["gemini-weekly", "made-up-short", "other-weekly"])
        XCTAssertEqual(readings.map(\.kind), [.secondary, .primary, .secondary])
        XCTAssertEqual(readings.map(\.minutes), [10_080, 300, 10_080])
        // Exactly: nine tenths left is 10% used, not a hair under it.
        XCTAssertEqual(readings.map(\.usedPercent), [10, 25, 40])
    }

    // MARK: - Merging reports

    func testOfTwoGroupsTheSnapshotShowsForEachLengthTheOneReachedFirst() throws {
        var held = StatusLineUsageAccumulator(provider: .antigravity)
        XCTAssertTrue(held.accept(usage([
            bucket("gemini-weekly", left: 0.9, in: 3 * day),
            bucket("made-up-other-weekly", left: 0.6, in: 5 * day),
            bucket("made-up-gemini-short", left: 0.3, in: 2 * hour),
            bucket("made-up-other-short", left: 0.8, in: 4 * hour),
        ]), at: now))
        let snapshot = try XCTUnwrap(held.snapshot)
        XCTAssertEqual(snapshot.provider, .antigravity)
        XCTAssertEqual(snapshot.windows.map(\.kind), [.primary, .secondary])
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [70, 40])
        XCTAssertEqual(snapshot.windows.map(\.resetsAt),
                       [now.addingTimeInterval(2 * hour), now.addingTimeInterval(5 * day)])
        XCTAssertEqual(snapshot.windows.map(\.durationMinutes), [300, 10_080])
    }

    func testEachBucketIsMergedOnItsOwn() {
        var held = StatusLineUsageAccumulator(provider: .antigravity)
        let first = [bucket("gemini-weekly", left: 0.9, in: 3 * day),
                     bucket("made-up-gemini-short", left: 0.3, in: 2 * hour),
                     bucket("made-up-other-short", left: 0.8, in: 4 * hour)]
        held.accept(usage(first, session: "a", tokens: 100), at: now)

        // A session seen for the first time repeats older numbers: it can
        // lower no bucket, though the other group's window ends later.
        let later = now.addingTimeInterval(60)
        XCTAssertFalse(held.accept(usage([bucket("made-up-gemini-short", left: 0.5, in: 2 * hour),
                                          bucket("made-up-other-short", left: 0.9, in: 4 * hour)],
                                         session: "b", tokens: 5, at: later), at: later))
        XCTAssertEqual(held.snapshot?.windows.first?.usedPercent, 70)
        XCTAssertEqual(held.snapshot?.observedAt, now)

        // The first session answers again: its numbers are the latest.
        XCTAssertTrue(held.accept(usage([bucket("made-up-gemini-short", left: 0.25, in: 2 * hour),
                                         bucket("made-up-other-short", left: 0.8, in: 4 * hour)],
                                        session: "a", tokens: 180, at: later), at: later))
        XCTAssertEqual(held.snapshot?.windows.map(\.usedPercent), [75, 10])
        XCTAssertEqual(held.unconfirmedChanges, 1, "only the very first snapshot came without a new response")

        // Once the fuller group's window has ended and is reported no more,
        // the other group's is what is left.
        let afterReset = now.addingTimeInterval(2 * hour + 120)
        XCTAssertTrue(held.accept(usage([bucket("made-up-other-short", left: 0.7, in: 4 * hour)],
                                        session: "a", tokens: 260, at: afterReset), at: afterReset))
        XCTAssertEqual(held.snapshot?.windows.map(\.usedPercent), [30, 10])
    }

    func testOnlyABoundedNumberOfBucketsIsHeld() {
        var held = StatusLineUsageAccumulator(provider: .antigravity)
        let many = (0..<(StatusLineUsageAccumulator.maximumSeries + 8)).map {
            bucket(String(format: "made-up-%02d", $0), left: 1 - Double($0) / 100, in: hour)
        }
        held.accept(StatusLineUsageReport(readings: AntigravityStatusLineReport(buckets: many)
            .usageReport(at: now).readings), at: now)
        // The fullest of the first sixteen, not of all of them.
        XCTAssertEqual(held.snapshot?.windows.first?.usedPercent ?? 0,
                       Double(StatusLineUsageAccumulator.maximumSeries - 1), accuracy: 0.000_001)
    }

    // MARK: - The store

    private func livePayload(shortLeft: Double, weeklyLeft: Double, session: String = "s1", tokens: Int = 10) -> String {
        let soon = iso(Date().addingTimeInterval(hour))
        let week = iso(Date().addingTimeInterval(3 * day))
        return #"{"cwd":"/secret","email":"someone@example.com","session_id":"\#(session)","context_window":{"total_input_tokens":\#(tokens),"total_output_tokens":0},"quota":{"made-up-short":{"remaining_fraction":\#(shortLeft),"reset_time":"\#(soon)"},"gemini-weekly":{"remaining_fraction":\#(weeklyLeft),"reset_time":"\#(week)"}}}"#
    }

    func testWhileItIsOffTheStoreKeepsNothingAndAnswersNothing() {
        let store = AntigravityStatusLineUsageStore()
        XCTAssertFalse(store.isEnabled)
        XCTAssertEqual(store.accept(payload: Data(livePayload(shortLeft: 0.5, weeklyLeft: 0.5).utf8)), "")
        XCTAssertNil(store.snapshot)
    }

    func testTheStoreAnswersWithTheLineForTheCLIAndForgetsWhenTurnedOff() {
        let store = AntigravityStatusLineUsageStore()
        let changes = Counter()
        store.setChangeHandler { changes.increment() }
        store.setEnabled(true)
        XCTAssertEqual(store.accept(payload: Data(livePayload(shortLeft: 0.765, weeklyLeft: 0.59).utf8)), "5h 23% | 7d 41%")
        XCTAssertEqual(store.snapshot?.provider, .antigravity)
        XCTAssertEqual(changes.value, 2, "turned on, then the first report")
        // A conversation with no quota of its own is shown no one else's.
        XCTAssertEqual(store.accept(payload: Data(#"{"session_id":"key-user"}"#.utf8)), "")
        store.setEnabled(false)
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(store.accept(payload: Data(livePayload(shortLeft: 0.1, weeklyLeft: 0.1).utf8)), "")
    }

    // MARK: - The CLI's settings

    private let installer = StatusLineCommandInstaller(.antigravity)

    /// A folder standing in for `~/.gemini/antigravity-cli`, made or not.
    private func settings(_ contents: String?, folderExists: Bool = true) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("antigravity-status-line-\(UUID().uuidString)", isDirectory: true)
        if folderExists {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("settings.json")
        if let contents { try Data(contents.utf8).write(to: url) }
        return url
    }

    private func root(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testTheSettingsAreTheOnesGoogleDocuments() {
        XCTAssertEqual(installer.defaultSettingsURL.path,
                       NSHomeDirectory() + "/.gemini/antigravity-cli/settings.json")
        XCTAssertEqual(installer.route, "/usage/antigravity")
    }

    func testWhereTheCLIWasNeverSetUpNothingIsMade() throws {
        let url = try settings(nil, folderExists: false)
        XCTAssertEqual(installer.state(settingsURL: url), .toolMissing)
        XCTAssertThrowsError(try installer.install(settingsURL: url)) {
            XCTAssertEqual($0 as? StatusLineCommandInstaller.EditError, .toolMissing)
        }
        try installer.uninstall(settingsURL: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    func testWithNoStatusLineDevIslandsGoesBelowTheBuiltInOneAndRemovalLeavesNoTrace() throws {
        let url = try settings(#"{"model": "gemini", "orchestrator": {"planner": "x"}}"# + "\n")
        XCTAssertEqual(installer.state(settingsURL: url), .absent)

        try installer.install(settingsURL: url)
        XCTAssertEqual(installer.state(settingsURL: url), .installed(wrapsExisting: false))
        let installed = try root(at: url)
        let statusLine = try XCTUnwrap(installed["statusLine"] as? [String: Any])
        XCTAssertEqual(Set(statusLine.keys), ["type", "command", "stack_with_default"])
        XCTAssertEqual(statusLine["type"] as? String, "command")
        XCTAssertEqual(statusLine["stack_with_default"] as? Bool, true)
        XCTAssertEqual(statusLine["command"] as? String,
            #""${HOME}/Library/Application Support/island-app/bin/dev-island-hook" --route /usage/antigravity --event StatusLine --port 7824 2>/dev/null || true"#)
        XCTAssertEqual(installed["model"] as? String, "gemini")
        XCTAssertNotNil(installed["orchestrator"])

        try installer.install(settingsURL: url)
        XCTAssertTrue(NSDictionary(dictionary: try root(at: url)).isEqual(to: installed))

        try installer.uninstall(settingsURL: url)
        XCTAssertEqual(installer.state(settingsURL: url), .absent)
        let removed = try root(at: url)
        XCTAssertNil(removed["statusLine"])
        XCTAssertEqual(removed["model"] as? String, "gemini")
    }

    func testAMissingSettingsFileInTheCLIsFolderIsCreatedWithOnlyTheStatusLine() throws {
        let url = try settings(nil)
        XCTAssertEqual(installer.state(settingsURL: url), .absent)
        try installer.install(settingsURL: url)
        XCTAssertEqual(Array(try root(at: url).keys), ["statusLine"])
    }

    /// The CLI documents `type` as optional, so a status line without it is
    /// still the user's own command.
    func testAnExistingStatusLineIsWrappedWithEveryOtherKeyKeptAndComesBackExactly() throws {
        let original = "~/.gemini/antigravity-cli/statusline.sh"
        let before: [String: Any] = ["statusLine": ["command": original, "padding": 1, "enabled": true,
                                                    "stack_with_default": false],
                                     "theme": "dark"]
        let url = try settings(nil)
        try JSONSerialization.data(withJSONObject: before).write(to: url)
        XCTAssertEqual(installer.state(settingsURL: url), .foreign)

        try installer.install(settingsURL: url)
        XCTAssertEqual(installer.state(settingsURL: url), .installed(wrapsExisting: true))
        let statusLine = try XCTUnwrap(try root(at: url)["statusLine"] as? [String: Any])
        let command = try XCTUnwrap(statusLine["command"] as? String)
        XCTAssertEqual(installer.original(inWrapping: command), original)
        XCTAssertTrue(command.contains("--route /usage/antigravity --event StatusLine"))
        XCTAssertEqual(statusLine["padding"] as? Int, 1)
        XCTAssertEqual(statusLine["stack_with_default"] as? Bool, false, "the user's own choice stays")
        XCTAssertNil(statusLine["type"], "nothing is added to an entry that is the user's")

        try installer.uninstall(settingsURL: url)
        XCTAssertTrue(NSDictionary(dictionary: try root(at: url)).isEqual(to: before))
    }

    func testAStatusLineDevIslandShouldNotTouchIsLeftByteForByte() throws {
        for contents in [
            #"{"statusLine": true}"#,
            #"{"statusLine": {"type": "other", "command": "x"}}"#,
            #"{"statusLine": {"type": "command", "command": "echo --route /usage/antigravity by hand"}}"#,
            "not json",
        ] {
            let url = try settings(contents)
            XCTAssertThrowsError(try installer.install(settingsURL: url), contents)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), contents)
        }
    }

    /// Claude Code's line in the Antigravity CLI's settings, or the other
    /// way round, is somebody's own command to that tool: each installer
    /// knows only its own.
    func testEachToolsInstallerKnowsOnlyItsOwnLine() throws {
        let url = try settings(nil)
        try JSONSerialization.data(withJSONObject: [
            "statusLine": ["type": "command", "command": ClaudeStatusLineInstaller.ownCommand()],
        ]).write(to: url)
        XCTAssertEqual(installer.state(settingsURL: url), .foreign)
        XCTAssertEqual(ClaudeStatusLineInstaller.state(of: ["type": "command", "command": installer.ownCommand()]),
                       .foreign)
    }

    // MARK: - The launcher and the listener, end to end

    private struct ShellResult {
        let output: String
        let status: Int32
    }

    private func run(_ command: String, home: URL, input: String) throws -> ShellResult {
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        // The CLI runs the command with `sh -c`.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ShellResult(output: String(decoding: output, as: UTF8.self), status: process.terminationStatus)
    }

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
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-agy-home-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let launcher = LocalHookLauncher.url(homeDirectory: home)
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try LocalHookLauncher.ensureInstalled(at: launcher)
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

    func testTheCLIsStatusLineReachesTheIslandThroughTheRealLauncher() async throws {
        let store = AntigravityStatusLineUsageStore()
        let claude = ClaudeStatusLineUsageStore()
        store.setEnabled(true)
        let port = try availableLoopbackPort()
        let server = LocalHookServer(port: port, retryPolicy: .production,
                                     authorization: localHookTestAuthorization,
                                     claudeUsage: claude, antigravityUsage: store)
        await server.start(agents: [.claudeCode], onEvent: { _, _ in })
        do {
            try await listening(server)
            let own = installer.ownCommand(port: port)

            // Alone: the island's answer is the line under the built-in one.
            let alone = try run(own, home: try launcherHome(), input: livePayload(shortLeft: 0.765, weeklyLeft: 0.59))
            XCTAssertEqual(alone.output, "5h 23% | 7d 41%")
            XCTAssertEqual(alone.status, 0)
            XCTAssertEqual(store.snapshot?.provider, .antigravity)
            XCTAssertEqual(store.snapshot?.windows.map(\.kind), [.primary, .secondary])

            // Wrapping: the user's line is all the CLI sees, and the island
            // still hears.
            let wrapping = try XCTUnwrap(installer.wrappingCommand("printf mine", port: port))
            let wrapped = try run(wrapping, home: try launcherHome(),
                                  input: livePayload(shortLeft: 0.36, weeklyLeft: 0.59, tokens: 20))
            XCTAssertEqual(wrapped.output, "mine")
            let deadline = Date().addingTimeInterval(4)
            while (store.snapshot?.windows.first?.usedPercent ?? 0) < 63, Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(store.snapshot?.windows.first?.usedPercent ?? 0, 64, accuracy: 0.000_001)

            // Claude Code's switch is off: its route answers nothing, and
            // the CLI's payload sent there is kept by neither store.
            let before = store.snapshot
            let crossed = try run(ClaudeStatusLineInstaller.ownCommand(port: port), home: try launcherHome(),
                                  input: livePayload(shortLeft: 0.01, weeklyLeft: 0.01, tokens: 30))
            XCTAssertEqual(crossed.output, "")
            XCTAssertNil(claude.snapshot)
            XCTAssertEqual(store.snapshot, before)

            // Without this user's proof nothing is accepted or answered.
            let stranger = try run(own, home: try launcherHome(authorized: false),
                                   input: livePayload(shortLeft: 0.01, weeklyLeft: 0.01, tokens: 40))
            XCTAssertEqual(stranger.output, "")
            XCTAssertEqual(stranger.status, 0)
            XCTAssertEqual(store.snapshot, before)

            // Switched off: the same request is neither kept nor answered.
            store.setEnabled(false)
            let off = try run(own, home: try launcherHome(), input: livePayload(shortLeft: 0.3, weeklyLeft: 0.5, tokens: 50))
            XCTAssertEqual(off.output, "")
            XCTAssertNil(store.snapshot)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    func testTheLauncherRefusesACallOnTheCLIsRouteItWasNotBuiltFor() throws {
        let home = try launcherHome()
        for arguments in [
            "--route /usage/antigravity --event Stop --port 1",
            "--route /usage/antigravity --event StatusLine --port 12x",
            "--route /usage/antigravity --event StatusLine",
            "--route /usage/antigravity-other --event StatusLine --port 1",
        ] {
            let result = try run("\(LocalHookLauncher.shellPath) \(arguments)", home: home, input: "{}")
            XCTAssertEqual(result.output, "", arguments)
            XCTAssertEqual(result.status, 0, arguments)
        }
        XCTAssertTrue(LocalHooksInstaller.launcherScript().contains(
            #"case "$ROUTE" in /usage/claude-code|/usage/antigravity) STATUS_LINE=1 ;; esac"#))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
