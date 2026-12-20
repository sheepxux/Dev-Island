import AppKit
import Foundation

/// Follows only sessions already discovered by the existing local monitor.
/// The stream's unrelated conversation content is discarded after projection.
@MainActor
final class CodexDesktopQuestionService {
    typealias Connector = @MainActor @Sendable () async throws -> CodexDesktopConnection
    typealias DesktopRunning = @MainActor @Sendable () -> Bool
    typealias RetryWait = @MainActor @Sendable (UInt64) async throws -> Void
    typealias SnapshotWait = @MainActor @Sendable (UInt64) async throws -> Void

    private let coordinator: CodexQuestionCoordinator
    private let connect: Connector
    private let desktopIsRunning: DesktopRunning
    private let waitBeforeRetry: RetryWait
    private let waitBeforeOwnerRetry: RetryWait
    private let discoveryNow: @MainActor @Sendable () -> Date
    private let waitForSnapshot: SnapshotWait
    private var connection: CodexDesktopConnection?
    private var active = false
    private var generation = UUID()
    private var wanted: Set<String> = []
    private var taskDates: [String: Date] = [:]
    private var continuityCandidates: [String: CodexDesktopRunningCandidate] = [:]
    private struct RunningRefreshHold {
        let turn: CodexDesktopRunningTurn
        let binding: CodexQuestionBinding
        let refreshID: UUID
    }
    private var runningRefreshHolds: [String: RunningRefreshHold] = [:]
    private var owners: [String: String] = [:]
    private var revisions: [String: Int] = [:]
    private var snapshots: [String: CodexQuestionSnapshot] = [:]
    private var workingDirectories: [String: String] = [:]
    private var dirtyThreads: Set<String> = []
    private var lastDiscovery = Date.distantPast
    private var loop: Task<Void, Never>?
    private var reconciliation: Task<Void, Never>?
    private var ownerRetryTask: Task<Void, Never>?
    private var ownerRetryID: UUID?
    private var ownerRetryAttempt = 0
    private static let ownerRetryDelays: [UInt64] = [2, 4, 8]
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var refreshTaskIDs: [String: UUID] = [:]
    private var observers: [NSObjectProtocol] = []
    private struct SnapshotWaiter {
        let afterSequence: UInt64
        let continuation: CheckedContinuation<CodexQuestionSnapshot?, Never>
    }
    private var snapshotSequence: UInt64 = 0
    private var waiters: [String: [UUID: SnapshotWaiter]] = [:]

    init(coordinator: CodexQuestionCoordinator,
         connect: @escaping Connector = { try await CodexDesktopConnection.connect() },
         desktopIsRunning: @escaping DesktopRunning = {
             !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty
         },
         waitBeforeRetry: @escaping RetryWait = { seconds in
             try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
         },
         waitBeforeOwnerRetry: @escaping RetryWait = { seconds in
             try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
         },
         discoveryNow: @escaping @MainActor @Sendable () -> Date = { .now },
         waitForSnapshot: @escaping SnapshotWait = { nanoseconds in
             try await Task.sleep(nanoseconds: nanoseconds)
         }) {
        self.coordinator = coordinator
        self.connect = connect
        self.desktopIsRunning = desktopIsRunning
        self.waitBeforeRetry = waitBeforeRetry
        self.waitBeforeOwnerRetry = waitBeforeOwnerRetry
        self.discoveryNow = discoveryNow
        self.waitForSnapshot = waitForSnapshot
        coordinator.setQuestionScope([])
        coordinator.configureTransport(sender: { [weak self] submission in
            guard let self else { return .notApplied }
            return await self.send(submission)
        }, refresh: { [weak self] group, binding in
            await self?.refresh(conversationID: group.conversationID, binding: binding)
        })
        coordinator.configureCompletionReminderTransport { [weak self] conversationID, binding in
            await self?.refresh(conversationID: conversationID, binding: binding)
        }
        coordinator.configureNativeApprovalTransport(sender: { [weak self] entry, decision, revision in
            guard let self else { return .notApplied }
            return await self.sendApproval(entry, decision: decision, revision: revision)
        }, refresh: { [weak self] conversationID, binding in
            await self?.refresh(conversationID: conversationID, binding: binding)
        })
    }

    func updateTasks(_ tasks: [AgentTask],
                     continuityCandidates: [CodexDesktopRunningCandidate] = []) {
        let normal = Self.trackedSessionIDs(in: tasks)
        let nextTaskDates = Dictionary(tasks.filter { normal.contains($0.id) && $0.source == "codex" && $0.parentIdentity == nil }
            .map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { max($0, $1) })
        // Native proof changes nudge TaskStore's monitor, which can republish
        // identical source data. Only an advancing source timestamp (or a new
        // root) is activity; continuity/proof-only updates cannot spend or
        // bypass the bounded owner recovery wait.
        let sourceAdvanced = nextTaskDates.contains { thread, date in
            taskDates[thread].map { date > $0 } ?? true
        }
        taskDates = nextTaskDates
        var candidates: [String: CodexDesktopRunningCandidate] = [:]
        var ambiguous: Set<String> = []
        for candidate in continuityCandidates where candidate.turn.isValid {
            let thread = candidate.turn.taskIdentity.id
            guard wanted.contains(thread) || normal.contains(thread), !ambiguous.contains(thread) else { continue }
            if let previous = candidates[thread], previous.turn != candidate.turn {
                candidates.removeValue(forKey: thread)
                ambiguous.insert(thread)
            } else if candidates[thread].map({ $0.updatedAt >= candidate.updatedAt }) != true {
                candidates[thread] = candidate
            }
        }
        self.continuityCandidates = candidates
        reconcileWanted(rediscoverMissingOwners: sourceAdvanced)
    }

    /// A source candidate may keep an existing subscription through a native
    /// refresh. It cannot discover a conversation or make its task visible.
    private func reconcileWanted(rediscoverMissingOwners: Bool = true) {
        var dates = taskDates
        for (thread, candidate) in continuityCandidates where wanted.contains(thread) {
            guard active, let channel = connection, let owner = owners[thread],
                  coordinator.desktopConnectionState == .connected else { continue }
            let hold = runningRefreshHolds[thread]
            let refreshing = hold.map {
                $0.turn == candidate.turn && $0.binding == .init(epoch: channel.epoch, ownerClientID: owner)
                    && refreshTaskIDs[thread] == $0.refreshID
            } ?? false
            if coordinator.isDesktopRunningTurnCurrent(candidate.turn) || refreshing {
                dates[thread] = max(dates[thread] ?? .distantPast, candidate.updatedAt)
            }
        }
        let next = Set(dates.keys.sorted {
            dates[$0] == dates[$1] ? $0 < $1 : dates[$0]! > dates[$1]!
        }.prefix(16))
        runningRefreshHolds = runningRefreshHolds.filter { thread, hold in
            active && next.contains(thread) && continuityCandidates[thread]?.turn == hold.turn
                && owners[thread] == hold.binding.ownerClientID && connection?.epoch == hold.binding.epoch
        }
        let changed = wanted != next
        if changed { cancelOwnerRetry(resetBudget: true) }
        let added = next.subtracting(wanted)
        for thread in wanted.subtracting(next) {
            refreshTasks.removeValue(forKey: thread)?.cancel()
            refreshTaskIDs.removeValue(forKey: thread)
            runningRefreshHolds.removeValue(forKey: thread)
            for waiter in waiters.removeValue(forKey: thread)?.values ?? [:].values {
                waiter.continuation.resume(returning: nil)
            }
        }
        wanted = next
        // Scope withdrawal can synchronously call updateTasks again. Publish
        // the final private subscription state before invoking the coordinator.
        coordinator.setQuestionScope(next)
        coordinator.setDesktopRunningScope(next)
        guard wanted == next else { return }
        if changed { coordinator.setCompletionReminderScope(next) }
        // A synchronous exit/re-entry can retain its owner before unfollow
        // runs. That new scope still needs a fresh snapshot of its own.
        if active, let channel = connection {
            for thread in added {
                if let owner = owners[thread] {
                    scheduleSnapshot(thread: thread, binding: .init(epoch: channel.epoch, ownerClientID: owner))
                }
            }
        }
        if !changed {
            if rediscoverMissingOwners, wanted.contains(where: { owners[$0] == nil }),
               discoveryNow().timeIntervalSince(lastDiscovery) >= 5 {
                scheduleReconciliation()
            }
            return
        }
        scheduleReconciliation()
    }

    /// Family display uses local lifecycle metadata only. It must not expand
    /// Desktop subscriptions into child conversations or evict root sessions
    /// from the existing sixteen-conversation read boundary.
    static func trackedSessionIDs(in tasks: [AgentTask]) -> Set<String> {
        let candidates = tasks.filter {
            $0.source == "codex" && $0.parentIdentity == nil && UUID(uuidString: $0.id) != nil
        }.sorted { $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt }
        return Set(candidates.prefix(16).map(\.id))
    }

    func start() {
        guard !active else { return }
        active = true
        generation = UUID()
        coordinator.setDesktopConnectionState(desktopIsRunning() ? .connecting : .notRunning)
        let token = generation
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      application.bundleIdentifier == "com.openai.codex" else { return }
                Task { @MainActor [weak self] in self?.restartConnection(expectedGeneration: token) }
            })
        }
        runConnectionLoop()
    }

    /// Cancels immediately. The returned loop is only a completion handle;
    /// callers need not wait for a pending connection attempt to settle.
    @discardableResult
    func stop() -> Task<Void, Never>? {
        active = false
        generation = UUID()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        let precedingLoop = loop
        loop?.cancel(); loop = nil
        reconciliation?.cancel(); reconciliation = nil
        cancelOwnerRetry(resetBudget: true)
        refreshTasks.values.forEach { $0.cancel() }; refreshTasks.removeAll()
        refreshTaskIDs.removeAll()
        runningRefreshHolds.removeAll()
        let preceding = connection
        let subscriptions = owners
        connection = nil; owners.removeAll(); revisions.removeAll(); snapshots.removeAll()
        workingDirectories.removeAll()
        dirtyThreads.removeAll()
        finishWaiters()
        coordinator.disconnect()
        coordinator.setCapabilities(blocking: false, asynchronous: false)
        coordinator.setDesktopConnectionState(.stopped)
        reconcileWanted()
        // Closing the socket also removes router subscriptions if the peer has
        // already exited. Never keep a quit/sleep barrier waiting for a reply.
        Task {
            for (thread, owner) in subscriptions {
                try? await preceding?.follow(conversationID: thread, ownerClientID: owner, following: false)
            }
            await preceding?.close()
        }
        return precedingLoop
    }

    private func restartConnection(expectedGeneration: UUID) {
        guard active, generation == expectedGeneration else { return }
        stop()
        start()
    }

    /// A connection that lasted this long was a working one.
    static let stableConnection: Duration = .seconds(60)

    private func runConnectionLoop() {
        let token = generation
        loop = Task { [weak self] in
            var backoff: UInt64 = 2
            var previouslyConnected = false
            while let self, self.active, self.generation == token, !Task.isCancelled {
                do {
                    guard self.desktopIsRunning() else {
                        self.coordinator.setDesktopConnectionState(.notRunning)
                        try await self.waitBeforeRetry(backoff)
                        backoff = min(backoff * 2, 60)
                        continue
                    }
                    if self.coordinator.desktopConnectionState == .notRunning {
                        self.coordinator.setDesktopConnectionState(previouslyConnected ? .reconnecting : .connecting)
                    }
                    let channel = try await self.connect()
                    guard self.active, self.generation == token, !Task.isCancelled else {
                        await channel.close(); return
                    }
                    self.connection = channel
                    self.cancelOwnerRetry(resetBudget: true)
                    previouslyConnected = true
                    self.coordinator.bind(epoch: channel.epoch)
                    self.coordinator.setDesktopConnectionState(.connected)
                    // The reviewed Desktop version supports explicit one-shot
                    // async replies. Acceptance still requires the native echo;
                    // neither this flag nor an IPC ACK is a delivery receipt.
                    self.coordinator.setCapabilities(blocking: channel.supportsExactRequestActions,
                        asynchronous: channel.supportsAsynchronousQuestions,
                        nativeApprovals: channel.supportsExactRequestActions)
                    self.scheduleReconciliation()
                    let connectedAt = ContinuousClock.now
                    for await message in channel.messages {
                        guard self.active, self.generation == token, !Task.isCancelled else { break }
                        await self.receive(message, epoch: channel.epoch)
                    }
                    await channel.close()
                    // Only a connection that lasted starts the waits over. One
                    // a message breaks at once would break again: the same
                    // thread is followed and answers with the same message.
                    if connectedAt.duration(to: .now) >= Self.stableConnection { backoff = 2 }
                    guard self.active, self.generation == token, !Task.isCancelled else { return }
                    self.reconciliation?.cancel(); self.reconciliation = nil
                    self.cancelOwnerRetry(resetBudget: true)
                    self.refreshTasks.values.forEach { $0.cancel() }; self.refreshTasks.removeAll()
                    self.refreshTaskIDs.removeAll()
                    self.runningRefreshHolds.removeAll()
                    self.connection = nil
                    self.owners.removeAll(); self.revisions.removeAll(); self.snapshots.removeAll()
                    self.workingDirectories.removeAll()
                    self.dirtyThreads.removeAll()
                    self.finishWaiters()
                    self.coordinator.disconnect(epoch: channel.epoch)
                    self.coordinator.setCapabilities(blocking: false, asynchronous: false)
                    self.coordinator.setDesktopConnectionState(self.desktopIsRunning() ? .reconnecting : .notRunning)
                    self.reconcileWanted()
                } catch {
                    guard self.active, self.generation == token, !Task.isCancelled else { return }
                    self.coordinator.setDesktopConnectionState(Self.connectionState(
                        after: error, desktopIsRunning: self.desktopIsRunning(),
                        previouslyConnected: previouslyConnected))
                }
                do { try await self.waitBeforeRetry(backoff) }
                catch { return }
                backoff = min(backoff * 2, 60)
            }
        }
    }

    static func connectionState(after error: Error, desktopIsRunning: Bool,
                                previouslyConnected: Bool) -> CodexDesktopQuestionConnectionState {
        guard desktopIsRunning else { return .notRunning }
        switch error as? CodexDesktopConnectionError {
        case .unsupportedDesktopVersion: return .unsupportedVersion
        case .endpointUnavailable, .connectionClosed, .deadlineExceeded:
            return previouslyConnected ? .reconnecting : .unavailable
        default: return .unavailable
        }
    }

    private func scheduleReconciliation() {
        guard active, let channel = connection, reconciliation == nil else { return }
        // A real activity/owner event supersedes the delayed attempt. There is
        // only one discovery owner, and events do not replenish its retry budget.
        cancelOwnerRetry(resetBudget: false)
        let token = generation
        let initialWanted = wanted
        let initialQuestionTokens = Dictionary(uniqueKeysWithValues: wanted.compactMap { thread in
            coordinator.questionObservationToken(thread).map { (thread, $0) }
        })
        lastDiscovery = discoveryNow()
        reconciliation = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == token, self.connection?.epoch == channel.epoch {
                    self.reconciliation = nil
                    let scopeChanged = self.wanted != initialWanted || self.wanted.contains {
                        initialQuestionTokens[$0] != self.coordinator.questionObservationToken($0)
                    }
                    if scopeChanged { self.scheduleReconciliation() }
                    else { self.scheduleOwnerRetry() }
                }
            }
            for thread in self.owners.keys.filter({ !self.wanted.contains($0) }) {
                guard self.active, self.generation == token, self.connection?.epoch == channel.epoch,
                      !Task.isCancelled else { return }
                guard !self.wanted.contains(thread) else { continue }
                guard let owner = self.owners.removeValue(forKey: thread) else { continue }
                self.refreshTasks.removeValue(forKey: thread)?.cancel()
                self.refreshTaskIDs.removeValue(forKey: thread)
                self.runningRefreshHolds.removeValue(forKey: thread)
                self.snapshots.removeValue(forKey: thread)
                self.revisions.removeValue(forKey: thread)
                self.workingDirectories.removeValue(forKey: thread)
                self.dirtyThreads.remove(thread)
                for waiter in self.waiters.removeValue(forKey: thread)?.values ?? [:].values {
                    waiter.continuation.resume(returning: nil)
                }
                self.coordinator.invalidate(conversationID: thread)
                self.coordinator.removeNativeApprovals(conversationID: thread)
                try? await channel.follow(conversationID: thread, ownerClientID: owner, following: false)
            }
            for thread in self.wanted.sorted() where self.owners[thread] == nil {
                guard self.active, self.generation == token, self.connection?.epoch == channel.epoch,
                      !Task.isCancelled else { return }
                let questionToken = self.coordinator.questionObservationToken(thread)
                do {
                    let result = try await channel.request(method: "thread-owner-discovery", version: 1,
                        params: .object(["hostId": .string("local"), "conversationId": .string(thread)]),
                        targetClientID: nil)
                    guard self.active, self.generation == token, self.connection?.epoch == channel.epoch,
                          !Task.isCancelled, self.wanted.contains(thread), questionToken != nil,
                          self.coordinator.questionObservationToken(thread) == questionToken,
                          result["resultType"]?.stringValue == "success",
                          let owner = result["handledByClientId"]?.stringValue, !owner.isEmpty else { continue }
                    self.owners[thread] = owner
                    // Serialize initial snapshots: a long chat may be tens of
                    // megabytes. Never enqueue sixteen complete histories.
                    _ = await self.refresh(conversationID: thread,
                        binding: .init(epoch: channel.epoch, ownerClientID: owner))
                } catch { continue }
            }
        }
    }

    /// Router initialization can precede restoration of a tracked thread's
    /// owner. Recover that brief gap even if its rollout remains silent, then
    /// stop waking. This retries read-only discovery, never a user action.
    private func scheduleOwnerRetry() {
        guard active, let channel = connection, reconciliation == nil else { return }
        guard wanted.contains(where: { owners[$0] == nil }) else {
            cancelOwnerRetry(resetBudget: true)
            return
        }
        guard ownerRetryTask == nil, ownerRetryAttempt < Self.ownerRetryDelays.count else { return }
        let delay = Self.ownerRetryDelays[ownerRetryAttempt]
        ownerRetryAttempt += 1
        let id = UUID(), token = generation
        let scope = wanted
        let questionTokens = Dictionary(uniqueKeysWithValues: wanted.compactMap { thread in
            coordinator.questionObservationToken(thread).map { (thread, $0) }
        })
        ownerRetryID = id
        let wait = waitBeforeOwnerRetry
        ownerRetryTask = Task { [weak self] in
            do { try await wait(delay) } catch { return }
            guard let self, !Task.isCancelled, self.active, self.generation == token,
                  self.ownerRetryID == id, self.connection?.epoch == channel.epoch,
                  self.wanted == scope,
                  self.wanted.allSatisfy({ self.coordinator.questionObservationToken($0) == questionTokens[$0] })
            else { return }
            self.ownerRetryTask = nil
            self.ownerRetryID = nil
            self.scheduleReconciliation()
        }
    }

    private func cancelOwnerRetry(resetBudget: Bool) {
        ownerRetryTask?.cancel()
        ownerRetryTask = nil
        ownerRetryID = nil
        if resetBudget { ownerRetryAttempt = 0 }
    }

    private func receive(_ message: CodexIPCValue, epoch: UUID) async {
        guard connection?.epoch == epoch else { return }
        if message["method"]?.stringValue == "client-status-changed",
           message["version"]?.integerValue == 0,
           message["params"]?["status"]?.stringValue == "disconnected",
           let client = message["params"]?["clientId"]?.stringValue,
           let clientType = message["params"]?["clientType"]?.stringValue,
           !clientType.isEmpty, clientType.utf8.count <= 256,
           message["sourceClientId"]?.stringValue == client {
            let lost = owners.filter { $0.value == client }.map(\.key)
            guard !lost.isEmpty else { return }
            for thread in lost {
                owners.removeValue(forKey: thread)
                revisions.removeValue(forKey: thread)
                snapshots.removeValue(forKey: thread)
                workingDirectories.removeValue(forKey: thread)
                refreshTasks.removeValue(forKey: thread)?.cancel()
                refreshTaskIDs.removeValue(forKey: thread)
                runningRefreshHolds.removeValue(forKey: thread)
                dirtyThreads.insert(thread)
                for waiter in waiters.removeValue(forKey: thread)?.values ?? [:].values {
                    waiter.continuation.resume(returning: nil)
                }
            }
            for thread in lost {
                coordinator.invalidate(conversationID: thread)
                coordinator.removeNativeApprovals(conversationID: thread)
            }
            reconcileWanted()
            let preceding = reconciliation
            let token = generation
            Task { [weak self] in
                await preceding?.value
                guard let self, self.active, self.generation == token, self.connection?.epoch == epoch else { return }
                self.scheduleReconciliation()
            }
            return
        }
        if let thread = CodexCompletionReadHintPolicy.conversationID(in: message, tracked: wanted) {
            guard let owner = owners[thread],
                  coordinator.admitCompletionReadHint(conversationID: thread) else { return }
            scheduleSnapshot(thread: thread, binding: .init(epoch: epoch, ownerClientID: owner))
            return
        }
        guard connection?.epoch == epoch,
              message["method"]?.stringValue == "thread-stream-state-changed",
              let stateVersion = connection?.stateStreamVersion,
              message["version"]?.integerValue == Int64(stateVersion),
              let params = message["params"], params["hostId"]?.stringValue == "local",
              let thread = params["conversationId"]?.stringValue, wanted.contains(thread),
              let owner = owners[thread], message["sourceClientId"]?.stringValue == owner,
              let change = params["change"], let rawRevision = change["revision"]?.integerValue,
              let revision = Int(exactly: rawRevision), revision >= 0 else { return }
        let binding = CodexQuestionBinding(epoch: epoch, ownerClientID: owner)
        if change["type"]?.stringValue == "snapshot", let state = change["conversationState"] {
            guard revision >= (revisions[thread] ?? 0),
                  state["id"]?.stringValue == thread, state["hostId"]?.stringValue == "local" else { return }
            snapshotSequence &+= 1
            let receivedSequence = snapshotSequence
            let completionToken = coordinator.completionObservationToken(thread)
            let questionToken = coordinator.questionObservationToken(thread)
            // Long-running chats can have large snapshots. Projection must
            // not freeze AppKit or keep unrelated conversation text in state.
            let projection = await Task.detached(priority: .utility) {
                CodexNativeQuestionParser.parse(conversationState: state,
                    hostID: "local", conversationID: thread, revision: revision, binding: binding)
            }.value
            guard active, connection?.epoch == epoch, owners[thread] == owner,
                  wanted.contains(thread), questionToken != nil,
                  coordinator.questionObservationToken(thread) == questionToken,
                  revision >= (revisions[thread] ?? 0) else { return }
            let retained = Set(coordinator.entries.map(\.id))
            let snapshot = CodexQuestionSnapshot(hostID: projection.hostID,
                conversationID: projection.conversationID, revision: projection.revision,
                binding: projection.binding,
                groups: projection.groups.filter {
                    $0.kind == .blocking || $0.turnID == projection.currentTurnID || retained.contains($0.id)
                }, answeredQuestionIDs: projection.answeredQuestionIDs,
                resolvedGroupIDs: projection.resolvedGroupIDs,
                currentTurnID: projection.currentTurnID,
                currentTurnIsRunning: projection.currentTurnIsRunning,
                authoritative: projection.authoritative, nativeApprovals: projection.nativeApprovals,
                completionRead: projection.completionRead)
            revisions[thread] = revision
            snapshots[thread] = snapshot
            dirtyThreads.remove(thread)
            if let cwd = state["cwd"]?.stringValue, cwd.hasPrefix("/"), cwd.utf8.count <= 4096 {
                workingDirectories[thread] = cwd
            } else { workingDirectories.removeValue(forKey: thread) }
            // Applying can invoke completion callbacks before publishing the
            // replacement running proof. Keep the hold through that window.
            coordinator.apply(snapshot: snapshot, completionToken: completionToken, questionToken: questionToken)
            guard coordinator.questionObservationToken(thread) == questionToken else { return }
            runningRefreshHolds.removeValue(forKey: thread)
            reconcileWanted()
            // A projection that began before a refresh cannot satisfy it.
            // This is receive ordering only; follow has no correlation ID.
            let ready = waiters[thread]?.filter { $0.value.afterSequence < receivedSequence } ?? [:]
            for (id, waiter) in ready {
                waiters[thread]?.removeValue(forKey: id)
                waiter.continuation.resume(returning: snapshot)
            }
        } else if change["type"]?.stringValue == "patches" {
            guard revision > (revisions[thread] ?? -1) else { return }
            let continuous = change["baseRevision"]?.integerValue == revisions[thread].map(Int64.init)
            revisions[thread] = revision
            if !continuous || CodexQuestionStreamPolicy.requiresSnapshot(change) {
                let candidate = continuityCandidates[thread].flatMap {
                    coordinator.isDesktopRunningTurnCurrent($0.turn) ? $0 : nil
                }
                dirtyThreads.insert(thread)
                // A synchronous proof callback may remove the expired row.
                // Establish this refresh's hold before that callback runs.
                scheduleSnapshot(thread: thread, binding: binding, retaining: candidate)
                coordinator.invalidate(conversationID: thread, completionContinuity: continuous)
            }
        }
    }

    private func scheduleSnapshot(thread: String, binding: CodexQuestionBinding,
                                  retaining candidate: CodexDesktopRunningCandidate? = nil) {
        if let refreshID = refreshTaskIDs[thread] {
            if let candidate, runningRefreshHolds[thread] == nil {
                runningRefreshHolds[thread] = .init(turn: candidate.turn, binding: binding, refreshID: refreshID)
            }
            return
        }
        let token = generation
        let questionToken = coordinator.questionObservationToken(thread)
        guard questionToken != nil else { return }
        let refreshID = UUID()
        refreshTaskIDs[thread] = refreshID
        if let candidate {
            runningRefreshHolds[thread] = .init(turn: candidate.turn, binding: binding, refreshID: refreshID)
        }
        refreshTasks[thread] = Task { [weak self] in
            defer {
                if let self, self.generation == token, self.connection?.epoch == binding.epoch,
                   self.refreshTaskIDs[thread] == refreshID {
                    self.refreshTasks.removeValue(forKey: thread)
                    self.refreshTaskIDs.removeValue(forKey: thread)
                    if self.runningRefreshHolds[thread]?.refreshID == refreshID {
                        self.runningRefreshHolds.removeValue(forKey: thread)
                    }
                    // Finishing an internal refresh is not new source activity.
                    // Its timeout owns any missing-owner recovery delay.
                    self.reconcileWanted(rediscoverMissingOwners: false)
                }
            }
            guard let wait = self?.waitForSnapshot else { return }
            do { try await wait(350_000_000) } catch { return }
            guard let self, !Task.isCancelled, self.active, self.generation == token,
                  self.connection?.epoch == binding.epoch,
                  self.coordinator.questionObservationToken(thread) == questionToken else { return }
            _ = await self.refresh(conversationID: thread, binding: binding)
        }
    }

    private func refresh(conversationID: String, binding: CodexQuestionBinding) async -> CodexQuestionSnapshot? {
        guard active, let channel = connection, channel.epoch == binding.epoch,
              owners[conversationID] == binding.ownerClientID, wanted.contains(conversationID),
              (waiters[conversationID]?.count ?? 0) < 4 else { return nil }
        guard let questionToken = coordinator.questionObservationToken(conversationID) else { return nil }
        let token = UUID()
        let snapshot: CodexQuestionSnapshot? = await withCheckedContinuation { continuation in
            waiters[conversationID, default: [:]][token] = SnapshotWaiter(
                afterSequence: snapshotSequence, continuation: continuation)
            Task { [weak self] in
                guard let self, self.active, self.connection?.epoch == binding.epoch,
                      self.owners[conversationID] == binding.ownerClientID,
                      self.coordinator.questionObservationToken(conversationID) == questionToken,
                      self.waiters[conversationID]?[token] != nil else {
                    if let pending = self?.waiters[conversationID]?.removeValue(forKey: token) {
                        pending.continuation.resume(returning: nil)
                    }
                    return
                }
                do {
                    try await channel.follow(conversationID: conversationID,
                        ownerClientID: binding.ownerClientID, following: true)
                    try await self.waitForSnapshot(3_000_000_000)
                } catch { }
                guard let pending = self.waiters[conversationID]?.removeValue(forKey: token) else { return }
                pending.continuation.resume(returning: nil)
                if self.active, self.connection?.epoch == binding.epoch,
                   self.owners[conversationID] == binding.ownerClientID,
                   self.coordinator.questionObservationToken(conversationID) == questionToken {
                    self.dirtyThreads.insert(conversationID)
                    self.owners.removeValue(forKey: conversationID)
                    self.runningRefreshHolds.removeValue(forKey: conversationID)
                    self.snapshots.removeValue(forKey: conversationID)
                    self.revisions.removeValue(forKey: conversationID)
                    self.workingDirectories.removeValue(forKey: conversationID)
                    self.coordinator.invalidate(conversationID: conversationID)
                    // Converge scope without letting the activity-only five-
                    // second path bypass this timeout's bounded recovery wait.
                    self.reconcileWanted(rediscoverMissingOwners: false)
                    try? await channel.follow(conversationID: conversationID,
                        ownerClientID: binding.ownerClientID, following: false)
                    self.scheduleOwnerRetry()
                }
            }
        }
        guard active, connection?.epoch == binding.epoch,
              owners[conversationID] == binding.ownerClientID, wanted.contains(conversationID),
              coordinator.questionObservationToken(conversationID) == questionToken else { return nil }
        return snapshot
    }

    private func send(_ submission: CodexQuestionSubmission) async -> CodexQuestionSendResult {
        guard active, let channel = connection, channel.epoch == submission.binding.epoch,
              wanted.contains(submission.group.conversationID),
              !dirtyThreads.contains(submission.group.conversationID),
              owners[submission.group.conversationID] == submission.binding.ownerClientID,
              let snapshot = snapshots[submission.group.conversationID], snapshot.authoritative,
              snapshot.binding == submission.binding, snapshot.revision == submission.revision,
              snapshot.groups.contains(submission.group),
              submission.group.kind != .blocking ||
                (channel.supportsExactRequestActions && submission.group.requestFingerprint != nil),
              submission.group.kind == .blocking ||
                (snapshot.currentTurnID == submission.group.turnID && snapshot.currentTurnIsRunning),
              let request = CodexQuestionWireRequest.make(submission,
                cwd: workingDirectories[submission.group.conversationID]) else { return .notApplied }
        do {
            let response = try await channel.request(method: request.method, version: 1,
                params: request.params, targetClientID: submission.binding.ownerClientID)
            guard connection?.epoch == submission.binding.epoch,
                  response["handledByClientId"]?.stringValue == submission.binding.ownerClientID else {
                return .outcomeUnknown
            }
            scheduleSnapshot(thread: submission.group.conversationID, binding: submission.binding)
            // Even a success envelope may mean the native request vanished.
            return submission.group.kind == .asynchronous && response["resultType"]?.stringValue == "success"
                ? .accepted : .outcomeUnknown
        } catch { return .outcomeUnknown }
    }

    private func sendApproval(_ entry: CodexNativeApproval, decision: CodexNativeApprovalDecision,
                              revision: Int) async -> CodexQuestionSendResult {
        guard active, let channel = connection, channel.supportsExactRequestActions,
              channel.epoch == entry.binding.epoch, wanted.contains(entry.conversationID),
              !dirtyThreads.contains(entry.conversationID), owners[entry.conversationID] == entry.binding.ownerClientID,
              let snapshot = snapshots[entry.conversationID], snapshot.authoritative,
              snapshot.binding == entry.binding, snapshot.revision == revision,
              snapshot.nativeApprovals?.authoritative == true,
              snapshot.nativeApprovals?.entries.contains(where: {
                  $0.id == entry.id && $0.requestID == entry.requestID && $0.details == entry.details && $0.isCurrent
              }) == true,
              let request = CodexNativeApprovalWireRequest.make(entry, decision: decision) else { return .notApplied }
        do {
            _ = try await channel.request(method: request.method, version: 1,
                params: request.params, targetClientID: entry.binding.ownerClientID)
            if connection?.epoch == entry.binding.epoch {
                scheduleSnapshot(thread: entry.conversationID, binding: entry.binding)
            }
        } catch { }
        // The owner responds before the lower response Promise settles, and also
        // responds when a request was absent. Neither response is a decision receipt.
        return .outcomeUnknown
    }

    private func finishWaiters() {
        let pending = waiters
        waiters.removeAll()
        pending.values.forEach { $0.values.forEach { $0.continuation.resume(returning: nil) } }
    }
}

enum CodexQuestionStreamPolicy {
    /// Text deltas cannot create/resolve a question. All structural changes
    /// reproject an authoritative snapshot instead of retaining full history.
    static func requiresSnapshot(_ change: CodexIPCValue) -> Bool {
        guard let patches = change["patches"]?.arrayValue else { return true }
        return patches.contains { patch in
            guard let path = patch["path"]?.arrayValue, let first = path.first?.stringValue else { return true }
            if ["updatedAt", "recencyAt", "latestTokenUsageInfo"].contains(first) { return false }
            let itemField: Int
            if path.count >= 7, first == "turnHistory", path[1].stringValue == "history",
               path[2].stringValue == "entitiesByKey", path[4].stringValue == "items" {
                itemField = 6
            } else if path.count >= 5, first == "turns", path[2].stringValue == "items" {
                itemField = 4
            } else { return true }
            // The observed 'summary/<index>' delta is streamed reasoning.
            // Never apply this shortcut to question text or user input text.
            return !["text", "summary"].contains(path[itemField].stringValue ?? "")
        }
    }
}
