import Foundation
import IslandCore

/// One pending reveal per display. Observing happens outside the session list
/// so a request can leave an editor before its destination mounts. Consuming
/// happens only in the live destination, and never waits for a future task.
struct IslandPanelNavigationState {
    var selectedNativeQuestionID: String?
    private(set) var pendingReveal: IslandCoordinator.ExplicitRevealIntent?
    private var observedRevealID: UUID?

    init(selectedNativeQuestionID: String? = nil) {
        self.selectedNativeQuestionID = selectedNativeQuestionID
    }

    @discardableResult
    mutating func observe(_ intent: IslandCoordinator.ExplicitRevealIntent?) -> Bool {
        guard let intent else {
            cancelPendingReveal()
            return false
        }
        guard intent.id != observedRevealID else { return false }
        observedRevealID = intent.id
        pendingReveal = intent
        selectedNativeQuestionID = nil
        return true
    }

    mutating func selectQuestion(_ id: String?) {
        cancelPendingReveal()
        selectedNativeQuestionID = id
    }

    mutating func cancelPendingReveal() {
        pendingReveal = nil
    }

    /// Checking the exact receipt also invalidates an already scheduled
    /// scroll when another click, collapse or manual navigation supersedes it.
    mutating func consume(_ id: UUID, isLive: Bool) -> IslandCoordinator.ExplicitRevealIntent? {
        guard isLive, selectedNativeQuestionID == nil,
              let intent = pendingReveal, intent.id == id else { return nil }
        pendingReveal = nil
        return intent
    }

    struct Trigger: Equatable {
        let id: UUID?
        let isLive: Bool
    }
}

/// Anchors come from rendered rows, never simply from the task store. A
/// child's real pending request wins over the parent's activity container.
struct IslandSessionRevealTargets {
    enum ListAnchor: Hashable { case start }

    /// A task changes containers when attention ends. Distinct render IDs
    /// prevent LazyVStack from retaining the card from its former ForEach.
    enum TaskAnchor: Hashable {
        case waiting(TaskIdentity)
        case session(TaskIdentity)

        init(_ task: AgentTask) {
            self = task.status == .waiting ? .waiting(task.identity) : .session(task.identity)
        }
    }

    private var anchors: [TaskIdentity: AnyHashable] = [:]
    private let families: TaskFamilyPresentation

    init(attention: [IslandAttentionItem], fallbackQuestions: [CodexQuestionEntry],
         visibleTasks: [AgentTask], families: TaskFamilyPresentation) {
        self.families = families
        for item in attention {
            if let owner = item.taskIdentity, anchors[owner] == nil {
                anchors[owner] = AnyHashable(item.id)
            }
        }
        for entry in fallbackQuestions {
            let owner = TaskIdentity(source: "codex", id: entry.group.conversationID)
            if anchors[owner] == nil {
                anchors[owner] = AnyHashable(IslandAttentionItem.ID.nativeQuestion(entry.id))
            }
        }
        for task in visibleTasks where anchors[task.identity] == nil {
            anchors[task.identity] = AnyHashable(TaskAnchor(task))
        }
    }

    func anchor(for identity: TaskIdentity) -> AnyHashable? {
        if let exact = anchors[identity] { return exact }
        for root in families.roots where families.children(of: root.identity).contains(where: { $0.id == identity }) {
            return anchors[root.identity]
        }
        return nil
    }
}
