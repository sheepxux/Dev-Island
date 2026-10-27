import Foundation

/// Process-local admission for synchronous Hook decisions. A ticket is captured
/// before reading an HTTP body and survives every queue/actor hop; JSON never
/// supplies it. The lock lets the listener capture without awaiting MainActor.
final class LocalHookActionAdmission: @unchecked Sendable {
    struct Ticket: Hashable, Sendable {
        fileprivate let epoch: UUID
    }

    private let lock = NSLock()
    private var epoch = UUID()
    private var open = true
    #if DEBUG
    private var issuedTicketCount = 0

    var issuedTicketCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return issuedTicketCount
    }
    #endif

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return open
    }

    func capture() -> Ticket? {
        lock.lock()
        defer { lock.unlock() }
        guard open else { return nil }
        #if DEBUG
        issuedTicketCount &+= 1
        #endif
        return Ticket(epoch: epoch)
    }

    func permits(_ ticket: Ticket?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return open && ticket?.epoch == epoch
    }

    func withdraw() {
        lock.lock()
        defer { lock.unlock() }
        open = false
        epoch = UUID()
    }

    /// Listener replacement/stop invalidates its old actor hops without
    /// reopening a power scope that TaskStore has already suspended.
    func revokeTickets() {
        lock.lock()
        defer { lock.unlock() }
        epoch = UUID()
    }

    func resume() {
        lock.lock()
        defer { lock.unlock() }
        guard !open else { return }
        epoch = UUID()
        open = true
    }
}
