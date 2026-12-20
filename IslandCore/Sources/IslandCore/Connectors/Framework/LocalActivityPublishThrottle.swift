import Foundation

/// Caps how often activity-only refreshes may republish one source's live
/// snapshot.
///
/// A shell loop or a quick file sweep makes Claude Code fire several tool
/// Hooks per second. Every status change still publishes immediately; only a
/// refresh that merely swaps `currentActivity` on an already-running session
/// is paced: the first one in a window publishes at once, later ones collapse
/// into a single trailing flush so the island always ends on the latest tool
/// without repainting (or writing history) for every intermediate call.
struct LocalActivityPublishThrottle: Sendable {

    /// At most four activity repaints per second per source.
    static let defaultMinimumInterval: TimeInterval = 0.25

    enum Decision: Equatable, Sendable {
        /// Publish this refresh now; nothing was published recently.
        case publishNow
        /// Hold this refresh and publish the then-current snapshot at `flushAt`.
        case schedule(flushAt: Date)
        /// A trailing flush is already scheduled and will carry this state.
        case pending
    }

    let minimumInterval: TimeInterval
    private var lastPublishAt: [String: Date] = [:]
    private var pendingFlushAt: [String: Date] = [:]

    init(minimumInterval: TimeInterval = LocalActivityPublishThrottle.defaultMinimumInterval) {
        precondition(minimumInterval > 0)
        self.minimumInterval = minimumInterval
    }

    mutating func activityRefresh(source: String, now: Date) -> Decision {
        if pendingFlushAt[source] != nil { return .pending }
        guard let last = lastPublishAt[source],
              now.timeIntervalSince(last) < minimumInterval else {
            lastPublishAt[source] = now
            return .publishNow
        }
        let flushAt = last.addingTimeInterval(minimumInterval)
        pendingFlushAt[source] = flushAt
        return .schedule(flushAt: flushAt)
    }

    /// Any immediate publication (a status change, or the trailing flush
    /// itself) restarts the window and supersedes a pending flush, because
    /// the snapshot it publishes already carries the latest activity.
    mutating func didPublish(source: String, now: Date) {
        lastPublishAt[source] = now
        pendingFlushAt.removeValue(forKey: source)
    }

    func hasPendingFlush(source: String) -> Bool {
        pendingFlushAt[source] != nil
    }

    mutating func reset(source: String) {
        lastPublishAt.removeValue(forKey: source)
        pendingFlushAt.removeValue(forKey: source)
    }
}
