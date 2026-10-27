import Foundation

/// Reuses the question editor's memory-only drafts and submission state.
/// Only the official question receipt can turn an answer into a confirmation.
@MainActor
public final class OpenClawQuestionService {
    public let questions = CodexQuestionCoordinator()
    private var client: OpenClawQuestionClient
    private let makeClient: @MainActor () -> OpenClawQuestionClient
    private var binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "openclaw-local")
    private var requests: [String: OpenClawNativeQuestionRequest] = [:]
    private var confirmed: Set<String> = []
    private var revision = 0
    private var loop: Task<Void, Never>?
    private var refreshing = false
    private var submitting = false

    public convenience init() { self.init(makeClient: { .init() }) }

    init(makeClient: @escaping @MainActor () -> OpenClawQuestionClient) {
        self.makeClient = makeClient
        self.client = makeClient()
        questions.bind(epoch: binding.epoch)
        questions.setCapabilities(blocking: true, asynchronous: false)
        questions.configureTransport(sender: { [weak self] submission in
            await self?.send(submission) ?? .notApplied
        }, refresh: { [weak self] group, binding in
            guard let self, self.binding == binding else { return nil }
            guard await self.refresh() else { return nil }
            return self.snapshot(conversationID: group.conversationID)
        })
    }

    public func start() {
        guard loop == nil else { return }
        let epoch = binding.epoch
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.binding.epoch == epoch else { return }
                let available = await self.refresh()
                guard self.binding.epoch == epoch, !Task.isCancelled else { return }
                if [.unsupportedVersion, .notRunning].contains(self.questions.desktopConnectionState) {
                    self.loop = nil
                    self.replaceClient(state: self.questions.desktopConnectionState)
                    return
                }
                let delay = available ? 8 : self.questions.desktopConnectionState == .stopped ? 1 : 30
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
            }
        }
    }

    public func stop() {
        loop?.cancel(); loop = nil
        replaceClient(state: .stopped)
    }

    private func replaceClient(state: CodexDesktopQuestionConnectionState) {
        client.stop()
        client = makeClient()
        binding = .init(epoch: UUID(), ownerClientID: "openclaw-local")
        confirmed.removeAll()
        questions.bind(epoch: binding.epoch)
        questions.setDesktopConnectionState(state)
    }

    public func sessionKey(groupID: String) -> String? { requests[groupID]?.sessionKey }
    public func expiresAt(groupID: String) -> Date? { requests[groupID]?.expiresAt }

    @discardableResult
    func refresh() async -> Bool {
        guard !refreshing, !submitting else { return false }
        refreshing = true
        defer { refreshing = false }
        let epoch = binding.epoch
        do {
            let current = try await client.refresh()
            guard epoch == binding.epoch, !Task.isCancelled else { return false }
            let conversations = Set(current.map { $0.group.conversationID })
            guard conversations.count <= 32 else { throw OpenClawQuestionFailure.unsupportedPayload }
            let previous = Set(requests.values.map { $0.group.conversationID })
            requests = Dictionary(uniqueKeysWithValues: current.map { ($0.group.id, $0) })
            revision &+= 1
            questions.setDesktopConnectionState(.connected)
            for conversation in previous.subtracting(conversations) {
                questions.apply(snapshot: snapshot(conversationID: conversation))
            }
            questions.retireQuestionConversations(hostID: "openclaw-local", keeping: conversations)
            for conversation in conversations {
                questions.apply(snapshot: snapshot(conversationID: conversation))
            }
            return true
        } catch {
            guard epoch == binding.epoch else { return false }
            for request in requests.values {
                questions.requireFreshSnapshot(hostID: "openclaw-local", conversationID: request.group.conversationID)
            }
            switch error {
            case OpenClawQuestionFailure.unsupportedVersion:
                questions.setDesktopConnectionState(.unsupportedVersion)
            case OpenClawQuestionFailure.installationUnavailable,
                 OpenClawQuestionFailure.executableUnavailable:
                questions.setDesktopConnectionState(.notRunning)
            default: questions.setDesktopConnectionState(.unavailable)
            }
            return false
        }
    }

    private func snapshot(conversationID: String, resolved: Set<String> = []) -> CodexQuestionSnapshot {
        .init(hostID: "openclaw-local", conversationID: conversationID,
              revision: revision, binding: binding,
              groups: requests.values.filter { $0.group.conversationID == conversationID }
                .sorted { $0.createdAt < $1.createdAt }.map(\.group),
              resolvedGroupIDs: resolved,
              currentTurnID: requests.values.first { $0.group.conversationID == conversationID }?.group.turnID
                ?? "retired")
    }

    private func send(_ submission: CodexQuestionSubmission) async -> CodexQuestionSendResult {
        guard !submitting, submission.binding == binding,
              let request = requests[submission.group.id], request.group == submission.group,
              submission.revision == revision, !confirmed.contains(request.group.id) else { return .notApplied }
        let answers = Dictionary(uniqueKeysWithValues: submission.answers.map { ($0.questionID, $0.values) })
        submitting = true
        defer { submitting = false }
        let result = await client.submit(request, answers: answers, resolutionID: submission.id)
        guard submission.binding == binding else { return .outcomeUnknown }
        switch result {
        case .confirmed:
            confirmed.insert(request.group.id)
            requests.removeValue(forKey: request.group.id)
            revision &+= 1
            questions.apply(snapshot: snapshot(conversationID: request.group.conversationID,
                                                resolved: [request.group.id]))
            return .accepted
        case .handledElsewhere:
            requests.removeValue(forKey: request.group.id)
            revision &+= 1
            questions.apply(snapshot: snapshot(conversationID: request.group.conversationID))
            return .notApplied
        case .changed, .unavailable: return .notApplied
        case .unconfirmed: return .outcomeUnknown
        }
    }
}
