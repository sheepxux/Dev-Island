import Foundation
import IslandCore

enum IslandAttentionItem: Identifiable {
    enum ID: Hashable {
        case action(UUID)
        case nativeQuestion(String)
        case codexApproval(String)
        case hermesApproval(String)
        case openClawApproval(String)
    }

    case action(AgentActionRequest)
    case nativeQuestion(CodexQuestionEntry)
    case codexApproval(CodexNativeApproval)
    case hermesApproval(HermesNativeApprovalEntry)
    case openClawApproval(OpenClawApprovalEntry)

    var id: ID {
        switch self {
        case .action(let request): return .action(request.id)
        case .nativeQuestion(let entry): return .nativeQuestion(entry.id)
        case .codexApproval(let entry): return .codexApproval(entry.id)
        case .hermesApproval(let entry): return .hermesApproval(entry.id)
        case .openClawApproval(let entry): return .openClawApproval(entry.id)
        }
    }

    var taskIdentity: TaskIdentity? {
        switch self {
        case .action(let request): return request.taskIdentity
        case .nativeQuestion(let entry):
            return entry.group.islandTaskIdentity
        case .codexApproval(let entry): return entry.taskIdentity
        case .hermesApproval(let entry): return entry.taskIdentity
        case .openClawApproval(let entry): return entry.taskIdentity
        }
    }
}

extension IslandAttentionItem {
    /// What waits, as one short line for the centre of the compact island
    /// on a display without a notch, as Vibe Island shows it there ("Bash:
    /// echo h…"): the tool, then the first line of the command or the file
    /// it would change. The island is always on screen, so obvious secrets
    /// in a command are masked here (`CommandTextRedaction`); the approval
    /// card itself still shows the whole command to decide on. `nil` when
    /// the item has no such line (a question, a plan, a request whose
    /// details the Agent does not report).
    var compactLine: String? {
        switch self {
        case .action(let request):
            guard request.kind == .permission else { return nil }
            let prefix = "Approve "
            let tool = request.title.hasPrefix(prefix) ? String(request.title.dropFirst(prefix.count)) : request.title
            if let change = request.fileChange {
                return Self.line(tool: tool, subject: change.fileName, masks: false)
            }
            return Self.line(tool: tool, subject: request.detail, masks: true)
        case .codexApproval(let approval):
            switch approval.details {
            case .command(let command, _, _)?:
                return Self.line(tool: "Bash", subject: command, masks: true)
            case .fileChange(_, _, _, let changes)?:
                let name = changes.first.map { ($0.path as NSString).lastPathComponent }
                return Self.line(tool: "Edit", subject: name, masks: false)
            case nil:
                return nil
            }
        case .nativeQuestion, .hermesApproval, .openClawApproval:
            return nil
        }
    }

    private static func line(tool: String, subject: String?, masks: Bool) -> String? {
        let tool = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tool.isEmpty else { return nil }
        let first = subject?.split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !first.isEmpty else { return tool }
        let shown = masks ? CommandTextRedaction.redacted(first) : first
        return "\(tool): \(String(shown.prefix(AgentToolActivity.maximumSubjectCharacters)))"
    }
}

/// Cross-transport order is the order this panel first observes a request.
/// Native questions have no comparable creation timestamp. When first seen
/// together, retain each source's order with blocking Hook requests first.
/// Draft edits and stream refreshes never move existing requests.
struct IslandAttentionQueue {
    private(set) var observedIDs: [IslandAttentionItem.ID] = []

    func ordered(_ current: [IslandAttentionItem.ID]) -> [IslandAttentionItem.ID] {
        let live = Set(current)
        var result = observedIDs.filter { live.contains($0) }
        var known = Set(result)
        for identity in current where known.insert(identity).inserted {
            result.append(identity)
        }
        return result
    }

    mutating func reconcile(_ current: [IslandAttentionItem.ID]) {
        observedIDs = ordered(current)
    }
}

struct IslandAttentionPresentation {
    let currentIDs: [IslandAttentionItem.ID]
    let items: [IslandAttentionItem]
    let count: Int
    let representedTaskIDs: Set<TaskIdentity>

    func isKeyboardPrimary(_ request: AgentActionRequest) -> Bool {
        items.first?.id == .action(request.id)
    }

    init(tasks: [AgentTask], requests: [AgentActionRequest],
         nativeEntries: [CodexQuestionEntry], hermesEntries: [HermesNativeApprovalEntry] = [],
         openClawEntries: [OpenClawApprovalEntry] = [],
         codexApprovals: [CodexNativeApproval] = [],
         queue: IslandAttentionQueue) {
        let activeNative = nativeEntries.filter {
            NativeQuestionPresentationSnapshot(entries: [$0]).pendingCount > 0
        }
        let activeHermes = hermesEntries.filter { !HermesApprovalPresentation.isReceipt($0) }
        let activeOpenClaw = openClawEntries.filter { !OpenClawApprovalPresentation.isReceipt($0) }
        let candidates = requests.map(IslandAttentionItem.action)
            + activeNative.map(IslandAttentionItem.nativeQuestion)
            + codexApprovals.map(IslandAttentionItem.codexApproval)
            + activeHermes.map(IslandAttentionItem.hermesApproval)
            + activeOpenClaw.map(IslandAttentionItem.openClawApproval)
        currentIDs = candidates.map(\.id)
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var actionSessions: Set<TaskIdentity> = []
        items = queue.ordered(currentIDs).compactMap { identity in
            guard let item = byID[identity] else { return nil }
            // One actionable surface per session; remaining requests keep
            // their own queue positions and are revealed after resolution.
            if case .action(let request) = item,
               !actionSessions.insert(request.taskIdentity).inserted { return nil }
            return item
        }
        let represented = Set(candidates.compactMap(\.taskIdentity))
        representedTaskIDs = represented
        count = requests.count + NativeQuestionPresentationSnapshot(entries: activeNative).pendingCount
            + activeHermes.count + activeOpenClaw.count
            + codexApprovals.count
            + tasks.filter { $0.status == .waiting && !represented.contains($0.identity) }.count
    }
}

/// Every receipt source shares the same last-receipt rule. The caller retires
/// the completing receipt before consulting this snapshot, retaining its view
/// only when the host accepts collapse and needs it through the fade.
struct IslandReceiptCompletionPolicy {
    let pendingAttentionCount: Int
    let hasHookReceipt: Bool
    let hasCodexReceipt: Bool
    let hasHermesReceipt: Bool
    let hasOpenClawReceipt: Bool
    var hasVisibleExpandedRecap = false

    var canCollapse: Bool {
        pendingAttentionCount == 0 && !hasHookReceipt && !hasCodexReceipt
            && !hasHermesReceipt && !hasOpenClawReceipt && !hasVisibleExpandedRecap
    }
}

/// Group background work using the known local working directory, without
/// reading the filesystem or treating equal folder names as equal projects.
struct IslandProjectGroup: Identifiable {
    let id: String
    let title: String?
    let path: String?
    var tasks: [AgentTask]

    static func groups(for tasks: [AgentTask]) -> [IslandProjectGroup] {
        var result: [IslandProjectGroup] = []
        var indices: [String: Int] = [:]
        for task in tasks {
            let url = URL(string: task.taskURL)
            let path = url.flatMap { url -> String? in
                guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                      url.path.hasPrefix("/") else { return nil }
                return url.standardizedFileURL.path
            }
            let key = path.map { "project:" + $0 } ?? "other-sessions"
            if let index = indices[key] {
                result[index].tasks.append(task)
            } else {
                indices[key] = result.count
                let title = path.map { URL(fileURLWithPath: $0).lastPathComponent }
                result.append(.init(id: key, title: title, path: path, tasks: [task]))
            }
        }
        let titleCounts = Dictionary(result.compactMap { $0.title }.map { ($0, 1) }, uniquingKeysWith: +)
        return result.map { group in
            guard let title = group.title, titleCounts[title, default: 0] > 1,
                  let path = group.path else { return group }
            // Keep colliding workspace names distinguishable at a glance.
            return .init(id: group.id, title: path, path: path, tasks: group.tasks)
        }
    }
}
