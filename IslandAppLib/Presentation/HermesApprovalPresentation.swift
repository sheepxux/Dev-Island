import Foundation
import IslandCore

struct HermesApprovalIdentity: Hashable {
    let entryID: String
    let revision: String

    init(_ entry: HermesNativeApprovalEntry) {
        entryID = entry.id
        revision = entry.revision
    }
}

struct HermesApprovalReceiptClock: Hashable {
    let identity: HermesApprovalIdentity
    let isVisible: Bool
}

/// Native approvals keep their own identities and never become Hook decisions.
enum HermesApprovalPresentation {
    static func isReceipt(_ entry: HermesNativeApprovalEntry) -> Bool {
        switch entry.state {
        case .confirmed, .handledElsewhere: return true
        default: return false
        }
    }

    static func canRespond(_ entry: HermesNativeApprovalEntry, choice: HermesNativeApprovalChoice) -> Bool {
        entry.state == .pending && entry.choices.contains(choice)
            && !entry.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func messageKey(_ entry: HermesNativeApprovalEntry) -> String {
        switch entry.state {
        case .pending: return "Review the full command before responding."
        case .sending: return "Sending…"
        case .confirmed(.once): return "Execution allowed once"
        case .confirmed(.deny): return "Execution denied"
        case .handledElsewhere: return "This request is no longer available here. Continue in Hermes."
        case .unconfirmed: return "The response could not be confirmed. Continue in Hermes before trying again."
        case .unavailable: return "This request must be handled in Hermes."
        }
    }
}

struct HermesApprovalAttentionSnapshot: Equatable {
    struct Candidate: Equatable {
        let identity: HermesApprovalIdentity
        let taskIdentity: TaskIdentity
    }

    let candidates: [Candidate]
    let retiredIDs: Set<HermesApprovalIdentity>

    init(entries: [HermesNativeApprovalEntry]) {
        candidates = entries.filter {
            HermesApprovalPresentation.canRespond($0, choice: .once)
                || HermesApprovalPresentation.canRespond($0, choice: .deny)
        }.map { Candidate(identity: HermesApprovalIdentity($0), taskIdentity: $0.taskIdentity) }
        retiredIDs = Set(entries.filter(HermesApprovalPresentation.isReceipt).map(HermesApprovalIdentity.init))
    }
}

struct HermesApprovalAttentionTracker {
    private var announcedIDs: Set<HermesApprovalIdentity> = []

    mutating func consume(_ snapshot: HermesApprovalAttentionSnapshot) -> TaskIdentity? {
        announcedIDs.formUnion(snapshot.retiredIDs)
        let next = snapshot.candidates.first { !announcedIDs.contains($0.identity) }
        announcedIDs.formUnion(snapshot.candidates.map(\.identity))
        return next?.taskIdentity
    }
}

/// A hidden panel never expires a receipt. Keep a completed one through the
/// closing animation; it cannot suppress collapse or restart its timer.
struct HermesApprovalReceiptState {
    private(set) var completingIDs: Set<HermesApprovalIdentity> = []

    func activeReceipts(in entries: [HermesNativeApprovalEntry]) -> [HermesNativeApprovalEntry] {
        entries.filter {
            HermesApprovalPresentation.isReceipt($0) && !completingIDs.contains(HermesApprovalIdentity($0))
        }
    }

    mutating func beginCompletion(_ identity: HermesApprovalIdentity,
                                  entries: [HermesNativeApprovalEntry], isLive: Bool) -> Bool {
        guard isLive, !completingIDs.contains(identity),
              entries.contains(where: { HermesApprovalIdentity($0) == identity && HermesApprovalPresentation.isReceipt($0) })
        else { return false }
        completingIDs.insert(identity)
        return true
    }

    mutating func reconcile(_ entries: [HermesNativeApprovalEntry]) {
        completingIDs.formIntersection(Set(entries.filter(HermesApprovalPresentation.isReceipt).map(HermesApprovalIdentity.init)))
    }
}
