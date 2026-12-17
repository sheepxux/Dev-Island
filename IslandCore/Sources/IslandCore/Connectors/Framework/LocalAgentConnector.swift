import Foundation

/// Transient owner metadata from the same actor publication as `task`.
/// It is deliberately separate from AgentTask and its persisted history.
public struct LocalAgentConnectorRow: Sendable {
    public let task: AgentTask
    public let acceptedRevision: UInt64
    public let generationID: String?
    public let action: LocalAgentEvent.Action
    public let runtimeOrigin: LocalAgentRuntimeOrigin?
    /// Trusted caller context at the moment this row's lifecycle was accepted.
    /// This value is never decoded from an agent payload or persisted.
    public let acceptedContext: UInt64?

    public init(task: AgentTask, acceptedRevision: UInt64, generationID: String?,
                action: LocalAgentEvent.Action, runtimeOrigin: LocalAgentRuntimeOrigin?,
                acceptedContext: UInt64? = nil) {
        self.task = task
        self.acceptedRevision = acceptedRevision
        self.generationID = generationID
        self.action = action
        self.runtimeOrigin = runtimeOrigin
        self.acceptedContext = acceptedContext
    }
}

/// Full, bounded publication; consumers must fence by publicationRevision
/// before replacing either tasks or their matching owner metadata.
public struct LocalAgentConnectorReceipt: Sendable {
    public let publicationRevision: UInt64
    public let acceptedMutation: Bool
    /// The accepted mutation only refreshed `currentActivity` of a session
    /// that was already running. Publishers may coalesce such refreshes;
    /// every status change still publishes immediately.
    public let isActivityRefresh: Bool
    public let rows: [LocalAgentConnectorRow]
    public let tasks: [AgentTask]
}

/// The one connector for all local, event-sourced agents.
///
/// State machine over normalized `LocalAgentEvent`s: session bookkeeping
/// lives in `LocalSessionTable`, out-of-order delivery is handled by the
/// generation guard. Per-agent behavior lives entirely in the descriptor's
/// payload mapping — this actor has no agent-specific branches.
///
/// ## Generation guard
///
/// Agents that dispatch hook processes asynchronously (Cursor) can deliver
/// events out of order. Events carrying a `generationId` get two guards:
///
/// 1. A late stop from a generation explicitly *superseded* by a newer
///    prompt is dropped (an aborted turn must not repaint the session that
///    already moved on).
/// 2. A late prompt for a generation that already *stopped* is dropped
///    (a finished generation must not resurrect as running).
///
/// Unknown generations always apply — generation IDs aren't ordered, so
/// "not yet superseded" is the only safe staleness signal. Events without
/// a `generationId` bypass the guard entirely, so agents with synchronous
/// delivery (Claude Code, Codex) get plain apply-everything semantics.
public actor LocalAgentConnector: AgentConnector {

    public static let finishedTTL = LocalSessionTable.finishedTTL
    public static let staleTTL = LocalSessionTable.staleTTL
    public static let maximumSessions = LocalSessionTable.maximumSessions

    /// Per-session bookkeeping caps so a pathological long-lived session
    /// can't grow memory unboundedly; evicting (unordered) extras only
    /// degrades the guard back to "apply everything", never corrupts state.
    private static let maxTrackedGenerations = 64

    public let source: String
    private let displayName: String

    private var table: LocalSessionTable
    /// The Agent process last seen behind each session's hooks, and whether
    /// it had already been running long enough, when a hook reported it,
    /// for its exit to count as the session's end.
    private struct AgentWitness {
        let identity: AgentProcessIdentity
        let isEstablished: Bool
    }
    private var agentProcesses: [String: AgentWitness] = [:]
    /// Latest generation seen per session (from its prompt event).
    private var currentGeneration: [String: String] = [:]
    /// Generations replaced by a newer prompt; their stops are stale.
    private var supersededGenerations: [String: Set<String>] = [:]
    /// Generations that already received a stop; their prompts are stale.
    private var stoppedGenerations: [String: Set<String>] = [:]
    private var runObservations = LocalRunObservationTable()
    private var subagentActivities = LocalSubagentActivityTable()
    private var openClawSubagents = OpenClawSubagentActivityTable()
    private var publicationRevision: UInt64 = 0
    private var acceptedRevision: UInt64 = 0
    private var ownerMetadata: [String: LocalAgentConnectorRow] = [:]

    public init(descriptor: LocalAgentDescriptor) {
        self.source = descriptor.source
        self.displayName = descriptor.displayName
        self.table = LocalSessionTable(
            source: descriptor.source,
            displayName: descriptor.displayName
        )
    }

    // MARK: - AgentConnector

    public func fetchTasks() async throws -> [AgentTask] {
        snapshot()
    }

    nonisolated public func openInBrowser(taskId: String) {
        // URL opening is handled by TaskStore.openTaskInBrowser(id:).
    }

    public func stop(taskId: String) async throws {
        // Local sessions can't be stopped remotely — no-op by design.
    }

    // MARK: - Event ingestion

    /// Apply one normalized hook event and return the updated snapshot.
    /// `nil` events (undecodable / no session id) still prune the table so
    /// TTL expiry doesn't depend on decodable traffic.
    public func apply(_ event: LocalAgentEvent?, now: Date = .now) -> [AgentTask] {
        applyWithReceipt(event, now: now).tasks
    }

    public func applyWithReceipt(_ event: LocalAgentEvent?, now: Date = .now,
                                 context: UInt64? = nil) -> LocalAgentConnectorReceipt {
        publicationRevision &+= 1
        table.prune(now: now)
        pruneBookkeeping(now: now)

        guard let event else { return receipt(acceptedMutation: false) }
        guard let id = LocalAgentEvent.validSessionId(event.sessionId) else {
            return receipt(acceptedMutation: false)
        }

        if let observation = event.openClawSubagentObservation {
            guard source == "openclaw", case .ignored = event.action,
                  id == observation.childSessionKey else { return receipt(acceptedMutation: false) }
            openClawSubagents.apply(observation,
                owner: table.snapshot().first { $0.id == observation.parentSessionKey },
                acceptsStart: runObservations.acceptsChildStart(observerId: observation.observerId,
                    parentSessionId: observation.parentSessionKey, parentRunId: observation.parentRunId,
                    sequence: observation.sequence), now: now)
            pruneBookkeeping(now: now)
            return receipt(acceptedMutation: false)
        }
        if let activity = event.subagentActivity {
            guard case .ignored = event.action,
                  let owner = table.snapshot().first(where: { $0.id == id }) else { return receipt(acceptedMutation: false) }
            subagentActivities.apply(activity, owner: owner, now: now)
            pruneBookkeeping(now: now)
            return receipt(acceptedMutation: false)
        }

        if let compaction = event.compaction {
            // A note on a session that is already known; it starts none,
            // and leaves the session's status and generation guards alone.
            guard case .ignored = event.action else { return receipt(acceptedMutation: false) }
            let changed = table.annotate(id: id) { task in
                task.compactingSince = compaction == .started ? now : nil
            }
            if changed { acceptedRevision &+= 1 }
            return receipt(acceptedMutation: changed, isActivityRefresh: changed)
        }

        var action = event.action
        if let observation = event.runObservation {
            let resolution = runObservations.resolve(observation, sessionId: id)
            if resolution.removeAllTasks {
                openClawSubagents.removeAll()
                for task in table.snapshot() { table.remove(id: task.id) }
                pruneBookkeeping(now: now)
            }
            guard let resolvedAction = resolution.action else { return receipt(acceptedMutation: false) }
            action = resolvedAction
        }

        var accepted = false
        var isActivityRefresh = false
        switch action {
        case .ignored:
            break

        case .running:
            if let generation = event.generationId {
                // Guard 2: this generation already stopped — don't
                // resurrect it (its stop outraced this prompt).
                if stoppedGenerations[id]?.contains(generation) == true {
                    IslandLogger.webhook.debug("\(self.displayName): dropping stale prompt (generation already stopped)")
                    break
                }
                if event.rejectsSupersededGenerationRestart,
                   supersededGenerations[id]?.contains(generation) == true {
                    IslandLogger.webhook.debug("\(self.displayName): dropping stale activity (generation superseded)")
                    break
                }
                if let previous = currentGeneration[id], previous != generation {
                    insertCapped(&supersededGenerations[id, default: []], previous)
                }
                currentGeneration[id] = generation
            }
            // A tool call inside an already-running session changes only the
            // display activity. A new prompt (no activity) starts a fresh turn
            // and clears the previous tool from the island.
            isActivityRefresh = event.toolActivity != nil
                && table.snapshot().first { $0.id == id }?.status == .running
            table.upsert(
                id: id,
                cwd: event.cwd,
                jumpContext: event.jumpContext,
                now: now
            ) { task in
                task.status = .running
                task.currentPhase = nil
                task.waitingMessage = nil
                task.currentActivity = event.toolActivity
                // Any sign of life from the session means compaction is over.
                task.compactingSince = nil
                if event.startsSession { task.sessionStartedAt = now }
                task.sessionTitle = AgentSessionTitle.merging(task.sessionTitle, with: event.sessionTitle)
                // Each new prompt replaces the last; tool events carry none.
                if let prompt = event.latestPrompt { task.latestPrompt = prompt }
            }
            accepted = true

        case .waiting(let phase, let message):
            // No shipped agent emits versioned waiting events today
            // (Claude/Codex carry no generationId, Cursor has no waiting),
            // but the generic guarantee must hold for future descriptors:
            // a waiting event from a known-stale generation is dropped.
            if let generation = event.generationId,
               supersededGenerations[id]?.contains(generation) == true
                || stoppedGenerations[id]?.contains(generation) == true {
                IslandLogger.webhook.debug("\(self.displayName): dropping stale waiting event (finished generation)")
                break
            }
            table.upsert(
                id: id,
                cwd: event.cwd,
                jumpContext: event.jumpContext,
                now: now
            ) { task in
                task.status = .waiting
                task.currentPhase = phase
                task.waitingMessage = message
                task.compactingSince = nil
            }
            accepted = true

        case .completed(let phase):
            guard stopApplies(id: id, generation: event.generationId) else { break }
            table.upsert(
                id: id,
                cwd: event.cwd,
                jumpContext: event.jumpContext,
                now: now
            ) { task in
                task.status = .completed
                task.currentPhase = phase
                task.waitingMessage = nil
                task.currentActivity = nil
                task.compactingSince = nil
            }
            accepted = true

        case .failed(let phase):
            guard stopApplies(id: id, generation: event.generationId) else { break }
            table.upsert(
                id: id,
                cwd: event.cwd,
                jumpContext: event.jumpContext,
                now: now
            ) { task in
                task.status = .failed
                task.currentPhase = phase
                task.waitingMessage = nil
                task.currentActivity = nil
                task.compactingSince = nil
            }
            accepted = true

        case .sessionEnd:
            accepted = table.snapshot().contains { $0.id == id }
            table.remove(id: id)
            currentGeneration.removeValue(forKey: id)
            supersededGenerations.removeValue(forKey: id)
            stoppedGenerations.removeValue(forKey: id)
        }

        if accepted {
            acceptedRevision &+= 1
            if let task = table.snapshot().first(where: { $0.id == id }) {
                ownerMetadata[id] = LocalAgentConnectorRow(task: task,
                    acceptedRevision: acceptedRevision, generationID: event.generationId,
                    action: action, runtimeOrigin: event.runtimeOrigin, acceptedContext: context)
            }
        }

        if let process = event.agentProcess, table.contains(id: id) {
            // The same process stays established once it was; another one
            // starts over.
            let already = agentProcesses[id].map { $0.identity == process && $0.isEstablished } ?? false
            agentProcesses[id] = AgentWitness(
                identity: process,
                isEstablished: already || AgentProcessWitness.isEstablished(process, reportedAt: now)
            )
        }

        // Capacity eviction can remove the just-applied or another session.
        // Do not retain generation guard state for anything no longer visible.
        pruneBookkeeping(now: now)
        return receipt(acceptedMutation: accepted, isActivityRefresh: accepted && isActivityRefresh)
    }

    // MARK: - Terminal liveness

    /// A live session that reported a terminal and has been quiet long
    /// enough to be worth checking against that terminal and its Agent
    /// process.
    public struct TerminalLivenessCandidate: Equatable, Sendable {
        public let id: String
        public let tty: String
        public let updatedAt: Date
        /// The Agent process behind the session's hooks, when one was
        /// reported. While it lives, a vacant terminal ends nothing.
        public let agentProcess: AgentProcessIdentity?
        /// Whether that process's exit may end the session by itself. See
        /// `AgentProcessWitness.establishedAge`.
        public let agentProcessIsEstablished: Bool
    }

    /// Running and waiting sessions with a reported TTY whose last event is
    /// at least `quietFor` old. A session that is still sending events is
    /// alive by definition and never a candidate. Nor is one that reported
    /// no terminal: how a host without one keeps its processes is not known
    /// here, so a process that ended there is not read as a session ending.
    public func terminalLivenessCandidates(now: Date = .now, quietFor: TimeInterval) -> [TerminalLivenessCandidate] {
        table.snapshot().compactMap { task in
            guard task.status == .running || task.status == .waiting,
                  let tty = task.jumpContext?.tty,
                  now.timeIntervalSince(task.updatedAt) >= quietFor else { return nil }
            let witness = agentProcesses[task.id]
            return TerminalLivenessCandidate(id: task.id, tty: tty, updatedAt: task.updatedAt,
                                             agentProcess: witness?.identity,
                                             agentProcessIsEstablished: witness?.isEstablished ?? false)
        }
    }

    /// The sweep saw this session's process alive when it was already older
    /// than any hook may run. That makes it the Agent's as surely as a hook
    /// reporting it at that age would. Ignored when the session has since
    /// reported another process.
    public func establishAgentProcess(id: String, _ process: AgentProcessIdentity) {
        guard let witness = agentProcesses[id], witness.identity == process, !witness.isEstablished else { return }
        agentProcesses[id] = AgentWitness(identity: process, isEstablished: true)
    }

    /// End a session whose Agent is gone (its terminal runs nothing but a
    /// shell, or its own established process has exited) exactly as its
    /// missing session-end event would have. `nil` when any event touched
    /// the session since it was observed: it is alive after all, and the
    /// caller must leave it alone.
    public func endSessionWithVacantTerminal(
        id: String, observedUpdatedAt: Date, now: Date = .now
    ) -> LocalAgentConnectorReceipt? {
        guard let task = table.snapshot().first(where: { $0.id == id }),
              task.status == .running || task.status == .waiting,
              task.updatedAt == observedUpdatedAt else { return nil }
        let receipt = applyWithReceipt(LocalAgentEvent(sessionId: id, action: .sessionEnd), now: now)
        return receipt.acceptedMutation ? receipt : nil
    }

    /// End a session whose host app quit, whatever state it was in, exactly
    /// as its missing session-end event would have. `nil` when any event
    /// touched the session since it was observed: it is alive after all. The
    /// row on the island may be newer than this one, never older: a request
    /// shown or answered there moves it without an event.
    public func endSessionWhoseHostQuit(
        id: String, observedUpdatedAt: Date, now: Date = .now
    ) -> LocalAgentConnectorReceipt? {
        guard let task = table.snapshot().first(where: { $0.id == id }),
              task.updatedAt <= observedUpdatedAt else { return nil }
        let receipt = applyWithReceipt(LocalAgentEvent(sessionId: id, action: .sessionEnd), now: now)
        return receipt.acceptedMutation ? receipt : nil
    }

    // MARK: - Generation guard

    /// Record the stop and decide whether it may repaint the session.
    /// Guard 1: stops from explicitly superseded generations are stale.
    private func stopApplies(id: String, generation: String?) -> Bool {
        guard let generation else { return true }
        insertCapped(&stoppedGenerations[id, default: []], generation)
        if supersededGenerations[id]?.contains(generation) == true {
            IslandLogger.webhook.debug("\(self.displayName): dropping stale stop (superseded generation)")
            return false
        }
        return true
    }

    /// Drop generation bookkeeping for sessions the table no longer tracks
    /// (TTL-pruned or crashed without a sessionEnd).
    private func pruneBookkeeping(now: Date) {
        let owners = table.snapshot()
        let live = Set(owners.map(\.id))
        agentProcesses = agentProcesses.filter { live.contains($0.key) }
        currentGeneration = currentGeneration.filter { live.contains($0.key) }
        supersededGenerations = supersededGenerations.filter { live.contains($0.key) }
        stoppedGenerations = stoppedGenerations.filter { live.contains($0.key) }
        ownerMetadata = ownerMetadata.filter { live.contains($0.key) }
        subagentActivities.prune(owners: owners, now: now)
        openClawSubagents.prune(owners: owners, now: now)
    }

    private func snapshot() -> [AgentTask] {
        table.snapshot() + subagentActivities.snapshot() + openClawSubagents.snapshot()
    }

    private func receipt(acceptedMutation: Bool, isActivityRefresh: Bool = false) -> LocalAgentConnectorReceipt {
        let owners = table.snapshot()
        let rows = owners.compactMap { task -> LocalAgentConnectorRow? in
            guard let metadata = ownerMetadata[task.id] else { return nil }
            return LocalAgentConnectorRow(task: task, acceptedRevision: metadata.acceptedRevision,
                generationID: metadata.generationID, action: metadata.action,
                runtimeOrigin: metadata.runtimeOrigin, acceptedContext: metadata.acceptedContext)
        }
        return LocalAgentConnectorReceipt(publicationRevision: publicationRevision,
            acceptedMutation: acceptedMutation, isActivityRefresh: isActivityRefresh, rows: rows,
            tasks: owners + subagentActivities.snapshot() + openClawSubagents.snapshot())
    }

    private func insertCapped(_ set: inout Set<String>, _ member: String) {
        set.insert(member)
        while set.count > Self.maxTrackedGenerations {
            set.removeFirst()
        }
    }
}
