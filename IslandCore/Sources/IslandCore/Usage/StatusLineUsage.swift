import Foundation

/// One provider-authored window as one status line payload reported it,
/// before it is merged with what is already known.
struct StatusLineUsageReading: Equatable, Sendable {
    /// Which run of windows this one belongs to: Claude Code's field name,
    /// or Antigravity's quota bucket. It only tells one run from another and
    /// never leaves the accumulator: the snapshot has numbers and times.
    let series: String
    let kind: AgentUsageWindow.Kind
    let minutes: Int
    let usedPercent: Double
    let resetsAt: Date
}

/// What one status line payload says about usage, with the two values that
/// tell a new model response from a repeat of an old one.
struct StatusLineUsageReport: Equatable, Sendable {
    var readings: [StatusLineUsageReading]
    /// Which session reported, and a number of its own that grows with
    /// every model response and only then.
    var sessionID: String?
    var progress: Double?
}

/// Turns the reports of every running session of one tool into one snapshot
/// of the account's limits. Pure and in memory.
///
/// A report carries no time of its own, and a tool runs its status line for
/// reasons other than a new model response: a timer the user set, a prompt
/// cache going cold, a mode change. An idle session then repeats what it
/// learned at its last response, which may be hours old. So:
///
/// - A report is **live** when the same session reported before and its
///   progress has grown since. Its numbers are the provider's latest and are
///   taken as they are.
/// - Any other report can only add to what is known: it may raise a window's
///   use or bring a later window, never lower one.
/// - The snapshot's time moves only when a report was live or changed a
///   number, so repeats cannot make old numbers look current.
/// - A change that did not come from a live report is counted in
///   `unconfirmedChanges`. It may be old news, such as a session that was
///   already running when listening began, so nothing may be announced from
///   it: alerts start over from the snapshot it leaves.
///
/// Liveness rests on the session's previous report having arrived. If that
/// one was lost, a later repeat looks live and its older numbers stand until
/// any session's next response.
///
/// A tool may report several runs of windows of the same length (Antigravity
/// has one pair for each group of models). Each is merged on its own, and
/// the snapshot shows, for each length, the one with the most used: the
/// limit that is reached first.
struct StatusLineUsageAccumulator: Sendable {
    /// Two reset times this close name the same window.
    static let sameWindowTolerance: TimeInterval = 60
    /// A window cannot end later than its own length from now, with slack
    /// for a clock that is a little off.
    static let resetSlack: TimeInterval = 15 * 60
    static let maximumSessions = 64
    /// A real payload has two to four.
    static let maximumSeries = 16

    private struct Session: Sendable {
        var progress: Double
        var seenAt: Date
    }

    let provider: AgentUsageSnapshot.Provider
    private(set) var snapshot: AgentUsageSnapshot?
    /// How many times the snapshot changed without a live report. Only ever
    /// grows, also across `reset()`, so a reader can tell "again" from "same".
    private(set) var unconfirmedChanges = 0
    private var held: [String: AgentUsageWindow] = [:]
    private var sessions: [String: Session] = [:]

    init(provider: AgentUsageSnapshot.Provider) {
        self.provider = provider
    }

    mutating func reset() {
        snapshot = nil
        held.removeAll()
        sessions.removeAll()
    }

    /// Returns whether the snapshot changed.
    @discardableResult
    mutating func accept(_ report: StatusLineUsageReport, at now: Date) -> Bool {
        guard now.timeIntervalSince1970.isFinite else { return false }
        let live = noteSession(of: report, at: now)
        var contributed = false
        var changed = false
        for reading in report.readings {
            guard held[reading.series] != nil || held.count < Self.maximumSeries,
                  let merged = Self.merge(reading, into: held[reading.series], live: live, now: now)
            else { continue }
            contributed = true
            if held[reading.series] != merged {
                held[reading.series] = merged
                changed = true
            }
        }
        guard contributed, live || changed else { return false }
        // A window that has ended and was not reported again is over: the
        // tool itself stops reporting a window once its reset time passes.
        for (series, window) in held where window.resetsAt.map({ $0 <= now }) == true {
            held.removeValue(forKey: series)
        }
        let ordered = [AgentUsageWindow.Kind.primary, .secondary].compactMap(tightest)
        let next = AgentUsageSnapshot(provider: provider, observedAt: now, windows: ordered)
        guard next != snapshot else { return false }
        snapshot = next
        if !live { unconfirmedChanges &+= 1 }
        return true
    }

    /// Of the held windows of one kind, the one with the most used. Two as
    /// full as each other are told apart by reset time and then by series,
    /// so the answer does not depend on the order a dictionary lists them.
    private func tightest(_ kind: AgentUsageWindow.Kind) -> AgentUsageWindow? {
        held.filter { $0.value.kind == kind }.min { left, right in
            if left.value.usedPercent != right.value.usedPercent {
                return left.value.usedPercent > right.value.usedPercent
            }
            let leftReset = left.value.resetsAt ?? .distantFuture
            let rightReset = right.value.resetsAt ?? .distantFuture
            if leftReset != rightReset { return leftReset < rightReset }
            return left.key < right.key
        }?.value
    }

    /// The window to hold after this reading, or `nil` when the reading says
    /// nothing usable.
    private static func merge(
        _ reported: StatusLineUsageReading,
        into held: AgentUsageWindow?,
        live: Bool,
        now: Date
    ) -> AgentUsageWindow? {
        let latestReset = now.addingTimeInterval(TimeInterval(reported.minutes * 60) + resetSlack)
        guard reported.resetsAt > now, reported.resetsAt <= latestReset,
              let candidate = AgentUsageWindow(kind: reported.kind, usedPercent: reported.usedPercent,
                                               durationMinutes: reported.minutes, resetsAt: reported.resetsAt)
        else { return nil }
        guard let held, held.kind == reported.kind, held.durationMinutes == reported.minutes,
              let heldReset = held.resetsAt, heldReset > now else { return candidate }
        let distance = reported.resetsAt.timeIntervalSince(heldReset)
        if distance > sameWindowTolerance { return candidate }
        if distance < -sameWindowTolerance { return live ? candidate : nil }
        // The same window. Keep the reset time already held, so a second of
        // difference between two reports is not mistaken for a new window.
        let used = live ? reported.usedPercent : max(held.usedPercent, reported.usedPercent)
        return AgentUsageWindow(kind: reported.kind, usedPercent: used,
                                durationMinutes: reported.minutes, resetsAt: heldReset)
    }

    /// Records the session's progress and says whether it grew since the
    /// session's previous report. A session seen for the first time, or one
    /// that does not say, is not known to be live; nor is a report whose
    /// progress went down, which is an older report arriving late or a
    /// session that started over.
    private mutating func noteSession(of report: StatusLineUsageReport, at now: Date) -> Bool {
        guard let id = report.sessionID, let progress = report.progress else { return false }
        let previous = sessions[id]
        sessions[id] = Session(progress: progress, seenAt: now)
        if sessions.count > Self.maximumSessions,
           let oldest = sessions.min(by: { $0.value.seenAt < $1.value.seenAt })?.key {
            sessions.removeValue(forKey: oldest)
        }
        guard let previous else { return false }
        return progress > previous.progress
    }
}

/// The one in-memory place the local listener hands a tool's limits to.
/// Nothing is written to disk, and while it is off nothing is kept at all.
///
/// Each tool has its own store, with its own switch: turning one on never
/// starts listening to another.
public class StatusLineUsageStore: @unchecked Sendable {
    /// The snapshot together with the count that tells whether alerts must
    /// start over from it, read in one step.
    public struct Reading: Equatable, Sendable {
        public let snapshot: AgentUsageSnapshot?
        public let unconfirmedChanges: Int
    }

    static let fiveHourMinutes = 300
    static let sevenDayMinutes = 10_080

    /// The largest payload this store's route takes.
    let maximumPayloadBytes: Int
    private let parse: @Sendable (Data, Date) -> StatusLineUsageReport?
    private let lock = NSLock()
    private var accumulator: StatusLineUsageAccumulator
    private var enabled = false
    private var changeHandler: (@Sendable () -> Void)?

    init(
        provider: AgentUsageSnapshot.Provider,
        maximumPayloadBytes: Int,
        parse: @escaping @Sendable (Data, Date) -> StatusLineUsageReport?
    ) {
        self.maximumPayloadBytes = maximumPayloadBytes
        self.parse = parse
        accumulator = StatusLineUsageAccumulator(provider: provider)
    }

    public var snapshot: AgentUsageSnapshot? {
        lock.withLock { accumulator.snapshot }
    }

    public var reading: Reading {
        lock.withLock {
            Reading(snapshot: accumulator.snapshot, unconfirmedChanges: accumulator.unconfirmedChanges)
        }
    }

    public var isEnabled: Bool {
        lock.withLock { enabled }
    }

    /// Turning it off forgets everything held.
    public func setEnabled(_ enabled: Bool) {
        let handler: (@Sendable () -> Void)? = lock.withLock {
            guard self.enabled != enabled else { return nil }
            self.enabled = enabled
            if !enabled { accumulator.reset() }
            return changeHandler
        }
        handler?()
    }

    /// Called, on no particular thread, whenever the snapshot changes.
    public func setChangeHandler(_ handler: (@Sendable () -> Void)?) {
        lock.withLock { changeHandler = handler }
    }

    /// Takes one status line payload and returns the line to print in the
    /// tool when Dev Island's is the only status line: `5h 24% | 7d 41%`, or
    /// nothing. Plain ASCII, because the launcher prints only that.
    ///
    /// The line has only the windows this session itself reported, so a
    /// session that has no such limits (one on an API key, say) is not shown
    /// another session's. The numbers are the best known for those windows.
    @discardableResult
    func accept(payload: Data, now: Date = .now) -> String {
        guard let report = parse(payload, now) else { return "" }
        let reported = Set(report.readings.filter { $0.resetsAt > now }.map(\.kind))
        let (text, handler): (String, (@Sendable () -> Void)?) = lock.withLock {
            guard enabled else { return ("", nil) }
            let changed = accumulator.accept(report, at: now)
            return (Self.statusLineText(for: accumulator.snapshot, showing: reported, at: now),
                    changed ? changeHandler : nil)
        }
        handler?()
        return text
    }

    static func statusLineText(
        for snapshot: AgentUsageSnapshot?,
        showing kinds: Set<AgentUsageWindow.Kind>,
        at now: Date
    ) -> String {
        guard let snapshot else { return "" }
        return snapshot.windows.compactMap { window -> String? in
            guard kinds.contains(window.kind), let reset = window.resetsAt, reset > now else { return nil }
            let label: String
            switch window.durationMinutes {
            case fiveHourMinutes: label = "5h"
            case sevenDayMinutes: label = "7d"
            default: return nil
            }
            // 99.6 is not shown as 100: the limit has not been reached.
            let percent = window.usedPercent >= 100 ? 100 : min(99, Int(window.usedPercent.rounded(.down)))
            return "\(label) \(percent)%"
        }.joined(separator: " | ")
    }
}
