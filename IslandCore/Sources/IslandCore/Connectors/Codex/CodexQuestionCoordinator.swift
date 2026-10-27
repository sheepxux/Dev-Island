import Foundation
import Observation

/// Desktop question transport only; independent of CLI Hook activity and trust.
/// Connected does not imply that every observed question is currently answerable.
public enum CodexDesktopQuestionConnectionState: String, Sendable, Equatable {
    case stopped, notRunning, connecting, connected, reconnecting, unsupportedVersion, unavailable
}

/// A memory-only coordinator independent of Hook deadlines and TaskStatus.
@MainActor @Observable
public final class CodexQuestionCoordinator {
    public typealias Sender = @MainActor @Sendable (CodexQuestionSubmission) async -> CodexQuestionSendResult
    public typealias Refresher = @MainActor @Sendable (CodexNativeQuestionGroup, CodexQuestionBinding) async -> CodexQuestionSnapshot?
    public typealias CompletionRefresher = @MainActor @Sendable (String, CodexQuestionBinding) async -> CodexQuestionSnapshot?
    public typealias NativeApprovalSender = @MainActor @Sendable (CodexNativeApproval, CodexNativeApprovalDecision, Int) async -> CodexQuestionSendResult

    public private(set) var entries: [CodexQuestionEntry] = []
    public private(set) var nativeApprovals: [CodexNativeApproval] = []
    public private(set) var desktopConnectionState: CodexDesktopQuestionConnectionState = .stopped
    public private(set) var completionReminderCandidates: [CodexUnreadCompletionCandidate] = []
    @ObservationIgnored public var onCompletionReminderChange: (@MainActor () -> Void)?
    @ObservationIgnored private var completionPolicy = CodexUnreadCompletionPolicy()
    @ObservationIgnored private var completionRefresher: CompletionRefresher?
    @ObservationIgnored private let completionNow: @MainActor () -> TimeInterval
    @ObservationIgnored private var completionGeneration = UUID()
    @ObservationIgnored private var completionObservationTokens: [String: UUID] = [:]
    private var blockingVerified = false
    private var asynchronousVerified = false
    private var nativeApprovalVerified = false
    @ObservationIgnored private var nativeApprovalSender: NativeApprovalSender?
    @ObservationIgnored private var nativeApprovalRefresher: CompletionRefresher?
    // Retain uncertain one-shot decisions across owner changes. This bounded map
    // contains no command, diff or answer and never automatically retries.
    @ObservationIgnored private var nativeApprovalAttempts: [String: CodexNativeApprovalDecisionState] = [:]
    @ObservationIgnored private var sender: Sender?
    @ObservationIgnored private var refresher: Refresher?
    @ObservationIgnored private var snapshots: [String: CodexQuestionSnapshot] = [:]
    @ObservationIgnored private var presentationRetention: [UUID: Set<String>] = [:]
    // Nil keeps isolated coordinators usable without a Desktop service. Production
    // supplies its existing, bounded subscription scope before observing snapshots.
    @ObservationIgnored private var questionScope: [String: UUID]?
    private static let maximumEntries = 128
    @ObservationIgnored private var retiredBindings: Set<String> = []
    @ObservationIgnored private var activeEpoch: UUID?
    @ObservationIgnored private var dirtyConversations: Set<String> = []
    @ObservationIgnored private var retryNeedsRefresh: Set<String> = []
    @ObservationIgnored private var attempts: [String: Attempt] = [:]
    @ObservationIgnored private(set) var desktopRunningProof = CodexDesktopRunningProof(revision: 0, turns: [])
    @ObservationIgnored var onDesktopRunningProofChange: (@MainActor () -> Void)?
    @ObservationIgnored private var desktopRunningScope: Set<String> = []
    @ObservationIgnored private var desktopRunningEpoch: UUID?
    @ObservationIgnored private var desktopRunningBindings: [CodexDesktopRunningTurn: CodexQuestionBinding] = [:]
    @ObservationIgnored private var retiredDesktopRunningTurns: [CodexDesktopRunningTurn] = []

    private struct Attempt {
        let id: UUID
        let binding: CodexQuestionBinding
        let group: CodexNativeQuestionGroup
        let questionIDs: [String]
        var revision: Int
        var mayHaveWritten = false
    }

    public init(sender: Sender? = nil, refresh: Refresher? = nil,
                completionNow: (@MainActor () -> TimeInterval)? = nil) {
        self.sender = sender; self.refresher = refresh
        self.completionNow = completionNow ?? { ProcessInfo.processInfo.systemUptime }
    }

    /// Each display retains its current list, editor and receipts independently.
    /// Releasing one display must not remove content still visible on another.
    public func setPresentationRetention(groupIDs: Set<String>, owner: UUID) {
        if groupIDs.isEmpty { presentationRetention.removeValue(forKey: owner) }
        else { presentationRetention[owner] = groupIDs.intersection(Set(entries.map(\.id))) }
        pruneRetiredState()
    }

    func setQuestionScope(_ conversationIDs: Set<String>) {
        let next = Set(conversationIDs.sorted().prefix(16))
        let previous = questionScope ?? [:]
        questionScope = Dictionary(uniqueKeysWithValues: next.map { ($0, previous[$0] ?? UUID()) })
        pruneRetiredState()
        for index in entries.indices {
            let group = entries[index].group
            if !isInQuestionScope(group) {
                invalidateAttempt(groupID: group.id)
            } else if previous[group.conversationID] == nil {
                // A retained draft cannot make a rejoined subscription ready
                // before its new scope receives a fresh snapshot.
                let key = conversationKey(group.hostID, group.conversationID)
                if dirtyConversations.count < 32 { dirtyConversations.insert(key) }
            }
            updateAvailability(at: index)
        }
    }

    func questionObservationToken(_ conversationID: String) -> UUID? { questionScope?[conversationID] }

    /// Independent form adapters may retire empty conversations without gaining
    /// control of the production Codex subscription scope or discarding drafts.
    func retireQuestionConversations(hostID: String, keeping conversationIDs: Set<String>) {
        guard questionScope == nil else { return }
        for (key, snapshot) in snapshots where snapshot.hostID == hostID
            && !conversationIDs.contains(snapshot.conversationID) {
            guard snapshot.groups.allSatisfy({ group in
                entries.first(where: { $0.id == group.id }).map(isFullyTerminal) == true
            }) else { continue }
            snapshots.removeValue(forKey: key)
            dirtyConversations.remove(key)
        }
    }

    private func permitsQuestionObservation(_ snapshot: CodexQuestionSnapshot, token: UUID?) -> Bool {
        guard let questionScope else { return true }
        return snapshot.hostID == "local" && token != nil && questionScope[snapshot.conversationID] == token
    }

    private func isInQuestionScope(_ group: CodexNativeQuestionGroup) -> Bool {
        questionScope == nil || (group.hostID == "local" && questionScope?[group.conversationID] != nil)
    }

    /// Scope additions await a new full snapshot; cached history cannot enroll
    /// a newly followed conversation. Only the service supplies this boundary.
    func setDesktopRunningScope(_ conversationIDs: Set<String>) {
        let next = Set(conversationIDs.filter { UUID(uuidString: $0) != nil }.sorted().prefix(16))
        guard next != desktopRunningScope else { return }
        desktopRunningScope = next
        replaceDesktopRunningBindings(desktopRunningBindings.filter {
            next.contains($0.key.taskIdentity.id)
        })
    }

    func isDesktopRunningTurnCurrent(_ turn: CodexDesktopRunningTurn) -> Bool {
        guard turn.isValid, desktopConnectionState == .connected,
              desktopRunningScope.contains(turn.taskIdentity.id),
              let binding = desktopRunningBindings[turn], binding.epoch == desktopRunningEpoch,
              binding.epoch == activeEpoch else { return false }
        let key = conversationKey("local", turn.taskIdentity.id)
        return !dirtyConversations.contains(key)
            && !retiredDesktopRunningTurns.contains(turn)
            && !retiredBindings.contains(key + bindingKey(binding))
    }

    /// A positively observed source turn boundary is stronger than a dirty
    /// stream. Refreshing the same old native turn must not resurrect it.
    func retireDesktopRunningTurn(_ turn: CodexDesktopRunningTurn) {
        guard turn.isValid else { return }
        if !retiredDesktopRunningTurns.contains(turn) {
            retiredDesktopRunningTurns.append(turn)
            if retiredDesktopRunningTurns.count > 256 { retiredDesktopRunningTurns.removeFirst() }
        }
        var next = desktopRunningBindings
        next.removeValue(forKey: turn)
        replaceDesktopRunningBindings(next)
    }

    private func replaceDesktopRunningBindings(_ next: [CodexDesktopRunningTurn: CodexQuestionBinding]) {
        guard next != desktopRunningBindings else { return }
        desktopRunningBindings = next
        desktopRunningProof = .init(revision: desktopRunningProof.revision &+ 1, turns: Set(next.keys))
        // The owner can synchronously republish tasks and update service scope.
        onDesktopRunningProofChange?()
    }

    private func withdrawDesktopRunning(conversationID: String) {
        replaceDesktopRunningBindings(desktopRunningBindings.filter {
            $0.key.taskIdentity.id != conversationID
        })
    }

    private func reconcileDesktopRunning(_ snapshot: CodexQuestionSnapshot, unambiguous: Bool) {
        guard snapshot.hostID == "local" else { return }
        var next = desktopRunningBindings.filter { $0.key.taskIdentity.id != snapshot.conversationID }
        if unambiguous, snapshot.authoritative, snapshot.currentTurnIsRunning,
           desktopConnectionState == .connected,
           snapshot.binding.epoch == desktopRunningEpoch,
           snapshot.binding.epoch == activeEpoch,
           desktopRunningScope.contains(snapshot.conversationID),
           let turnID = snapshot.currentTurnID {
            let turn = CodexDesktopRunningTurn(
                taskIdentity: TaskIdentity(source: "codex", id: snapshot.conversationID), turnID: turnID)
            let key = conversationKey("local", snapshot.conversationID)
            if turn.isValid, !retiredDesktopRunningTurns.contains(turn), !dirtyConversations.contains(key),
               !retiredBindings.contains(key + bindingKey(snapshot.binding)) {
                next[turn] = snapshot.binding
            }
        }
        replaceDesktopRunningBindings(next)
    }

    public func configureCompletionReminderTransport(refresh: @escaping CompletionRefresher) {
        completionRefresher = refresh
    }

    public func setCompletionReminderTrackingEnabled(_ enabled: Bool) {
        guard completionPolicy.enabled != enabled else { return }
        completionGeneration = UUID()
        completionPolicy.setEnabled(enabled)
        publishCompletionReminders()
    }

    func setCompletionReminderScope(_ threads: Set<String>) {
        completionPolicy.setScope(threads)
        completionObservationTokens = Dictionary(uniqueKeysWithValues: threads.sorted().prefix(16).map {
            ($0, completionObservationTokens[$0] ?? UUID())
        })
        publishCompletionReminders()
    }

    struct CompletionObservationToken: Equatable { let generation: UUID; let thread: UUID? }
    func completionObservationToken(_ thread: String) -> CompletionObservationToken {
        .init(generation: completionGeneration, thread: completionObservationTokens[thread])
    }

    func admitCompletionReadHint(conversationID: String) -> Bool {
        guard completionPolicy.admitHint(thread: conversationID, now: completionNow()) else { return false }
        completionObservationTokens[conversationID] = UUID()
        publishCompletionReminders()
        return true
    }

    /// A positively observed Hook or newer log turn closes the old reminder
    /// window without changing question presentation or native read state.
    func observeCompletionTurnBoundary(conversationID: String, turnID: String?) {
        guard completionPolicy.observeTurnBoundary(thread: conversationID, turnID: turnID) else { return }
        if completionObservationTokens[conversationID] != nil { completionObservationTokens[conversationID] = UUID() }
        publishCompletionReminders()
    }

    public func confirmUnreadCompletion(_ candidate: CodexUnreadCompletionCandidate) async -> CodexUnreadCompletionCandidate? {
        guard desktopConnectionState == .connected, let completionRefresher,
              let token = completionPolicy.beginConfirmation(candidate) else { return nil }
        let snapshot = await completionRefresher(candidate.taskIdentity.id, candidate.binding)
        // Receive order after refresh begins is checked by the service. The native follow
        // protocol has no request/snapshot correlation ID.
        let received = snapshot.map {
            $0.hostID == "local" && $0.conversationID == candidate.taskIdentity.id
                && $0.binding == candidate.binding && $0.completionRead?.authoritative == true
                && $0.completionRead?.turnID == candidate.turnID && $0.completionRead?.phase == .completed
                && $0.completionRead?.hasUnreadTurn == true && $0.completionRead?.hasPendingWork == false
        } ?? false
        let result = completionPolicy.finishConfirmation(candidate, token: token,
            receivedSnapshot: received && desktopConnectionState == .connected)
        publishCompletionReminders()
        return result
    }

    public func claimUnreadCompletion(_ candidate: CodexUnreadCompletionCandidate) -> CodexCompletionEmissionClaim? {
        guard desktopConnectionState == .connected else { return nil }
        let claim = completionPolicy.claim(candidate)
        publishCompletionReminders()
        return claim
    }

    public func retireUnreadCompletion(_ candidate: CodexUnreadCompletionCandidate) {
        completionPolicy.retire(candidate)
        publishCompletionReminders()
    }

    public func isCompletionEmissionCurrent(_ claim: CodexCompletionEmissionClaim) -> Bool {
        desktopConnectionState == .connected && completionPolicy.isCurrent(claim)
            && completionNow() - claim.candidate.firstEligibleUptime < CodexUnreadCompletionPolicy.retentionInterval
    }

    private func publishCompletionReminders() {
        completionReminderCandidates = completionPolicy.candidates
        onCompletionReminderChange?()
    }

    public func configureTransport(sender: @escaping Sender, refresh: @escaping Refresher) {
        self.sender = sender; self.refresher = refresh
    }

    func configureNativeApprovalTransport(sender: @escaping NativeApprovalSender,
                                         refresh: @escaping CompletionRefresher) {
        nativeApprovalSender = sender; nativeApprovalRefresher = refresh
    }

    /// Only the service lifecycle updates this; snapshots cannot grant connectivity.
    func setDesktopConnectionState(_ state: CodexDesktopQuestionConnectionState) {
        desktopConnectionState = state
        if state != .connected {
            replaceDesktopRunningBindings([:])
            completionGeneration = UUID()
            completionPolicy.disconnect()
        }
        publishCompletionReminders()
    }

    /// The service explicitly activates each connection. Old callbacks cannot reactivate it.
    public func bind(epoch: UUID) {
        guard activeEpoch != epoch || desktopRunningEpoch != epoch else { return }
        disconnect()
        activeEpoch = epoch
        desktopRunningEpoch = epoch
        retiredBindings.removeAll()
        dirtyConversations.removeAll()
        snapshots.removeAll()
    }

    /// Only a version-specific write acceptance may enable these capabilities.
    public func setCapabilities(blocking: Bool, asynchronous: Bool, nativeApprovals: Bool = false) {
        blockingVerified = blocking; asynchronousVerified = asynchronous
        nativeApprovalVerified = nativeApprovals
        for index in entries.indices { updateAvailability(at: index) }
    }

    public func entry(id: String) -> CodexQuestionEntry? { entries.first { $0.id == id } }

    public func apply(snapshot: CodexQuestionSnapshot) {
        apply(snapshot: snapshot, acceptsCompletion: true,
              questionToken: questionObservationToken(snapshot.conversationID))
    }

    func apply(snapshot: CodexQuestionSnapshot, completionToken: CompletionObservationToken,
               questionToken: UUID? = nil) {
        apply(snapshot: snapshot,
              acceptsCompletion: completionToken == completionObservationToken(snapshot.conversationID),
              questionToken: questionToken)
    }

    private func apply(snapshot incoming: CodexQuestionSnapshot, acceptsCompletion: Bool,
                       questionToken: UUID?) {
        guard permitsQuestionObservation(incoming, token: questionToken) else { return }
        let key = conversationKey(incoming.hostID, incoming.conversationID)
        let retainedIDs = Set(entries.map(\.id))
        // Old retained groups do not consume the current turn's admission budget.
        // A projection is bounded by 128 current groups plus existing retained entries.
        let currentGroups = incoming.groups.filter { canAdmit($0, from: incoming) }
        guard currentGroups.count <= Self.maximumEntries else { return }
        let groups = Array(incoming.groups.lazy.filter {
            retainedIDs.contains($0.id) || self.canAdmit($0, from: incoming)
        }.prefix(Self.maximumEntries * 2))
        let snapshot = CodexQuestionSnapshot(hostID: incoming.hostID, conversationID: incoming.conversationID,
            revision: incoming.revision, binding: incoming.binding, groups: groups,
            answeredQuestionIDs: incoming.answeredQuestionIDs, resolvedGroupIDs: incoming.resolvedGroupIDs,
            currentTurnID: incoming.currentTurnID, currentTurnIsRunning: incoming.currentTurnIsRunning,
            authoritative: incoming.authoritative, nativeApprovals: incoming.nativeApprovals,
            completionRead: incoming.completionRead)
        if activeEpoch == nil { activeEpoch = snapshot.binding.epoch }
        guard snapshot.revision >= 0, activeEpoch == snapshot.binding.epoch,
              snapshots[key] != nil || snapshots.count < 32,
              !retiredBindings.contains(key + bindingKey(snapshot.binding)) else { return }
        let retained = entries.filter { matches($0, snapshot) && $0.binding.epoch == snapshot.binding.epoch }
        let previous = snapshots[key].map { (binding: $0.binding, revision: $0.revision) }
            ?? retained.max(by: { $0.revision < $1.revision }).map { (binding: $0.binding, revision: $0.revision) }
        if let previous {
            if previous.binding == snapshot.binding {
                guard snapshot.revision >= previous.revision else { return }
            } else {
                guard retiredBindings.count < 256 else { requireFreshSnapshot(hostID: snapshot.hostID, conversationID: snapshot.conversationID); return }
                retiredBindings.insert(key + bindingKey(previous.binding))
            }
        }
        snapshots[key] = snapshot
        if snapshot.authoritative { dirtyConversations.remove(key) }
        // Validate the original projection, including groups omitted from storage.
        let unambiguous = Set(incoming.groups.map(\.id)).count == incoming.groups.count
        if !unambiguous { dirtyConversations.insert(key) }
        reconcileNativeApprovals(snapshot)

        // Settle existing answers before callbacks can unfollow the conversation.
        // New questions still wait until those callbacks confirm this scope survives.
        if unambiguous {
            for group in groups where group.hostID == snapshot.hostID
                && group.conversationID == snapshot.conversationID {
                guard let index = entries.firstIndex(where: { $0.id == group.id }) else { continue }
                let previous = entries[index]
                if previous.group != group || previous.binding != snapshot.binding {
                    invalidateAttempt(groupID: group.id)
                    markUnconfirmedOutcomeUnknown(at: index)
                    // A draft is only valid for the exact original question/options.
                    for question in group.questions {
                        if previous.group.questions.first(where: { $0.id == question.id }) != question,
                           entries[index].states[question.id]?.isTerminal != true {
                            entries[index].drafts[question.id] = initialDraft(question)
                        }
                        if entries[index].states[question.id] == nil { entries[index].states[question.id] = .editing }
                    }
                }
                entries[index].group = group
                entries[index].binding = snapshot.binding
                entries[index].revision = snapshot.revision
                entries[index].pageIndex = min(previous.pageIndex, max(0, group.questions.count - 1))
            }
            reconcileQuestionStates(snapshot)
            pruneRetiredState()
        } else {
            for index in entries.indices where matches(entries[index], snapshot) {
                entries[index].availability = .unsupported
            }
        }
        if acceptsCompletion {
            completionPolicy.apply(snapshot, now: completionNow())
            publishCompletionReminders()
        }
        guard permitsQuestionObservation(snapshot, token: questionToken),
              activeEpoch == snapshot.binding.epoch, snapshots[key] == snapshot else { return }
        reconcileDesktopRunning(snapshot, unambiguous: unambiguous)
        guard permitsQuestionObservation(snapshot, token: questionToken),
              activeEpoch == snapshot.binding.epoch, snapshots[key] == snapshot, unambiguous else { return }

        for group in currentGroups where !entries.contains(where: { $0.id == group.id }) {
            guard entries.count < Self.maximumEntries else { continue }
            // A known native answer is history, not a new pending question on re-entry.
            if snapshot.authoritative && (hasConfirmedResolution(snapshot, group: group)
                || (group.kind == .asynchronous && !group.questions.isEmpty
                    && group.questions.allSatisfy({ snapshot.answeredQuestionIDs.contains($0.id) }))) { continue }
            entries.append(CodexQuestionEntry(group: group,
                drafts: Dictionary(group.questions.map { ($0.id, initialDraft($0)) }, uniquingKeysWith: { first, _ in first }),
                pageIndex: 0,
                states: Dictionary(group.questions.map { ($0.id, .editing) }, uniquingKeysWith: { first, _ in first }),
                availability: .writeNotVerified, binding: snapshot.binding, revision: snapshot.revision))
        }
        reconcileQuestionStates(snapshot)
    }

    private func canAdmit(_ group: CodexNativeQuestionGroup, from snapshot: CodexQuestionSnapshot) -> Bool {
        group.hostID == snapshot.hostID && group.conversationID == snapshot.conversationID
            && (group.kind == .blocking || group.turnID == snapshot.currentTurnID)
    }

    private func reconcileQuestionStates(_ snapshot: CodexQuestionSnapshot) {
        let present = Set(snapshot.groups.map(\.id))
        for index in entries.indices where matches(entries[index], snapshot) {
            let group = entries[index].group
            if entries[index].binding != snapshot.binding {
                invalidateAttempt(groupID: group.id)
                markUnconfirmedOutcomeUnknown(at: index)
                entries[index].binding = snapshot.binding
            }
            entries[index].revision = snapshot.revision
            if snapshot.authoritative {
                for question in group.questions {
                    // Blocking completed flags and request removal are optimistic
                    // native UI updates, not a receipt for the submitted answers.
                    if hasConfirmedResolution(snapshot, group: group)
                        || (group.kind == .asynchronous && snapshot.answeredQuestionIDs.contains(question.id)) {
                        entries[index].states[question.id] = .answered
                    } else if group.kind == .blocking && !present.contains(group.id),
                              entries[index].states[question.id]?.isTerminal != true {
                        entries[index].states[question.id] = .withdrawn
                    }
                }
                if isFullyTerminal(entries[index]) {
                    attempts.removeValue(forKey: group.id)
                    retryNeedsRefresh.remove(group.id)
                }
            }
            updateAvailability(at: index, fromAuthoritativeSnapshot: snapshot.authoritative)
        }
    }

    private func isFullyTerminal(_ entry: CodexQuestionEntry) -> Bool {
        !entry.group.questions.isEmpty && entry.group.questions.allSatisfy { entry.states[$0.id]?.isTerminal == true }
    }

    private func hasConfirmedResolution(_ snapshot: CodexQuestionSnapshot, group: CodexNativeQuestionGroup) -> Bool {
        // The separate OpenClaw adapter emits this set only after matching its
        // resolutionId and exact answers. Codex Desktop's optimistic flags do not.
        snapshot.hostID == "openclaw-local" && group.hostID == snapshot.hostID
            && snapshot.resolvedGroupIDs.contains(group.id)
    }

    private func mustRetain(_ entry: CodexQuestionEntry, displayed: Set<String>) -> Bool {
        if displayed.contains(entry.id) || attempts[entry.id] != nil
            || entry.states.values.contains(where: { $0 == .submitting || $0 == .awaitingConfirmation || $0 == .outcomeUnknown }) { return true }
        return entry.group.questions.contains { question in
            let state = entry.states[question.id]
            guard state?.isTerminal != true, let draft = entry.drafts[question.id] else { return false }
            return !draft.text.isEmpty || !draft.selectedOptionIDs.isEmpty
        }
    }

    private func pruneRetiredState() {
        let displayed = presentationRetention.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let retired = Set(entries.compactMap { entry -> String? in
            guard !mustRetain(entry, displayed: displayed) else { return nil }
            // Confirmed async answers stay terminal across a dirty stream.
            // Leaving scope cannot wait for a refresh that is being unsubscribed.
            if entry.group.kind == .asynchronous, !isInQuestionScope(entry.group), isFullyTerminal(entry) {
                return entry.id
            }
            guard let snapshot = snapshots[conversationKey(entry.group.hostID, entry.group.conversationID)],
                  snapshot.authoritative, snapshot.binding == entry.binding,
                  !dirtyConversations.contains(conversationKey(entry.group.hostID, entry.group.conversationID)) else { return nil }
            guard let currentTurn = snapshot.currentTurnID, !currentTurn.isEmpty,
                  currentTurn != entry.group.turnID else { return nil }
            if entry.group.kind == .asynchronous { return entry.id }
            let retiredUnsupported = entry.group.questions.isEmpty && entry.group.unsupportedReason != nil
            return (isFullyTerminal(entry) || retiredUnsupported)
                && !snapshot.groups.contains(where: { $0.id == entry.id }) ? entry.id : nil
        })
        if !retired.isEmpty {
            entries.removeAll { retired.contains($0.id) }
            retryNeedsRefresh.subtract(retired)
            for owner in Array(presentationRetention.keys) {
                presentationRetention[owner]?.subtract(retired)
                if presentationRetention[owner]?.isEmpty == true { presentationRetention.removeValue(forKey: owner) }
            }
        }
        guard let questionScope else { return }
        dirtyConversations.formIntersection(Set(questionScope.keys.map { conversationKey("local", $0) }))
        for (key, snapshot) in Array(snapshots) where snapshot.hostID == "local"
            && questionScope[snapshot.conversationID] == nil {
            // Drafts and uncertain writes need their version boundary, not the
            // whole baseline. Even an ambiguous snapshot advanced that boundary.
            for index in entries.indices where matches(entries[index], snapshot) {
                if entries[index].binding != snapshot.binding {
                    invalidateAttempt(groupID: entries[index].id)
                    markUnconfirmedOutcomeUnknown(at: index)
                    entries[index].binding = snapshot.binding
                    entries[index].revision = snapshot.revision
                } else {
                    entries[index].revision = max(entries[index].revision, snapshot.revision)
                }
            }
            snapshots.removeValue(forKey: key)
        }
    }

    public func disconnect(epoch: UUID? = nil) {
        if epoch == nil || epoch == activeEpoch {
            desktopRunningEpoch = nil
        }
        replaceDesktopRunningBindings(desktopRunningBindings.filter {
            epoch != nil && $0.value.epoch != epoch
        })
        if epoch == nil || epoch == activeEpoch {
            completionGeneration = UUID()
            completionPolicy.disconnect()
            publishCompletionReminders()
        }
        nativeApprovals.removeAll { epoch == nil || $0.binding.epoch == epoch }
        for index in entries.indices where epoch == nil || entries[index].binding.epoch == epoch {
            if retiredBindings.count < 256 {
                retiredBindings.insert(conversationKey(entries[index].group.hostID, entries[index].group.conversationID) + bindingKey(entries[index].binding))
            }
            invalidateAttempt(groupID: entries[index].id)
            markUnconfirmedOutcomeUnknown(at: index)
            setTransientAvailability(.disconnected, at: index)
        }
        for snapshot in snapshots.values where epoch == nil || snapshot.binding.epoch == epoch {
            if retiredBindings.count < 256 {
                retiredBindings.insert(conversationKey(snapshot.hostID, snapshot.conversationID) + bindingKey(snapshot.binding))
            }
        }
        if epoch == nil || epoch == activeEpoch { activeEpoch = UUID() }
    }

    /// A patch without a usable baseline disables writes until a fresh snapshot arrives.
    public func requireFreshSnapshot(hostID: String, conversationID: String,
                                     completionContinuity: Bool = false) {
        let key = conversationKey(hostID, conversationID)
        let tracked = questionScope == nil || (hostID == "local" && questionScope?[conversationID] != nil)
        if tracked && (dirtyConversations.count < 32 || dirtyConversations.contains(key)) { dirtyConversations.insert(key) }
        if hostID == "local" {
            withdrawDesktopRunning(conversationID: conversationID)
            completionPolicy.invalidate(conversationID, continuous: completionContinuity)
            if completionObservationTokens[conversationID] != nil { completionObservationTokens[conversationID] = UUID() }
            publishCompletionReminders()
            for index in nativeApprovals.indices where nativeApprovals[index].conversationID == conversationID {
                nativeApprovals[index].isCurrent = false
            }
        }
        for index in entries.indices where entries[index].group.hostID == hostID
            && entries[index].group.conversationID == conversationID {
            setTransientAvailability(.waitingForSnapshot, at: index)
        }
    }

    public func invalidate(conversationID: String, completionContinuity: Bool = false) {
        requireFreshSnapshot(hostID: "local", conversationID: conversationID,
                             completionContinuity: completionContinuity)
        let hosts = Set(entries.filter { $0.group.conversationID == conversationID }.map { $0.group.hostID })
        for host in hosts where host != "local" {
            requireFreshSnapshot(hostID: host, conversationID: conversationID,
                                 completionContinuity: completionContinuity)
        }
    }

    func removeNativeApprovals(conversationID: String) {
        nativeApprovals.removeAll { $0.conversationID == conversationID }
    }

    private func reconcileNativeApprovals(_ snapshot: CodexQuestionSnapshot) {
        guard snapshot.hostID == "local" else { return }
        // An owner replacement cannot leave the previous owner's requests live,
        // even when the replacement's first snapshot cannot be projected.
        nativeApprovals.removeAll {
            $0.conversationID == snapshot.conversationID && $0.binding != snapshot.binding
        }
        guard snapshot.authoritative, let projection = snapshot.nativeApprovals,
              projection.authoritative else {
            for index in nativeApprovals.indices where nativeApprovals[index].conversationID == snapshot.conversationID {
                nativeApprovals[index].isCurrent = false
            }
            return
        }
        let others = nativeApprovals.filter { $0.conversationID != snapshot.conversationID }
        guard projection.entries.count + others.count <= CodexNativeApprovalParser.maximumRequests else {
            removeNativeApprovals(conversationID: snapshot.conversationID)
            return
        }
        // Absence means no longer pending. It never creates an approval receipt.
        nativeApprovals = others + projection.entries.map { value in
            var value = value
            value.decisionState = nativeApprovalAttempts[value.requestFingerprint] ?? .ready
            return value
        }
    }

    public func canSubmitNativeApproval(id: String) -> Bool {
        guard nativeApprovalVerified, desktopConnectionState == .connected,
              nativeApprovalSender != nil, nativeApprovalRefresher != nil,
              nativeApprovalAttempts.count < 4_096,
              let entry = nativeApprovals.first(where: { $0.id == id }), entry.isCurrent,
              entry.details != nil, entry.requestID != nil,
              nativeApprovalAttempts[entry.requestFingerprint] == nil,
              entry.binding.epoch == activeEpoch,
              questionScope == nil || questionScope?[entry.conversationID] != nil,
              !dirtyConversations.contains(conversationKey("local", entry.conversationID)),
              let snapshot = snapshots[conversationKey("local", entry.conversationID)], snapshot.authoritative,
              snapshot.binding == entry.binding, snapshot.nativeApprovals?.authoritative == true,
              snapshot.nativeApprovals?.entries.contains(where: { $0.id == id && $0.details == entry.details }) == true
        else { return false }
        return true
    }

    /// One explicit user decision, bound to a freshly observed exact request.
    /// Native wrappers do not acknowledge the underlying server response.
    public func submitNativeApproval(id: String, decision: CodexNativeApprovalDecision) async {
        guard canSubmitNativeApproval(id: id), let original = nativeApprovals.first(where: { $0.id == id }),
              let previous = snapshots[conversationKey("local", original.conversationID)],
              let sender = nativeApprovalSender, let refresh = nativeApprovalRefresher else { return }
        let token = questionObservationToken(original.conversationID)
        setNativeApprovalState(original.requestFingerprint, .submitting)
        guard let fresh = await refresh(original.conversationID, original.binding),
              permitsQuestionObservation(fresh, token: token), fresh.authoritative,
              fresh.hostID == "local", fresh.conversationID == original.conversationID,
              fresh.binding == original.binding, fresh.revision >= previous.revision else {
            setNativeApprovalState(original.requestFingerprint, .ready)
            requireFreshSnapshot(hostID: "local", conversationID: original.conversationID)
            return
        }
        apply(snapshot: fresh)
        guard nativeApprovalVerified, desktopConnectionState == .connected,
              activeEpoch == original.binding.epoch, permitsQuestionObservation(fresh, token: token),
              snapshots[conversationKey("local", original.conversationID)] == fresh,
              !dirtyConversations.contains(conversationKey("local", original.conversationID)),
              fresh.nativeApprovals?.authoritative == true,
              let current = nativeApprovals.first(where: { $0.id == original.id }), current.isCurrent,
              current.binding == original.binding, current.requestID == original.requestID,
              current.details == original.details,
              current.decisionState == .submitting else {
            setNativeApprovalState(original.requestFingerprint, .ready)
            return
        }
        let result = await sender(current, decision, fresh.revision)
        // The exact native request may already have disappeared. It never
        // becomes an approved/denied receipt, and a reconnect cannot resend it.
        setNativeApprovalState(original.requestFingerprint, result == .notApplied ? .ready : .outcomeUnknown)
        if result == .notApplied { requireFreshSnapshot(hostID: "local", conversationID: original.conversationID) }
    }

    private func setNativeApprovalState(_ fingerprint: String, _ state: CodexNativeApprovalDecisionState) {
        nativeApprovalAttempts[fingerprint] = state == .ready ? nil : state
        for index in nativeApprovals.indices where nativeApprovals[index].requestFingerprint == fingerprint {
            nativeApprovals[index].decisionState = state
        }
    }

    public func selectOption(groupID: String, questionID: String, optionID: String) {
        guard let index = editableIndex(groupID, questionID),
              let question = entries[index].group.questions.first(where: { $0.id == questionID }),
              question.options.contains(where: { $0.id == optionID }) else { return }
        var draft = entries[index].drafts[questionID] ?? initialDraft(question)
        draft.mode = .selection
        if question.allowsMultipleSelection {
            if !draft.selectedOptionIDs.insert(optionID).inserted { draft.selectedOptionIDs.remove(optionID) }
        } else {
            draft.selectedOptionIDs = [optionID]
        }
        entries[index].drafts[questionID] = draft
    }

    public func setText(groupID: String, questionID: String, text: String) {
        guard let index = editableIndex(groupID, questionID),
              let question = entries[index].group.questions.first(where: { $0.id == questionID }),
              question.allowsFreeText else { return }
        var draft = entries[index].drafts[questionID] ?? initialDraft(question)
        draft.text = text
        draft.mode = .text
        entries[index].drafts[questionID] = draft
    }

    public func setAnswerMode(groupID: String, questionID: String, mode: CodexQuestionAnswerMode) {
        guard let index = editableIndex(groupID, questionID),
              let question = entries[index].group.questions.first(where: { $0.id == questionID }),
              mode == .selection ? !question.options.isEmpty : question.allowsFreeText else { return }
        entries[index].drafts[questionID]?.mode = mode
    }

    public func setPage(groupID: String, index: Int) {
        guard let entryIndex = entries.firstIndex(where: { $0.id == groupID }),
              entries[entryIndex].group.questions.indices.contains(index),
              attempts[groupID] == nil else { return }
        entries[entryIndex].pageIndex = index
    }

    public func canSubmit(groupID: String) -> Bool {
        guard let entry = entry(id: groupID), isInQuestionScope(entry.group), entry.availability == .ready,
              sender != nil, refresher != nil, attempts[groupID] == nil,
              !retryNeedsRefresh.contains(groupID), !entry.group.questions.isEmpty,
              entry.group.unsupportedReason == nil else { return false }
        let questions = submittedQuestions(entry)
        return !questions.isEmpty && questions.allSatisfy {
            entry.states[$0.id] == .editing && answer(for: $0, draft: entry.drafts[$0.id]) != nil
        }
    }

    /// User gesture only. A refresh narrows the async turn race but cannot make IPC atomic.
    public func submit(groupID: String) async {
        guard canSubmit(groupID: groupID), let original = entry(id: groupID),
              let sender, let refresher else { return }
        let questionToken = questionObservationToken(original.group.conversationID)
        let id = UUID()
        let questions = submittedQuestions(original)
        let questionIDs = questions.map(\.id)
        attempts[groupID] = Attempt(id: id, binding: original.binding, group: original.group,
                                    questionIDs: questionIDs, revision: original.revision)
        setStates(groupID, questionIDs, to: .submitting)
        let fresh = await refresher(original.group, original.binding)
        guard attempts[groupID]?.id == id else { return }
        guard let fresh, permitsQuestionObservation(fresh, token: questionToken),
              fresh.binding == original.binding, fresh.hostID == original.group.hostID,
              fresh.conversationID == original.group.conversationID, fresh.authoritative,
              fresh.revision >= original.revision else {
            attempts.removeValue(forKey: groupID)
            setStates(groupID, questionIDs, to: .editing)
            if let index = entries.firstIndex(where: { $0.id == groupID }) {
                setTransientAvailability(.waitingForSnapshot, at: index)
            }
            return
        }
        apply(snapshot: fresh)
        guard permitsQuestionObservation(fresh, token: questionToken),
              attempts[groupID]?.id == id, let current = entry(id: groupID),
              current.group == original.group, current.binding == original.binding,
              current.availability == .ready,
              questionIDs.allSatisfy({ current.states[$0] == .submitting }),
              capability(for: current.group.kind) else {
            if attempts[groupID]?.id == id {
                attempts.removeValue(forKey: groupID)
                setStates(groupID, questionIDs, to: .editing)
            }
            return
        }
        let answers = questions.compactMap { answer(for: $0, draft: current.drafts[$0.id]) }
        guard answers.count == questions.count else {
            attempts.removeValue(forKey: groupID)
            setStates(groupID, questionIDs, to: .editing)
            return
        }
        attempts[groupID]?.revision = current.revision
        attempts[groupID]?.mayHaveWritten = true
        let submission = CodexQuestionSubmission(id: id, group: current.group, binding: current.binding,
                                                 revision: current.revision, answers: answers)
        let result = await sender(submission)
        guard let attempt = attempts[groupID], attempt.id == id,
              let latest = entry(id: groupID), latest.binding == attempt.binding,
              latest.group == attempt.group else { return }
        attempts.removeValue(forKey: groupID)
        guard latest.revision == attempt.revision else {
            setStates(groupID, questionIDs, to: .outcomeUnknown)
            return
        }
        switch result {
        case .accepted:
            setStates(groupID, questionIDs, to: original.group.kind == .blocking ? .outcomeUnknown : .awaitingConfirmation)
        case .outcomeUnknown:
            setStates(groupID, questionIDs, to: .outcomeUnknown)
        case .notApplied:
            retryNeedsRefresh.insert(groupID)
            setStates(groupID, questionIDs, to: .editing)
            if let index = entries.firstIndex(where: { $0.id == groupID }) {
                setTransientAvailability(.waitingForSnapshot, at: index)
            }
        }
    }

    public func refresh(groupID: String) async {
        guard let original = entry(id: groupID), isInQuestionScope(original.group), let refresher else { return }
        let questionToken = questionObservationToken(original.group.conversationID)
        guard let fresh = await refresher(original.group, original.binding),
              permitsQuestionObservation(fresh, token: questionToken),
              let latest = entry(id: groupID), latest.binding == original.binding,
              latest.group == original.group, fresh.binding == original.binding,
              fresh.hostID == original.group.hostID, fresh.conversationID == original.group.conversationID,
              fresh.authoritative, fresh.revision >= latest.revision,
              fresh.binding.epoch == activeEpoch,
              !retiredBindings.contains(conversationKey(fresh.hostID, fresh.conversationID) + bindingKey(fresh.binding)) else { return }
        apply(snapshot: fresh)
        guard permitsQuestionObservation(fresh, token: questionToken) else { return }
        retryNeedsRefresh.remove(groupID)
        if let index = entries.firstIndex(where: { $0.id == groupID }) { updateAvailability(at: index) }
    }

    private func submittedQuestions(_ entry: CodexQuestionEntry) -> [CodexNativeQuestion] {
        entry.group.kind == .blocking ? entry.group.questions : entry.currentQuestion.map { [$0] } ?? []
    }

    private func answer(for question: CodexNativeQuestion, draft: CodexQuestionAnswerDraft?) -> CodexQuestionAnswer? {
        guard let draft else { return nil }
        let values: [String]
        switch draft.mode {
        case .selection:
            guard !draft.selectedOptionIDs.isEmpty,
                  question.allowsMultipleSelection || draft.selectedOptionIDs.count == 1,
                  draft.selectedOptionIDs.isSubset(of: Set(question.options.map(\.id))) else { return nil }
            values = question.options.filter { draft.selectedOptionIDs.contains($0.id) }.map(\.value)
        case .text:
            guard question.allowsFreeText, !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  draft.text.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes else { return nil }
            values = [draft.text]
        }
        guard values.allSatisfy({ $0.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes }) else { return nil }
        return CodexQuestionAnswer(questionID: question.id, question: question.prompt, values: values)
    }

    private func initialDraft(_ question: CodexNativeQuestion) -> CodexQuestionAnswerDraft {
        CodexQuestionAnswerDraft(mode: question.options.isEmpty ? .text : .selection)
    }

    private func editableIndex(_ groupID: String, _ questionID: String) -> Int? {
        entries.firstIndex { $0.id == groupID && $0.states[questionID] == .editing && attempts[groupID] == nil }
    }

    private func setStates(_ groupID: String, _ questionIDs: [String], to state: CodexQuestionState) {
        guard let index = entries.firstIndex(where: { $0.id == groupID }) else { return }
        for id in questionIDs where entries[index].states[id]?.isTerminal != true {
            entries[index].states[id] = state
        }
    }

    private func invalidateAttempt(groupID: String) {
        guard let attempt = attempts.removeValue(forKey: groupID) else { return }
        setStates(groupID, attempt.questionIDs, to: attempt.mayHaveWritten ? .outcomeUnknown : .editing)
    }

    private func markUnconfirmedOutcomeUnknown(at index: Int) {
        for (id, state) in entries[index].states where state == .awaitingConfirmation {
            entries[index].states[id] = .outcomeUnknown
        }
    }

    private func setTransientAvailability(_ availability: CodexQuestionAvailability, at index: Int) {
        // A missing connection/baseline does not make an old question pending
        // again. These known reasons already prohibit sending.
        guard entries[index].availability != .turnEnded,
              entries[index].availability != .unsupported else { return }
        entries[index].availability = availability
    }

    private func updateAvailability(at index: Int, fromAuthoritativeSnapshot: Bool = false) {
        let entry = entries[index]
        if !fromAuthoritativeSnapshot,
           entry.availability == .turnEnded || entry.availability == .unsupported { return }
        let group = entry.group
        let key = conversationKey(group.hostID, group.conversationID)
        if entry.binding.epoch != activeEpoch || retiredBindings.contains(key + bindingKey(entry.binding)) { entries[index].availability = .disconnected }
        else if group.unsupportedReason != nil || !supported(group) { entries[index].availability = .unsupported }
        else if !isInQuestionScope(group) { entries[index].availability = .waitingForSnapshot }
        else if dirtyConversations.contains(key) { entries[index].availability = .waitingForSnapshot }
        else if retryNeedsRefresh.contains(group.id) { entries[index].availability = .waitingForSnapshot }
        else if let snapshot = snapshots[conversationKey(group.hostID, group.conversationID)], snapshot.authoritative {
            if group.kind == .asynchronous && (snapshot.currentTurnID != group.turnID || !snapshot.currentTurnIsRunning) {
                entries[index].availability = .turnEnded
            } else if !snapshot.groups.contains(where: { $0 == group }) {
                entries[index].availability = .waitingForSnapshot
            } else {
                entries[index].availability = capability(for: group.kind) ? .ready : .writeNotVerified
            }
        } else { entries[index].availability = .waitingForSnapshot }
    }

    private func capability(for kind: CodexQuestionKind) -> Bool {
        kind == .blocking ? blockingVerified : asynchronousVerified
    }

    private func supported(_ group: CodexNativeQuestionGroup) -> Bool {
        guard !group.questions.isEmpty, group.questions.count <= CodexNativeQuestionLimits.maximumQuestions,
              Set(group.questions.map(\.id)).count == group.questions.count else { return false }
        let bytes = group.questions.reduce(0) { total, question in
            total + question.id.utf8.count + question.header.utf8.count + question.prompt.utf8.count
                + question.options.reduce(0) { $0 + $1.id.utf8.count + $1.value.utf8.count + $1.label.utf8.count + ($1.detail?.utf8.count ?? 0) }
        }
        guard bytes <= CodexNativeQuestionLimits.maximumGroupBytes else { return false }
        return group.questions.allSatisfy { question in
            !question.id.isEmpty && !question.prompt.isEmpty
                && question.prompt.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes
                && question.options.count <= CodexNativeQuestionLimits.maximumOptions
                && Set(question.options.map(\.id)).count == question.options.count
                && question.options.allSatisfy { !$0.value.isEmpty && $0.value.utf8.count <= CodexNativeQuestionLimits.maximumTextBytes }
        }
    }

    private func matches(_ entry: CodexQuestionEntry, _ snapshot: CodexQuestionSnapshot) -> Bool {
        entry.group.hostID == snapshot.hostID && entry.group.conversationID == snapshot.conversationID
    }

    private func conversationKey(_ host: String, _ conversation: String) -> String { "\(host.utf8.count):\(host)\(conversation)" }
    private func bindingKey(_ binding: CodexQuestionBinding) -> String { "\(binding.epoch.uuidString):\(binding.ownerClientID)" }
}
