import Foundation
import XCTest
@testable import IslandCore

/// The Agent process behind a hook is a second witness for the terminal
/// liveness sweep. It keeps a session whose terminal is gone, and once it
/// is established its own exit ends a session whose terminal is still in
/// use.
final class AgentProcessWitnessTests: XCTestCase {
    private func record(_ name: String, parent: Int32, start: Int = 100) -> AgentProcessWitness.Record {
        .init(name: name, parent: parent, startSeconds: start, startMicroseconds: 7)
    }

    func testOnlyAPlainProcessIdIsRead() {
        XCTAssertEqual(AgentProcessWitness.processIdentifier("4242"), 4242)
        for bad in [nil, "", "0", "1", "-5", "12a", " 12", "1234567890", "１２", "12\n"] {
            XCTAssertNil(AgentProcessWitness.processIdentifier(bad), bad ?? "nil")
        }
    }

    func testTheWitnessIsTheNearestProcessThatIsNotAShell() {
        let table: [Int32: AgentProcessWitness.Record] = [
            500: record("sh", parent: 400),
            400: record("node", parent: 300, start: 42),
            300: record("zsh", parent: 1),
        ]
        let viaShell = AgentProcessWitness.identity(forReportedParent: "500") { table[$0] }
        XCTAssertEqual(viaShell, AgentProcessIdentity(processIdentifier: 400, startSeconds: 42, startMicroseconds: 7),
                       "a shell started to run the hook is stepped over")
        let direct = AgentProcessWitness.identity(forReportedParent: "400") { table[$0] }
        XCTAssertEqual(direct?.processIdentifier, 400)
    }

    func testNoWitnessWhenTheProcessIsGoneOrOnlyShellsAreFound() {
        XCTAssertNil(AgentProcessWitness.identity(forReportedParent: "500") { _ in nil })
        let shells: [Int32: AgentProcessWitness.Record] = [
            10: record("sh", parent: 9), 9: record("bash", parent: 8), 8: record("zsh", parent: 7),
            7: record("fish", parent: 6), 6: record("node", parent: 5),
        ]
        XCTAssertNil(AgentProcessWitness.identity(forReportedParent: "10") { shells[$0] },
                     "the walk is bounded")
        XCTAssertNil(AgentProcessWitness.identity(forReportedParent: "3") { [3: self.record("zsh", parent: 1)][$0] },
                     "a login shell under launchd names no Agent")
    }

    func testAReusedProcessIdIsNotTheSameProcess() {
        let identity = AgentProcessIdentity(processIdentifier: 400, startSeconds: 42, startMicroseconds: 7)
        XCTAssertTrue(AgentProcessWitness.isAlive(identity) { _ in self.record("node", parent: 1, start: 42) })
        XCTAssertFalse(AgentProcessWitness.isAlive(identity) { _ in self.record("node", parent: 1, start: 99) })
        XCTAssertFalse(AgentProcessWitness.isAlive(identity) { _ in nil })
    }

    func testTheKernelAgreesAboutThisProcessAndAFinishedOne() throws {
        let own = try XCTUnwrap(AgentProcessWitness.identity(forReportedParent: String(getpid())))
        XCTAssertEqual(own.processIdentifier, getpid())
        XCTAssertTrue(AgentProcessWitness.isAlive(own))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        let finished = process.processIdentifier
        process.waitUntilExit()
        XCTAssertNil(AgentProcessWitness.record(for: finished), "a reaped process has no record")
        XCTAssertNil(AgentProcessWitness.identity(forReportedParent: String(finished)))
        XCTAssertEqual(AgentProcessWitness.lookup(finished), .absent, "and the kernel says so, rather than failing")
        XCTAssertEqual(AgentProcessWitness.state(of: own), .alive)
        XCTAssertEqual(AgentProcessWitness.state(of: AgentProcessIdentity(
            processIdentifier: finished, startSeconds: own.startSeconds, startMicroseconds: own.startMicroseconds)), .gone)
        XCTAssertEqual(AgentProcessWitness.state(of: AgentProcessIdentity(
            processIdentifier: getpid(), startSeconds: own.startSeconds - 1, startMicroseconds: own.startMicroseconds)),
                       .gone, "this pid, but not the process that was reported")
    }

    /// A killed Agent whose parent has not collected it yet is still listed
    /// by the kernel. It has exited all the same.
    func testAKilledProcessIsGoneBeforeAndAfterItIsCollected() throws {
        var pid: pid_t = 0
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
        defer { arguments.forEach { free($0) } }
        XCTAssertEqual(posix_spawn(&pid, "/bin/sleep", nil, nil, arguments, nil), 0)
        let identity = try XCTUnwrap(AgentProcessWitness.identity(forReportedParent: String(pid)))
        XCTAssertEqual(identity.processIdentifier, pid)
        XCTAssertEqual(AgentProcessWitness.state(of: identity), .alive)

        XCTAssertEqual(kill(pid, SIGKILL), 0)
        let deadline = Date().addingTimeInterval(5)
        while AgentProcessWitness.state(of: identity) != .gone, Date() < deadline { usleep(10_000) }
        XCTAssertEqual(AgentProcessWitness.state(of: identity), .gone, "exited, though nobody has collected it")
        XCTAssertEqual(AgentProcessWitness.lookup(pid), .absent)

        var status: Int32 = 0
        XCTAssertEqual(waitpid(pid, &status, 0), pid)
        XCTAssertEqual(AgentProcessWitness.state(of: identity), .gone)
    }

    /// Ending a session needs to know the process exited. A question the
    /// kernel did not answer is not that.
    func testGoneIsToldApartFromNotKnown() {
        let identity = AgentProcessIdentity(processIdentifier: 400, startSeconds: 42, startMicroseconds: 7)
        XCTAssertEqual(AgentProcessWitness.state(of: identity) { _ in .found(self.record("node", parent: 1, start: 42)) }, .alive)
        XCTAssertEqual(AgentProcessWitness.state(of: identity) { _ in .found(self.record("node", parent: 1, start: 99)) }, .gone)
        XCTAssertEqual(AgentProcessWitness.state(of: identity) { _ in .absent }, .gone)
        XCTAssertEqual(AgentProcessWitness.state(of: identity) { _ in .failed }, .unknown)
    }

    /// A process counts as the Agent's only if it was already older, when a
    /// hook reported it, than any hook may run. A helper started for one
    /// hook cannot be.
    func testOnlyAProcessOlderThanAnyHookIsEstablished() {
        XCTAssertGreaterThan(AgentProcessWitness.establishedAge,
                             TimeInterval(LocalHooksInstaller.launcherActionTimeoutSeconds))
        let reported = Date(timeIntervalSince1970: 1_800_000_000)
        func started(_ secondsBefore: Double) -> AgentProcessIdentity {
            let start = reported.timeIntervalSince1970 - secondsBefore
            return AgentProcessIdentity(processIdentifier: 400, startSeconds: Int(start.rounded(.down)),
                                        startMicroseconds: Int((start - start.rounded(.down)) * 1_000_000))
        }
        XCTAssertFalse(AgentProcessWitness.isEstablished(started(0), reportedAt: reported))
        XCTAssertFalse(AgentProcessWitness.isEstablished(started(95), reportedAt: reported))
        XCTAssertFalse(AgentProcessWitness.isEstablished(started(119.5), reportedAt: reported))
        XCTAssertTrue(AgentProcessWitness.isEstablished(started(120), reportedAt: reported))
        XCTAssertTrue(AgentProcessWitness.isEstablished(started(86_400), reportedAt: reported))
        XCTAssertFalse(AgentProcessWitness.isEstablished(started(-30), reportedAt: reported), "a start in the future")
    }
}

/// The sweep with a witness. A vacant terminal ends the session only once
/// the Agent process is gone too; a terminal still in use ends it only when
/// an established Agent process is known to have exited.
final class VacantTerminalWithLiveAgentTests: XCTestCase {
    private let id = "11111111-1111-4111-8111-111111111111"
    /// Started in 1970: established for any event of this century.
    private let agent = AgentProcessIdentity(processIdentifier: 4242, startSeconds: 10, startMicroseconds: 0)

    /// A process that started `seconds` before now.
    private func process(startedBefore seconds: TimeInterval, now: Date = .now, pid: Int32 = 5151) -> AgentProcessIdentity {
        AgentProcessIdentity(processIdentifier: pid,
                             startSeconds: Int(now.timeIntervalSince1970 - seconds), startMicroseconds: 0)
    }

    private func event(agent: AgentProcessIdentity?, tty: String? = "ttys001") -> LocalAgentEvent {
        LocalAgentEvent(
            sessionId: id, cwd: "/Users/dev/Code/app",
            jumpContext: SessionJumpContext(terminalProgram: "ghostty", tty: tty),
            action: .running
        ).withAgentProcess(agent)
    }

    func testTheConnectorReportsTheWitnessWithItsCandidate() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(agent: agent), now: start)
        var candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(60), quietFor: 45)
        XCTAssertEqual(candidates.first?.agentProcess, agent)
        XCTAssertEqual(candidates.first?.agentProcessIsEstablished, true)

        // A later event without a witness keeps the one already known.
        _ = await connector.apply(event(agent: nil), now: start.addingTimeInterval(61))
        candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45)
        XCTAssertEqual(candidates.first?.agentProcess, agent)
        XCTAssertEqual(candidates.first?.agentProcessIsEstablished, true)

        // It leaves with the session.
        _ = await connector.apply(LocalAgentEvent(sessionId: id, action: .sessionEnd), now: start.addingTimeInterval(201))
        _ = await connector.apply(event(agent: nil), now: start.addingTimeInterval(202))
        candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(400), quietFor: 45)
        XCTAssertNil(candidates.first?.agentProcess)
        XCTAssertEqual(candidates.first?.agentProcessIsEstablished, false)
    }

    func testAProcessBecomesEstablishedByLastingAndAnotherOneStartsOver() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let young = process(startedBefore: 5, now: start)
        _ = await connector.apply(event(agent: young), now: start)
        var candidate = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(60), quietFor: 45).first
        XCTAssertEqual(candidate?.agentProcess, young)
        XCTAssertEqual(candidate?.agentProcessIsEstablished, false, "five seconds old: it may be a helper")

        // The same process, reported again two minutes into its life.
        _ = await connector.apply(event(agent: young), now: start.addingTimeInterval(116))
        candidate = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(300), quietFor: 45).first
        XCTAssertEqual(candidate?.agentProcessIsEstablished, true)

        // Another process behind the same session has to earn it again.
        let replacement = process(startedBefore: 1, now: start.addingTimeInterval(301), pid: 6262)
        _ = await connector.apply(event(agent: replacement), now: start.addingTimeInterval(301))
        candidate = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(500), quietFor: 45).first
        XCTAssertEqual(candidate?.agentProcess, replacement)
        XCTAssertEqual(candidate?.agentProcessIsEstablished, false)
    }

    /// A process id that comes around again is another process.
    func testBeingEstablishedDoesNotPassToALaterProcessWithTheSameId() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(agent: agent), now: start)
        let reused = AgentProcessIdentity(processIdentifier: agent.processIdentifier,
                                          startSeconds: Int(start.timeIntervalSince1970) + 9, startMicroseconds: 0)
        _ = await connector.apply(event(agent: reused), now: start.addingTimeInterval(10))
        let candidate = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45).first
        XCTAssertEqual(candidate?.agentProcess, reused)
        XCTAssertEqual(candidate?.agentProcessIsEstablished, false)
    }

    func testTheSweepCanEstablishOnlyTheProcessTheSessionStillReports() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let young = process(startedBefore: 5, now: start)
        _ = await connector.apply(event(agent: young), now: start)

        await connector.establishAgentProcess(id: id, process(startedBefore: 5, now: start, pid: 7373))
        await connector.establishAgentProcess(id: "another-session", young)
        var candidate = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45).first
        XCTAssertEqual(candidate?.agentProcessIsEstablished, false)

        await connector.establishAgentProcess(id: id, young)
        candidate = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45).first
        XCTAssertEqual(candidate?.agentProcess, young)
        XCTAssertEqual(candidate?.agentProcessIsEstablished, true)
    }

    /// Without a terminal there is nothing here that says how the host
    /// keeps its processes, so such a session is never checked this way.
    func testASessionThatReportedNoTerminalIsNotChecked() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(agent: agent, tty: nil), now: start)
        let candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45)
        XCTAssertTrue(candidates.isEmpty)
    }

    func testWhatCountsAsTheAgentBeingGone() {
        typealias State = AgentProcessWitness.State
        func gone(_ terminal: TerminalSessionLiveness.Verdict, _ agent: State?, established: Bool) -> Bool {
            TaskStore.agentIsGone(terminal: terminal, agent: agent, agentIsEstablished: established)
        }
        // A terminal back at its prompt: gone, unless the Agent lives on.
        XCTAssertTrue(gone(.vacant, nil, established: false))
        XCTAssertTrue(gone(.vacant, .gone, established: false))
        XCTAssertFalse(gone(.vacant, .unknown, established: false), "not answered is not gone")
        XCTAssertFalse(gone(.vacant, .unknown, established: true))
        XCTAssertFalse(gone(.vacant, .alive, established: false))
        XCTAssertFalse(gone(.vacant, .alive, established: true))
        // Any other terminal: only an established Agent process that exited.
        for terminal in [TerminalSessionLiveness.Verdict.occupied, .unknown] {
            XCTAssertTrue(gone(terminal, .gone, established: true), "\(terminal)")
            XCTAssertFalse(gone(terminal, .gone, established: false), "it may have been a helper")
            XCTAssertFalse(gone(terminal, .unknown, established: true), "not answered is not gone")
            XCTAssertFalse(gone(terminal, .alive, established: true))
            XCTAssertFalse(gone(terminal, nil, established: false))
            XCTAssertFalse(gone(terminal, nil, established: true))
        }
    }

    @MainActor
    func testAnAgentThatOutlivedItsTerminalKeepsItsSession() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let later = Date.now.addingTimeInterval(120)

        for round in 0..<4 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30),
                                             verdict: { _ in .vacant }, agentState: { _ in .alive })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id], "the terminal is gone but the Agent is not")

        // Once the Agent exits, the vacant terminal counts again: two rounds.
        await store.sweepVacantTerminals(now: later.addingTimeInterval(150),
                                         verdict: { _ in .vacant }, agentState: { _ in .gone })
        XCTAssertEqual(store.tasks.map(\.id), [id])
        await store.sweepVacantTerminals(now: later.addingTimeInterval(180),
                                         verdict: { _ in .vacant }, agentState: { _ in .gone })
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    /// The tab is still open and its prompt keeps a helper running, or the
    /// user started something else in it. The terminal looks busy for as
    /// long as that lasts; the Agent's own exit is what ends the session.
    @MainActor
    func testAKilledAgentEndsItsSessionThoughItsTerminalIsStillInUse() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let later = Date.now.addingTimeInterval(120)

        await store.sweepVacantTerminals(now: later, verdict: { _ in .occupied }, agentState: { _ in .gone })
        XCTAssertEqual(store.tasks.map(\.id), [id], "one finding is not enough")
        await store.sweepVacantTerminals(now: later.addingTimeInterval(30),
                                         verdict: { _ in .occupied }, agentState: { _ in .gone })
        XCTAssertTrue(store.tasks.isEmpty)

        // A terminal that cannot be read says nothing either way.
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        await store.sweepVacantTerminals(now: later.addingTimeInterval(300),
                                         verdict: { _ in .unknown }, agentState: { _ in .gone })
        XCTAssertEqual(store.tasks.map(\.id), [id])
        await store.sweepVacantTerminals(now: later.addingTimeInterval(330),
                                         verdict: { _ in .unknown }, agentState: { _ in .gone })
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    /// Gemini, Copilot, Kimi and Qwen send no hook while a turn runs, and
    /// Claude Code none while it waits on a prompt. Their last hook finds a
    /// process seconds old. The sweep, seeing it still alive minutes later,
    /// learns what the hook could not.
    @MainActor
    func testAProcessSeenAliveLongEnoughIsEstablishedWithoutAnotherHook() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: process(startedBefore: 30)))

        // Fifty seconds on it is alive but could still be a helper.
        let early = Date.now.addingTimeInterval(50)
        await store.sweepVacantTerminals(now: early, verdict: { _ in .occupied }, agentState: { _ in .alive })
        for round in 1...2 {
            await store.sweepVacantTerminals(now: early.addingTimeInterval(Double(round) * 30 - 25),
                                             verdict: { _ in .occupied }, agentState: { _ in .gone })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id], "alive at 80 seconds proves nothing")

        // Alive at two and a half minutes: no hook lives that long.
        let later = Date.now.addingTimeInterval(120)
        await store.sweepVacantTerminals(now: later, verdict: { _ in .occupied }, agentState: { _ in .alive })
        XCTAssertEqual(store.tasks.map(\.id), [id])
        await store.sweepVacantTerminals(now: later.addingTimeInterval(30),
                                         verdict: { _ in .occupied }, agentState: { _ in .gone })
        XCTAssertEqual(store.tasks.map(\.id), [id])
        await store.sweepVacantTerminals(now: later.addingTimeInterval(60),
                                         verdict: { _ in .occupied }, agentState: { _ in .gone })
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    @MainActor
    func testASessionWithoutATerminalIsLeftAloneEvenWhenItsProcessIsGone() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent, tty: nil))
        let later = Date.now.addingTimeInterval(120)
        let asked = AskedTerminals()
        for round in 0..<3 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30),
                                             verdict: { tty in asked.record(tty); return .vacant },
                                             agentState: { _ in .gone })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id])
        XCTAssertTrue(asked.all.isEmpty)
        _ = await store.shutdown()
    }

    /// With the terminal in use, nothing short of an established process
    /// that is known to have exited ends the session.
    @MainActor
    func testATerminalInUseIsNotOverruledByAnythingLess() async {
        // A process too young to be told from a helper, now gone.
        var store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: process(startedBefore: 5)))
        let later = Date.now.addingTimeInterval(120)
        for round in 0..<3 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30),
                                             verdict: { _ in .occupied }, agentState: { _ in .gone })
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30 + 5),
                                             verdict: { _ in .unknown }, agentState: { _ in .gone })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id], "a helper's exit is not evidence that the session ended")
        _ = await store.shutdown()

        // An established process the kernel would not answer about, then
        // one that is alive, with an unanswered round resetting the count.
        store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let states: [AgentProcessWitness.State] = [.unknown, .unknown, .alive, .alive, .gone, .unknown, .gone, .alive]
        for (round, state) in states.enumerated() {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30),
                                             verdict: { _ in .occupied }, agentState: { _ in state })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id], "two findings must follow one another")

        // No witness at all: exactly the rule there was before.
        await store.ingestLocalAgentEvent(source: "claude-code", event: LocalAgentEvent(sessionId: id, action: .sessionEnd))
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: nil))
        for round in 0..<3 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(600 + Double(round) * 30),
                                             verdict: { _ in .occupied }, agentState: { _ in .gone })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id])
        _ = await store.shutdown()
    }

    /// The whole case against the real kernel: a pseudo-terminal whose shell
    /// keeps a helper running, an Agent beside it, and the Agent killed.
    /// Nothing is injected but the clock. The terminal reads as in use
    /// throughout, and the session ends because its process is gone.
    @MainActor
    func testAKilledAgentInARealTerminalThatStaysBusyEndsItsSession() async throws {
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        script.arguments = ["-q", "/dev/null", "/bin/sh", "-c",
                            "tty; /bin/sleep 120 & echo helper:$!; /bin/sleep 121 & echo agent:$!; wait"]
        script.standardInput = FileHandle.nullDevice
        let output = Pipe()
        script.standardOutput = output
        script.standardError = FileHandle.nullDevice
        try script.run()
        var helper: pid_t?
        defer {
            if let helper { kill(helper, SIGKILL) }
            if script.isRunning { script.terminate() }
        }

        var text = ""
        func number(after label: String) -> pid_t? {
            guard let range = text.range(of: "\(label):[0-9]+", options: .regularExpression) else { return nil }
            return pid_t(text[range].dropFirst(label.count + 1))
        }
        // Until the Agent's line is complete. The terminal ends lines with a
        // carriage return and a line feed, which is one character to Swift,
        // so the end of the line is looked for as a pattern.
        let readDeadline = Date().addingTimeInterval(5)
        while text.range(of: #"agent:[0-9]+\s"#, options: .regularExpression) == nil, Date() < readDeadline {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            text += String(decoding: chunk, as: UTF8.self)
        }
        let ttyRange = try XCTUnwrap(text.range(of: #"ttys[0-9]+"#, options: .regularExpression), text.debugDescription)
        let tty = String(text[ttyRange])
        helper = try XCTUnwrap(number(after: "helper"), text.debugDescription)
        let agentPid = try XCTUnwrap(number(after: "agent"), text.debugDescription)
        // The shell forks before it becomes `sleep`; until then the process
        // is still a shell by name and the walk would step over it.
        let started = Date().addingTimeInterval(5)
        while AgentProcessWitness.record(for: agentPid)?.name != "sleep", Date() < started { usleep(10_000) }
        let witness = try XCTUnwrap(AgentProcessWitness.identity(forReportedParent: String(agentPid)))
        XCTAssertEqual(witness.processIdentifier, agentPid)

        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: witness, tty: tty))

        // Minutes later the Agent is still there: seen alive at that age,
        // it is established without another hook.
        let later = Date.now.addingTimeInterval(200)
        await store.sweepVacantTerminals(now: later)
        XCTAssertEqual(store.tasks.map(\.id), [id])

        XCTAssertEqual(kill(agentPid, SIGKILL), 0)
        let deadline = Date().addingTimeInterval(5)
        while AgentProcessWitness.state(of: witness) != .gone, Date() < deadline { usleep(10_000) }
        XCTAssertEqual(AgentProcessWitness.state(of: witness), .gone)
        XCTAssertEqual(TerminalSessionLiveness.verdict(forTTY: tty), .occupied, "the helper still holds \(tty)")

        await store.sweepVacantTerminals(now: later.addingTimeInterval(30))
        XCTAssertEqual(store.tasks.map(\.id), [id], "one finding is not enough")
        XCTAssertEqual(TerminalSessionLiveness.verdict(forTTY: tty), .occupied)
        await store.sweepVacantTerminals(now: later.addingTimeInterval(60))
        XCTAssertTrue(store.tasks.isEmpty, "the Agent is gone, whatever else the tab is doing")
        _ = await store.shutdown()
    }

    /// Two findings add up only when they are about the same untouched
    /// session. An event in between starts the count again, however long
    /// ago the first finding was.
    @MainActor
    func testAnEventBetweenTwoFindingsStartsTheCountAgain() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let later = Date.now.addingTimeInterval(120)
        await store.sweepVacantTerminals(now: later, verdict: { _ in .occupied }, agentState: { _ in .gone })

        // The same process sends one more event before it dies.
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        await store.sweepVacantTerminals(now: later.addingTimeInterval(600),
                                         verdict: { _ in .occupied }, agentState: { _ in .gone })
        XCTAssertEqual(store.tasks.map(\.id), [id], "the earlier finding was about a session that then spoke")
        await store.sweepVacantTerminals(now: later.addingTimeInterval(630),
                                         verdict: { _ in .occupied }, agentState: { _ in .gone })
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    /// A session resumed by a new process reports that process; the old
    /// one's exit no longer says anything about it.
    @MainActor
    func testASessionResumedByANewProcessIsNotEndedByTheOldOnesExit() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let later = Date.now.addingTimeInterval(60)
        await store.sweepVacantTerminals(now: later, verdict: { _ in .occupied }, agentState: { _ in .gone })
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: process(startedBefore: 1)))
        for round in 1...3 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 10),
                                             verdict: { _ in .occupied }, agentState: { _ in .gone })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id])
        _ = await store.shutdown()
    }
}

private final class AskedTerminals: @unchecked Sendable {
    private let lock = NSLock()
    private var ttys: [String] = []
    var all: [String] { lock.withLock { ttys } }
    func record(_ tty: String) { lock.withLock { ttys.append(tty) } }
}
