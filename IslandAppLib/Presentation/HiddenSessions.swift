import Foundation
import IslandCore
import Observation

/// The sessions the island shows: every session but the ones that went
/// silent while "working" (`IdleSessionCleanup`) and the ones the user put
/// away (`HiddenSessions`). The compact island, the panel and the session
/// switcher all go by this one list, so the switcher never lands on a row
/// the panel does not have.
@MainActor
enum IslandSessionList {
    static func shown(_ tasks: [AgentTask], now: Date = .now,
                      idleLimit: TimeInterval = IdleSessionCleanup.limit(),
                      hidden: HiddenSessions = .shared) -> [AgentTask] {
        hidden.visible(IdleSessionCleanup.visible(tasks, now: now, limit: idleLimit))
    }
}

/// When a session the user hid from the island stays hidden.
enum HiddenSessionPolicy {
    /// A session that waits on the user cannot be hidden: its request has
    /// to stay in sight.
    static func canHide(_ status: TaskStatus) -> Bool { status != .waiting }

    /// Hidden until it needs the user, or starts working again after it
    /// had come to rest. A session hidden while it worked stays hidden
    /// through the end of that turn.
    static func isHidden(status: TaskStatus, hiddenAt: TaskStatus?) -> Bool {
        guard let hiddenAt else { return false }
        if status == .waiting { return false }
        if status == .running, hiddenAt != .running { return false }
        return true
    }

    /// What to remember once the session's status has changed: its new
    /// status while it stays hidden, nothing once it is back.
    static func record(after status: TaskStatus, hiddenAt: TaskStatus) -> TaskStatus? {
        isHidden(status: status, hiddenAt: hiddenAt) ? status : nil
    }
}

/// The sessions the user hid from the island, as Vibe Island's cards can be
/// put away from under the pointer. Kept in memory only: quitting Dev
/// Island brings them all back.
///
/// Hiding takes a session out of the island's count, its compact line and
/// its panel, and out of the session switcher's round. It does not end the
/// session or touch its Agent, and the menu bar still counts it.
@Observable @MainActor
final class HiddenSessions {
    static let shared = HiddenSessions()

    /// Each hidden session, with the status it had when hidden or when it
    /// last came to rest.
    private(set) var hiddenAt: [TaskIdentity: TaskStatus] = [:]

    init() {}

    func hide(_ task: AgentTask) {
        guard HiddenSessionPolicy.canHide(task.status) else { return }
        hiddenAt[task.identity] = task.status
    }

    func showAll() {
        guard !hiddenAt.isEmpty else { return }
        hiddenAt = [:]
    }

    func isHidden(_ task: AgentTask) -> Bool {
        HiddenSessionPolicy.isHidden(status: task.status, hiddenAt: hiddenAt[task.identity])
    }

    /// The sessions the island shows: every session that is not hidden,
    /// without the subagents of one that is.
    func visible(_ tasks: [AgentTask]) -> [AgentTask] {
        guard !hiddenAt.isEmpty else { return tasks }
        let hidden = Set(tasks.filter(isHidden).map(\.identity))
        guard !hidden.isEmpty else { return tasks }
        return tasks.filter { task in
            !hidden.contains(task.identity) && !(task.parentIdentity.map(hidden.contains) ?? false)
        }
    }

    /// How many of these sessions are hidden right now.
    func hiddenCount(in tasks: [AgentTask]) -> Int {
        hiddenAt.isEmpty ? 0 : tasks.filter { $0.parentIdentity == nil && isHidden($0) }.count
    }

    /// What `reconcile` depends on; empty while nothing is hidden, so an
    /// island with nothing hidden pays nothing for this.
    func signature(_ tasks: [AgentTask]) -> [String] {
        hiddenAt.isEmpty ? [] : tasks.map { "\($0.source)\u{1F}\($0.id)\u{1F}\($0.status.rawValue)" }
    }

    /// Follow the sessions' statuses: forget the ones that came back or
    /// are gone, and remember where the others came to rest.
    func reconcile(_ tasks: [AgentTask]) {
        guard !hiddenAt.isEmpty else { return }
        let statuses = Dictionary(tasks.map { ($0.identity, $0.status) }, uniquingKeysWith: { first, _ in first })
        var next: [TaskIdentity: TaskStatus] = [:]
        for (identity, hiddenStatus) in hiddenAt {
            guard let status = statuses[identity],
                  let record = HiddenSessionPolicy.record(after: status, hiddenAt: hiddenStatus) else { continue }
            next[identity] = record
        }
        if next != hiddenAt { hiddenAt = next }
    }
}
