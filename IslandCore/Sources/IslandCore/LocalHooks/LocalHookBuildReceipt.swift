import Foundation

/// One memory-only historical receipt, scoped to one serve incarnation and
/// configuration generation. Same-UID authentication is not code attestation.
/// All lock work is fixed-size; no callback, I/O or actor hop runs under it.
final class LocalHookBuildReceiptAuthority: @unchecked Sendable {
    struct Serve: Equatable, Sendable {
        fileprivate let id: UUID
        let serverToken: UInt64
        let expectedBuild: OpenClawPluginBuildLabel
    }

    struct Permit: Equatable, Sendable {
        fileprivate let authority: LocalHookBuildReceiptAuthority
        fileprivate let serve: Serve
        fileprivate let activation: UInt64
        fileprivate var storage: OpenClawStorageAdmission.Snapshot?

        var expectedBuild: OpenClawPluginBuildLabel { serve.expectedBuild }
        var isCurrent: Bool { (storage?.isCurrent ?? true) && authority.isCurrent(self) }
        var hasReceivedCurrentActivity: Bool { isCurrent && authority.hasReceipt(for: self) }

        @discardableResult
        func recordCurrentActivity(source: String, event: LocalAgentEvent) -> Bool {
            guard isCurrent, source == "openclaw", event.openClawPluginBuildStatus == .current else { return false }
            return authority.record(self)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.authority === rhs.authority && lhs.serve == rhs.serve && lhs.activation == rhs.activation
                && lhs.storage === rhs.storage
        }
    }

    private let lock = NSLock()
    private var serve: Serve?
    private var activation: UInt64 = 0
    private var receiptActivation: UInt64?
    private var stateRevision: UInt64 = 0

    var revision: UInt64 { lock.withLock { stateRevision } }

    func beginServe(serverToken: UInt64, expectedBuildIdentifier: String) -> Serve {
        lock.withLock {
            let next = Serve(id: UUID(), serverToken: serverToken,
                             expectedBuild: OpenClawPluginBuildLabel(expectedBuildIdentifier))
            serve = next
            receiptActivation = nil
            stateRevision &+= 1
            return next
        }
    }

    func issue(source: String, serve requested: Serve) -> Permit? {
        lock.withLock {
            guard source == "openclaw", serve == requested else { return nil }
            return Permit(authority: self, serve: requested, activation: activation)
        }
    }

    func retireServe(_ retiring: Serve) {
        lock.withLock {
            guard serve == retiring else { return }
            serve = nil
            receiptActivation = nil
            stateRevision &+= 1
        }
    }

    func advanceActivation() {
        lock.withLock { advanceActivationLocked() }
    }

    @discardableResult
    func advanceActivation(ifRevision expected: UInt64) -> Bool {
        lock.withLock {
            guard stateRevision == expected else { return false }
            advanceActivationLocked()
            return true
        }
    }

    private func advanceActivationLocked() {
        activation &+= 1
        receiptActivation = nil
        stateRevision &+= 1
    }

    private func matches(_ permit: Permit) -> Bool {
        permit.authority === self && serve == permit.serve && activation == permit.activation
    }

    private func isCurrent(_ permit: Permit) -> Bool { lock.withLock { matches(permit) } }

    private func hasReceipt(for permit: Permit) -> Bool {
        lock.withLock { matches(permit) && receiptActivation == activation }
    }

    private func record(_ permit: Permit) -> Bool {
        lock.withLock {
            guard matches(permit) else { return false }
            if receiptActivation != activation {
                receiptActivation = activation
                stateRevision &+= 1
            }
            return true
        }
    }
}

/// Entry-local context, never inherited from a source/session drain. Matching
/// the exact normalized event prevents a nested ingestion from borrowing it.
enum LocalHookBuildReceiptContext {
    struct Delivery: Sendable {
        let source: String
        let event: LocalAgentEvent
        let permit: LocalHookBuildReceiptAuthority.Permit

        func admit(source: String, event: LocalAgentEvent,
                   authority: LocalHookBuildReceiptAuthority,
                   storage: OpenClawStorageAdmission.Snapshot? = nil) -> LocalHookBuildReceiptAuthority.Permit? {
            guard let storage, storage.isCurrent, storage.permitsLoadedReceipt,
                  event.openClawLoadedStorage == storage.loaded else { return nil }
            var bound = permit
            bound.storage = storage
            guard !Task.isCancelled, self.source == source, self.event == event,
                  permit.authority === authority,
                  bound.recordCurrentActivity(source: source, event: event) else { return nil }
            return bound
        }
    }

    @TaskLocal static var current: Delivery?
}
