import Foundation

/// Keeps the panel's key equivalents off the request cards after a request
/// leaves without having been answered here.
///
/// The oldest request owns Command-Return, Command-D and the rest, and the
/// next one takes them over the moment the oldest is gone. That is what makes
/// answering several requests in a row quick, and it is safe while the user
/// is the one removing them. It is not safe when a request removes itself (it
/// expired, or was answered in the Agent): a key already on its way then
/// lands on a request the user has not read. Worst is a request that was
/// being answered in a text editor, where Command-Return meant "send what I
/// wrote" and would now mean "allow" on whatever card came next.
struct RequestShortcutHold: Equatable {
    enum Release: Equatable {
        /// Long enough for a key already in flight to arrive and be ignored.
        case afterGrace(token: UUID)
        /// The request that left was being written to. The user may finish
        /// the sentence before pressing Command-Return, so no delay is long
        /// enough: only a click on the notice that says so, an answer given
        /// in the panel, or closing and reopening it shows that they have
        /// seen what is there now. Any other click does not: it may land
        /// where the vanished editor was.
        case onInteraction
    }

    static let graceSeconds: TimeInterval = 2

    private(set) var release: Release?
    private var answeredHere: Set<UUID> = []

    var isActive: Bool { release != nil }

    var graceToken: UUID? {
        if case .afterGrace(let token) = release { return token }
        return nil
    }

    /// The card says why its shortcuts are missing only in the case the user
    /// could not have predicted.
    var explainsItself: Bool { release == .onInteraction }

    /// Call before sending the user's answer; the request then leaves the
    /// queue as an answered one.
    mutating func noteAnsweredHere(_ id: UUID) {
        answeredHere.insert(id)
    }

    /// The answer was refused (the request had already gone), so its
    /// departure was not the user's doing after all.
    mutating func forgetAnswer(_ id: UUID) {
        answeredHere.remove(id)
    }

    /// `wasBeingWrittenTo` is asked about requests that have just left, so
    /// call this before their drafts are discarded.
    mutating func observe(previous: [UUID], current: [UUID],
                          wasBeingWrittenTo: (UUID) -> Bool, token: UUID = UUID()) {
        let remaining = Set(current)
        let departed = previous.filter { !remaining.contains($0) }
        let unanswered = departed.filter { !answeredHere.contains($0) }
        answeredHere.subtract(departed)
        guard !unanswered.isEmpty else { return }
        if unanswered.contains(where: wasBeingWrittenTo) {
            release = .onInteraction
        } else if release != .onInteraction {
            release = .afterGrace(token: token)
        }
    }

    mutating func endGrace(_ token: UUID) {
        if release == .afterGrace(token: token) { release = nil }
    }

    /// A click on the notice row, an answer given in the panel, or the
    /// panel being closed and opened again.
    mutating func endOnInteraction() {
        release = nil
    }
}
