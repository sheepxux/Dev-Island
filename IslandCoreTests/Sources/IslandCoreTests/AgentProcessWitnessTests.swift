import Foundation
import XCTest
@testable import IslandCore

/// The Agent process behind a hook is a second witness for the terminal
/// liveness sweep. It can keep a session whose terminal is gone; it can
/// never end one.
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
    }
}

/// The sweep with a witness: a vacant terminal ends the session only once
/// the Agent process is gone too.
final class VacantTerminalWithLiveAgentTests: XCTestCase {
    private let id = "11111111-1111-4111-8111-111111111111"
    private let agent = AgentProcessIdentity(processIdentifier: 4242, startSeconds: 10, startMicroseconds: 0)

    private func event(agent: AgentProcessIdentity?) -> LocalAgentEvent {
        LocalAgentEvent(
            sessionId: id, cwd: "/Users/dev/Code/app",
            jumpContext: SessionJumpContext(terminalProgram: "ghostty", tty: "ttys001"),
            action: .running
        ).withAgentProcess(agent)
    }

    func testTheConnectorReportsTheWitnessWithItsCandidate() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(agent: agent), now: start)
        var candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(60), quietFor: 45)
        XCTAssertEqual(candidates.first?.agentProcess, agent)

        // A later event without a witness keeps the one already known.
        _ = await connector.apply(event(agent: nil), now: start.addingTimeInterval(61))
        candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(200), quietFor: 45)
        XCTAssertEqual(candidates.first?.agentProcess, agent)

        // It leaves with the session.
        _ = await connector.apply(LocalAgentEvent(sessionId: id, action: .sessionEnd), now: start.addingTimeInterval(201))
        _ = await connector.apply(event(agent: nil), now: start.addingTimeInterval(202))
        candidates = await connector.terminalLivenessCandidates(now: start.addingTimeInterval(400), quietFor: 45)
        XCTAssertNil(candidates.first?.agentProcess)
    }

    @MainActor
    func testAnAgentThatOutlivedItsTerminalKeepsItsSession() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let later = Date.now.addingTimeInterval(120)

        for round in 0..<4 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30),
                                             verdict: { _ in .vacant }, agentIsAlive: { _ in true })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id], "the terminal is gone but the Agent is not")

        // Once the Agent exits, the vacant terminal counts again: two rounds.
        await store.sweepVacantTerminals(now: later.addingTimeInterval(150),
                                         verdict: { _ in .vacant }, agentIsAlive: { _ in false })
        XCTAssertEqual(store.tasks.map(\.id), [id])
        await store.sweepVacantTerminals(now: later.addingTimeInterval(180),
                                         verdict: { _ in .vacant }, agentIsAlive: { _ in false })
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    @MainActor
    func testTheWitnessNeverEndsASessionWhoseTerminalIsStillInUse() async {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: event(agent: agent))
        let later = Date.now.addingTimeInterval(120)
        for round in 0..<3 {
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30),
                                             verdict: { _ in .occupied }, agentIsAlive: { _ in false })
            await store.sweepVacantTerminals(now: later.addingTimeInterval(Double(round) * 30 + 5),
                                             verdict: { _ in .unknown }, agentIsAlive: { _ in false })
        }
        XCTAssertEqual(store.tasks.map(\.id), [id], "a missing witness is not evidence that the session ended")
        _ = await store.shutdown()
    }
}
