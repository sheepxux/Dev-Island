import Foundation

/// Keeps clicks and key equivalents off a decision card that the user did
/// not put where it is.
///
/// A request arrives when it arrives. If the panel is open its card lays
/// itself out at once, and "Allow once" can come to rest under a pointer
/// that was on its way to something else: a click already under way then
/// approves a command nobody has read. The same happens when a card leaves
/// on its own (it expired, or was answered in the Agent) and the one behind
/// it moves up into its place.
///
/// For a short while after either, the cards concerned take no click and
/// bind no key. A person needs about a quarter of a second to see that
/// something changed, and cannot call back a movement already begun; the
/// hold is long enough for that movement to land and be ignored.
///
/// A card the user brought forward themselves, by answering the one before
/// it here, is not held: answering several requests in a row stays quick.
/// `RequestShortcutHold` is the longer guard on key equivalents after a
/// departure; this one is shorter and also covers the pointer.
struct RequestArrivalHold: Equatable {
    typealias ID = IslandAttentionItem.ID

    struct Item: Equatable {
        var id: ID
        /// When the request reached the app, where that is known. A card
        /// with no known arrival is counted from when it is first seen.
        var arrivedAt: Date?
    }

    static let seconds: TimeInterval = 0.75

    private var releases: [ID: Date] = [:]
    private var known: Set<ID> = []
    private var answeredHere: Set<ID> = []

    func isHolding(_ id: ID) -> Bool { releases[id] != nil }

    /// The next moment a card is let go, for whoever keeps the clock.
    var nextRelease: Date? { releases.values.min() }

    /// Call before sending the user's answer: the card then leaves as an
    /// answered one, and the card behind it is the user's to answer at once.
    mutating func noteAnsweredHere(_ id: ID) {
        answeredHere.insert(id)
    }

    /// The answer was refused (the request had already gone), so its
    /// departure was not the user's doing after all.
    mutating func forgetAnswer(_ id: ID) {
        answeredHere.remove(id)
    }

    /// Call whenever the cards asking for a decision change.
    mutating func observe(_ items: [Item], now: Date) {
        let current = Set(items.map(\.id))
        let departed = known.subtracting(current)
        let leftOnTheirOwn = departed.subtracting(answeredHere)
        answeredHere.subtract(departed)
        for id in departed { releases[id] = nil }

        if !leftOnTheirOwn.isEmpty {
            // Everything that is left has moved, or may have.
            let release = now.addingTimeInterval(Self.seconds)
            for id in current { hold(id, until: release) }
        }
        for item in items where !known.contains(item.id) {
            // A clock that runs ahead must not stretch the hold.
            let arrived = min(item.arrivedAt ?? now, now)
            let release = arrived.addingTimeInterval(Self.seconds)
            if release > now { hold(item.id, until: release) }
        }
        known = current
    }

    /// Let go of every card whose time has come.
    mutating func release(upTo now: Date) {
        releases = releases.filter { $0.value > now }
    }

    private mutating func hold(_ id: ID, until release: Date) {
        releases[id] = max(releases[id] ?? .distantPast, release)
    }
}
