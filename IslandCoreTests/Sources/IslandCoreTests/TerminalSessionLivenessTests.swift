import Foundation
import XCTest
@testable import IslandCore

/// A killed Agent or a closed terminal tab never sends the event that ends
/// its session. The terminal is the second witness; these pin how it is
/// read and that every doubt keeps the session.
final class TerminalSessionLivenessTests: XCTestCase {
    func testOnlyShellsOrNothingMeansTheTerminalIsVacant() {
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: []), .vacant)
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["login", "zsh"]), .vacant)
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["bash"]), .vacant)
    }

    func testAnythingElseKeepsTheTerminalOccupied() {
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["login", "zsh", "claude"]), .occupied)
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["zsh", "node"]), .occupied)
        // A native Agent binary can be named after its version; an editor
        // or a build started after the Agent left also keeps the session.
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["zsh", "2.1.19"]), .occupied)
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["zsh", "vim"]), .occupied)
        // An unrecognized shell errs toward keeping the session.
        XCTAssertEqual(TerminalSessionLiveness.verdict(processNames: ["xonsh"]), .occupied)
    }

    func testOnlyPlainTerminalDeviceNamesAreResolved() {
        XCTAssertEqual(TerminalSessionLiveness.devicePath(forTTY: "ttys012"), "/dev/ttys012")
        XCTAssertEqual(TerminalSessionLiveness.devicePath(forTTY: "/dev/ttys012"), "/dev/ttys012")
        for unsafe in ["", "tty", "??", "console", "ttys01/../../etc/passwd", "/dev/../ttys012", "ttys 12",
                       "/tmp/ttys012", "ttys0123456789012345", "ttys012\n"] {
            XCTAssertNil(TerminalSessionLiveness.devicePath(forTTY: unsafe), unsafe)
            XCTAssertEqual(TerminalSessionLiveness.verdict(forTTY: unsafe), .unknown, unsafe)
        }
    }

    func testMissingDeviceIsVacantAndANonTerminalNodeIsUnknown() {
        XCTAssertEqual(TerminalSessionLiveness.verdict(forTTY: "ttyszz9999"), .vacant)
        // `/dev/tty` style names that resolve to something other than a
        // character device must never be read as a terminal.
        XCTAssertNotEqual(TerminalSessionLiveness.verdict(forTTY: "ttyszz9999"), .occupied)
    }

    /// The kernel query against a real pseudo-terminal: occupied while a
    /// non-shell process holds it, vacant once that process is gone.
    func testRealTerminalIsOccupiedWhileAProcessRunsAndVacantAfterItExits() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        // `script` allocates a pseudo-terminal and makes it the child's
        // controlling terminal; the child prints its name and then becomes
        // a plain `sleep`, which is not a shell.
        process.arguments = ["-q", "/dev/null", "/bin/sh", "-c", "tty; exec /bin/sleep 30"]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        var text = ""
        let deadline = Date().addingTimeInterval(5)
        var name: String?
        while name == nil, Date() < deadline {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            text += String(decoding: chunk, as: UTF8.self)
            if let range = text.range(of: #"ttys[0-9]+"#, options: .regularExpression) { name = String(text[range]) }
        }
        let tty = try XCTUnwrap(name, "script did not report a terminal: \(text.debugDescription)")

        XCTAssertEqual(waitForVerdict(.occupied, tty: tty), .occupied, "sleep holds \(tty)")

        process.terminate()
        process.waitUntilExit()
        XCTAssertEqual(waitForVerdict(.vacant, tty: tty), .vacant, "nothing is left on \(tty)")
    }

    private func waitForVerdict(_ expected: TerminalSessionLiveness.Verdict, tty: String) -> TerminalSessionLiveness.Verdict {
        let deadline = Date().addingTimeInterval(5)
        var last = TerminalSessionLiveness.verdict(forTTY: tty)
        while last != expected, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            last = TerminalSessionLiveness.verdict(forTTY: tty)
        }
        return last
    }
}

/// The connector and the store act on a vacant terminal only when the
/// session is still exactly as observed, and only after two verdicts.
final class VacantTerminalSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, tty: String?, _ action: LocalAgentEvent.Action) -> LocalAgentEvent {
        LocalAgentEvent(
            sessionId: id,
            cwd: "/Users/dev/Code/app",
            jumpContext: tty.flatMap { SessionJumpContext(terminalProgram: "ghostty", tty: $0) },
            action: action
        )
    }

    func testCandidatesAreQuietLiveSessionsThatReportedATerminal() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event("11111111-1111-4111-8111-111111111111", tty: "ttys001", .running), now: start)
        _ = await connector.apply(event("22222222-2222-4222-8222-222222222222", tty: nil, .running), now: start)
        _ = await connector.apply(event("33333333-3333-4333-8333-333333333333", tty: "ttys003", .completed(phase: nil)), now: start)
        _ = await connector.apply(event("44444444-4444-4444-8444-444444444444", tty: "ttys004", .running),
                                  now: start.addingTimeInterval(40))

        let candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(50), quietFor: 45)
        XCTAssertEqual(candidates.map(\.id), ["11111111-1111-4111-8111-111111111111"],
                       "no terminal, finished, or still talking: none of those is checked")
        XCTAssertEqual(candidates.first?.tty, "ttys001")
    }

    func testVacantEndOnlyAppliesToAnUntouchedSession() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let id = "11111111-1111-4111-8111-111111111111"
        _ = await connector.apply(event(id, tty: "ttys001", .running), now: start)
        let observed = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(60), quietFor: 45)[0]

        // A new event arrives between the observation and the verdict.
        _ = await connector.apply(event(id, tty: "ttys001", .running), now: start.addingTimeInterval(61))
        let touched = await connector.endSessionWithVacantTerminal(id: id, observedUpdatedAt: observed.updatedAt)
        XCTAssertNil(touched, "the session spoke again: it is alive")
        let stillThere = try? await connector.fetchTasks()
        XCTAssertEqual(stillThere?.map(\.id), [id])

        let fresh = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45)[0]
        let ended = await connector.endSessionWithVacantTerminal(id: id, observedUpdatedAt: fresh.updatedAt)
        XCTAssertEqual(ended?.tasks.count, 0)
        let unknown = await connector.endSessionWithVacantTerminal(id: id, observedUpdatedAt: fresh.updatedAt)
        XCTAssertNil(unknown, "already gone")
    }

    @MainActor
    func testStoreEndsASessionAfterTwoVacantVerdictsAndKeepsOccupiedAndUnknownOnes() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        let vacant = "11111111-1111-4111-8111-111111111111"
        let occupied = "22222222-2222-4222-8222-222222222222"
        let unknown = "33333333-3333-4333-8333-333333333333"
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(vacant, tty: "ttys001", .running))
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(occupied, tty: "ttys002", .running))
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(unknown, tty: "ttys003", .running))
        XCTAssertEqual(store.tasks.count, 3)

        let verdict: @Sendable (String) -> TerminalSessionLiveness.Verdict = { tty in
            switch tty {
            case "ttys001": return .vacant
            case "ttys002": return .occupied
            default: return .unknown
            }
        }
        let later = Date.now.addingTimeInterval(120)
        await store.sweepVacantTerminals(now: later, verdict: verdict)
        XCTAssertEqual(store.tasks.count, 3, "one vacant verdict is not enough")

        await store.sweepVacantTerminals(now: later.addingTimeInterval(30), verdict: verdict)
        XCTAssertEqual(Set(store.tasks.map(\.id)), [occupied, unknown],
                       "the session whose terminal went back to its prompt is gone; doubt keeps the others")
        _ = await store.shutdown()
    }

    @MainActor
    func testAnOccupiedVerdictBetweenTwoVacantOnesStartsTheCountAgain() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        let id = "11111111-1111-4111-8111-111111111111"
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(id, tty: "ttys001", .running))
        let later = Date.now.addingTimeInterval(120)

        await store.sweepVacantTerminals(now: later) { _ in .vacant }
        await store.sweepVacantTerminals(now: later.addingTimeInterval(30)) { _ in .occupied }
        await store.sweepVacantTerminals(now: later.addingTimeInterval(60)) { _ in .vacant }
        XCTAssertEqual(store.tasks.map(\.id), [id], "vacant, occupied, vacant is not two in a row")

        await store.sweepVacantTerminals(now: later.addingTimeInterval(90)) { _ in .vacant }
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    @MainActor
    func testSessionsThatAreStillTalkingAndCodexSessionsAreNeverChecked() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code", "codex"])
        let id = "11111111-1111-4111-8111-111111111111"
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(id, tty: "ttys001", .running))
        XCTAssertFalse(TaskStore.terminalLivenessSources.contains("codex"))
        XCTAssertTrue(TaskStore.terminalLivenessSources.contains("claude-code"))

        // Inside the quiet period nothing is asked of the terminal at all.
        let asked = Asked()
        for _ in 0..<3 {
            await store.sweepVacantTerminals(now: .now) { tty in asked.record(tty); return .vacant }
        }
        XCTAssertEqual(asked.count, 0)
        XCTAssertEqual(store.tasks.map(\.id), [id])
        _ = await store.shutdown()
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var ttys: [String] = []
        func record(_ tty: String) { lock.lock(); ttys.append(tty); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return ttys.count }
    }
}
