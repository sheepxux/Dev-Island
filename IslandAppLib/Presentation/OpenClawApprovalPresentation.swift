import Foundation
import IslandCore

/// A display projection, not a native payload or a transport capability. The
/// coordinator owns validation and maps its bounded snapshot into this value.
struct OpenClawApprovalPresentationEntry: Equatable {
    enum Choice: String, CaseIterable, Hashable {
        case once = "allow-once"
        case deny

        var nativeChoice: OpenClawApprovalChoice {
            switch self {
            case .once: return .once
            case .deny: return .deny
            }
        }
    }

    enum State: Equatable {
        case pending
        case sending
        case confirmed(Choice)
        case handledElsewhere
        case expired
        case unconfirmed
        case unavailable
    }

    struct Execution: Equatable {
        let command: String
        let host: String?
        let nodeID: String?
        let cwd: String?
        let warningText: String?
    }

    struct Plugin: Equatable {
        let title: String
        let description: String
        let severity: String?
        let toolName: String?
    }

    enum Content: Equatable {
        case execution(Execution)
        case plugin(Plugin)

        var kind: OpenClawApprovalPresentationIdentity.Kind {
            switch self {
            case .execution: return .execution
            case .plugin: return .plugin
            }
        }
    }

    let identity: OpenClawApprovalPresentationIdentity
    let content: Content
    let offeredChoices: Set<Choice>
    let expiresAt: Date
    let state: State
}

extension OpenClawApprovalPresentationEntry {
    init(_ entry: OpenClawApprovalEntry, isConnectionReady: Bool = true) {
        identity = .init(kind: entry.kind == .execution ? .execution : .plugin,
                         nativeID: entry.nativeID, revision: entry.revision, entryID: entry.id)
        switch entry.kind {
        case .execution:
            content = .execution(.init(command: entry.command ?? "", host: entry.host, nodeID: entry.nodeID,
                                       cwd: entry.cwd, warningText: entry.warningText))
        case .plugin:
            content = .plugin(.init(title: entry.title ?? "", description: entry.description ?? "",
                                    severity: entry.severity, toolName: entry.toolName))
        }
        offeredChoices = Set(entry.choices.map { $0 == .once ? Choice.once : .deny })
        expiresAt = entry.expiresAt
        switch entry.state {
        case .pending: state = isConnectionReady ? .pending : .unavailable
        case .sending: state = .sending
        case .confirmed(let choice): state = .confirmed(choice == .once ? .once : .deny)
        case .handledElsewhere: state = .handledElsewhere
        case .expired: state = .expired
        case .unconfirmed: state = .unconfirmed
        case .unavailable: state = .unavailable
        }
    }
}

struct OpenClawApprovalPresentationIdentity: Hashable {
    enum Kind: String, Hashable {
        case execution
        case plugin
    }

    let kind: Kind
    let nativeID: String
    let revision: String
    let entryID: String

    init(kind: Kind, nativeID: String, revision: String, entryID: String? = nil) {
        self.kind = kind
        self.nativeID = nativeID
        self.revision = revision
        self.entryID = entryID ?? nativeID
    }
}

struct OpenClawApprovalPresentationReceiptClock: Hashable {
    let identity: OpenClawApprovalPresentationIdentity
    let isVisible: Bool
}

enum OpenClawApprovalPresentation {
    typealias Entry = OpenClawApprovalPresentationEntry
    static let receiptDurationNanoseconds: UInt64 = 1_200_000_000

    static func hasCompleteContent(_ entry: Entry) -> Bool {
        guard entry.identity.kind == entry.content.kind,
              hasText(entry.identity.nativeID), hasText(entry.identity.revision) else { return false }
        switch entry.content {
        case .execution(let execution):
            guard hasText(execution.command) else { return false }
            switch execution.host {
            case "gateway": return true
            case "node": return hasText(execution.nodeID)
            default: return false
            }
        case .plugin(let plugin):
            // These native metadata fields are optional. Never invent a safe
            // severity or block a complete request merely because they are absent.
            return hasText(plugin.title) && hasText(plugin.description)
        }
    }

    static func displayedState(_ entry: Entry, at now: Date) -> Entry.State {
        guard entry.state == .pending else { return entry.state }
        guard entry.expiresAt.timeIntervalSince1970.isFinite, hasCompleteContent(entry),
              !entry.offeredChoices.isEmpty else { return .unavailable }
        return entry.expiresAt > now ? .pending : .expired
    }

    static func canRespond(_ entry: Entry, choice: Entry.Choice, at now: Date) -> Bool {
        displayedState(entry, at: now) == .pending && entry.offeredChoices.contains(choice)
    }

    static func isReceipt(_ entry: Entry) -> Bool {
        switch entry.state {
        case .confirmed, .handledElsewhere, .expired: return true
        default: return false
        }
    }

    static func isReceipt(_ entry: OpenClawApprovalEntry) -> Bool {
        switch entry.state {
        case .confirmed, .handledElsewhere, .expired: return true
        default: return false
        }
    }

    static func headerKey(_ entry: Entry) -> String {
        switch entry.content {
        case .execution: return "OpenClaw execution approval"
        case .plugin: return "OpenClaw plugin approval"
        }
    }

    static func messageKey(_ entry: Entry, at now: Date) -> String {
        switch displayedState(entry, at: now) {
        case .pending:
            switch entry.content {
            case .execution: return "Review the complete command and execution target before responding."
            case .plugin: return "Review this plugin request before responding."
            }
        case .sending: return "Sending…"
        case .confirmed(let choice):
            switch (entry.content.kind, choice) {
            case (.execution, .once): return "OpenClaw confirmed permission for this execution."
            case (.execution, .deny): return "OpenClaw confirmed denial of this execution."
            case (.plugin, .once): return "OpenClaw confirmed permission for this plugin action."
            case (.plugin, .deny): return "OpenClaw confirmed denial of this plugin action."
            }
        case .handledElsewhere: return "This request is no longer available here. Continue in OpenClaw."
        case .expired: return "This approval expired. Continue in OpenClaw."
        case .unconfirmed: return "The response could not be confirmed. Continue in OpenClaw before trying again."
        case .unavailable: return "This request must be handled in OpenClaw."
        }
    }

    static func receiptTitleKey(_ entry: Entry) -> String {
        guard case .confirmed(let choice) = entry.state else {
            switch entry.state {
            case .expired: return "Approval expired"
            case .handledElsewhere: return "Approval no longer available"
            default: return headerKey(entry)
            }
        }
        switch (entry.content.kind, choice) {
        case (.execution, .once): return "Execution allowed once"
        case (.execution, .deny): return "Execution denied"
        case (.plugin, .once): return "Plugin action allowed once"
        case (.plugin, .deny): return "Plugin action denied"
        }
    }

    static func receiptSummary(_ entry: Entry) -> String {
        switch entry.content {
        case .execution(let execution): return execution.command
        case .plugin(let plugin): return plugin.title
        }
    }

    static func hasText(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct OpenClawApprovalPresentationAttentionSnapshot: Equatable {
    struct Candidate: Equatable {
        let identity: OpenClawApprovalPresentationIdentity
        let taskIdentity: TaskIdentity?
    }

    let candidates: [Candidate]
    let retiredIDs: Set<OpenClawApprovalPresentationIdentity>

    init(entries: [OpenClawApprovalEntry], isConnectionReady: Bool = true, now: Date = Date()) {
        candidates = entries.compactMap { entry in
            let display = OpenClawApprovalPresentationEntry(entry, isConnectionReady: isConnectionReady)
            guard display.offeredChoices.contains(where: {
                OpenClawApprovalPresentation.canRespond(display, choice: $0, at: now)
            }) else { return nil }
            return Candidate(identity: display.identity, taskIdentity: entry.taskIdentity)
        }
        retiredIDs = Set(entries.filter(OpenClawApprovalPresentation.isReceipt).map {
            OpenClawApprovalPresentationEntry($0).identity
        })
    }
}

struct OpenClawApprovalPresentationAttentionTracker {
    private var announcedIDs: Set<OpenClawApprovalPresentationIdentity> = []

    mutating func consume(_ snapshot: OpenClawApprovalPresentationAttentionSnapshot)
        -> OpenClawApprovalPresentationAttentionSnapshot.Candidate? {
        announcedIDs.formUnion(snapshot.retiredIDs)
        let next = snapshot.candidates.first { !announcedIDs.contains($0.identity) }
        announcedIDs.formUnion(snapshot.candidates.map(\.identity))
        return next
    }
}

/// The panel supplies visibility and shares its collapse policy with other
/// receipts. A hidden card never consumes its receipt time or wins a late race.
struct OpenClawApprovalPresentationReceiptState {
    private(set) var completingIDs: Set<OpenClawApprovalPresentationIdentity> = []

    func activeReceipts(in entries: [OpenClawApprovalPresentationEntry]) -> [OpenClawApprovalPresentationEntry] {
        entries.filter { OpenClawApprovalPresentation.isReceipt($0) && !completingIDs.contains($0.identity) }
    }

    mutating func beginCompletion(_ identity: OpenClawApprovalPresentationIdentity,
                                  entries: [OpenClawApprovalPresentationEntry], isVisible: Bool) -> Bool {
        guard isVisible, !completingIDs.contains(identity),
              entries.contains(where: { $0.identity == identity && OpenClawApprovalPresentation.isReceipt($0) })
        else { return false }
        completingIDs.insert(identity)
        return true
    }

    mutating func reconcile(_ entries: [OpenClawApprovalPresentationEntry]) {
        completingIDs.formIntersection(Set(entries.filter(OpenClawApprovalPresentation.isReceipt).map(\.identity)))
    }
}
