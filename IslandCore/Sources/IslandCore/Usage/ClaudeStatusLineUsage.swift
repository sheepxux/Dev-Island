import Foundation

/// What Dev Island keeps from one Claude Code status line payload: the two
/// provider-authored rate-limit windows, and two values that tell a new API
/// response from a repeat of an old one.
///
/// Non-usage content fields are never modeled. The payload also names the
/// folder, the model, the session's title and its cost; none of that is
/// decoded, returned or logged.
///
/// Claude Code documents the fields at
/// https://code.claude.com/docs/en/statusline : `rate_limits.five_hour` and
/// `rate_limits.seven_day`, each with `used_percentage` (0 to 100) and
/// `resets_at` (Unix seconds). They are present only for claude.ai
/// subscribers and only after a session's first API response.
struct ClaudeStatusLineReport: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        let usedPercent: Double
        let resetsAt: Date
    }

    /// A real payload is a few kilobytes.
    static let maximumBytes = 256 * 1_024
    static let maximumSessionIDBytes = 128

    let fiveHour: Window?
    let sevenDay: Window?
    /// Which session reported, and how long it has waited on the API in all.
    /// The second changes with every API response, and only then.
    let sessionID: String?
    let apiDurationMilliseconds: Double?

    init(fiveHour: Window?, sevenDay: Window?, sessionID: String? = nil, apiDurationMilliseconds: Double? = nil) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.sessionID = sessionID
        self.apiDurationMilliseconds = apiDurationMilliseconds
    }

    /// `nil` when the bytes are not a JSON object. A payload with no limits
    /// decodes to a report with no windows.
    init?(payload: Data) {
        guard !payload.isEmpty, payload.count <= Self.maximumBytes,
              let decoded = try? JSONDecoder().decode(Payload.self, from: payload) else { return nil }
        fiveHour = decoded.rateLimits?.fiveHour?.window
        sevenDay = decoded.rateLimits?.sevenDay?.window
        sessionID = decoded.sessionID.flatMap { id in
            !id.isEmpty && id.utf8.count <= Self.maximumSessionIDBytes ? id : nil
        }
        apiDurationMilliseconds = decoded.cost?.apiDurationMilliseconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    /// Every field is read leniently: one of an unexpected type is treated as
    /// absent and does not cost the rest of the report.
    private struct Payload: Decodable {
        let sessionID: String?
        let cost: Cost?
        let rateLimits: RateLimits?

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id"
            case cost
            case rateLimits = "rate_limits"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            sessionID = (try? container.decodeIfPresent(String.self, forKey: .sessionID)) ?? nil
            cost = (try? container.decodeIfPresent(Cost.self, forKey: .cost)) ?? nil
            rateLimits = (try? container.decodeIfPresent(RateLimits.self, forKey: .rateLimits)) ?? nil
        }

        struct Cost: Decodable {
            let apiDurationMilliseconds: Double?

            enum CodingKeys: String, CodingKey {
                case apiDurationMilliseconds = "total_api_duration_ms"
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                apiDurationMilliseconds = (try? container.decodeIfPresent(
                    Double.self, forKey: .apiDurationMilliseconds)) ?? nil
            }
        }

        struct RateLimits: Decodable {
            let fiveHour: RawWindow?
            let sevenDay: RawWindow?

            enum CodingKeys: String, CodingKey {
                case fiveHour = "five_hour"
                case sevenDay = "seven_day"
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                fiveHour = (try? container.decodeIfPresent(RawWindow.self, forKey: .fiveHour)) ?? nil
                sevenDay = (try? container.decodeIfPresent(RawWindow.self, forKey: .sevenDay)) ?? nil
            }
        }

        struct RawWindow: Decodable {
            let usedPercentage: Double
            let resetsAt: Double

            enum CodingKeys: String, CodingKey {
                case usedPercentage = "used_percentage"
                case resetsAt = "resets_at"
            }

            /// Claude Code documents 0 to 100. More than 100 can only mean
            /// the limit is reached, and is kept as that.
            var window: Window? {
                guard usedPercentage.isFinite, usedPercentage >= 0,
                      resetsAt.isFinite, resetsAt > 0 else { return nil }
                return Window(usedPercent: min(usedPercentage, 100), resetsAt: Date(timeIntervalSince1970: resetsAt))
            }
        }
    }
}

/// Turns the reports of every running Claude Code session into one snapshot
/// of the account's limits. Pure and in memory.
///
/// A report carries no time of its own, and Claude Code runs the status line
/// for reasons other than a new API response: a timer the user set, a prompt
/// cache going cold, a mode change. An idle session then repeats what it
/// learned at its last response, which may be hours old. So:
///
/// - A report is **live** when the same session reported before and its API
///   time has grown since. Its numbers are the provider's latest and are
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
struct ClaudeUsageAccumulator: Sendable {
    static let fiveHourMinutes = 300
    static let sevenDayMinutes = 10_080
    /// Two reset times this close name the same window.
    static let sameWindowTolerance: TimeInterval = 60
    /// A window cannot end later than its own length from now, with slack
    /// for a clock that is a little off.
    static let resetSlack: TimeInterval = 15 * 60
    static let maximumSessions = 64

    private struct Session: Sendable {
        var apiDurationMilliseconds: Double
        var seenAt: Date
    }

    private(set) var snapshot: AgentUsageSnapshot?
    /// How many times the snapshot changed without a live report. Only ever
    /// grows, also across `reset()`, so a reader can tell "again" from "same".
    private(set) var unconfirmedChanges = 0
    private var windows: [AgentUsageWindow.Kind: AgentUsageWindow] = [:]
    private var sessions: [String: Session] = [:]

    mutating func reset() {
        snapshot = nil
        windows.removeAll()
        sessions.removeAll()
    }

    /// Returns whether the snapshot changed.
    @discardableResult
    mutating func accept(_ report: ClaudeStatusLineReport, at now: Date) -> Bool {
        guard now.timeIntervalSince1970.isFinite else { return false }
        let live = noteSession(of: report, at: now)
        var contributed = false
        var changed = false
        for (kind, minutes, reported) in [
            (AgentUsageWindow.Kind.primary, Self.fiveHourMinutes, report.fiveHour),
            (AgentUsageWindow.Kind.secondary, Self.sevenDayMinutes, report.sevenDay),
        ] {
            guard let reported,
                  let merged = Self.merge(reported, into: windows[kind], kind: kind,
                                          minutes: minutes, live: live, now: now) else { continue }
            contributed = true
            if windows[kind] != merged {
                windows[kind] = merged
                changed = true
            }
        }
        guard contributed, live || changed else { return false }
        // A window that has ended and was not reported again is over: Claude
        // Code itself stops reporting a window once its reset time passes.
        for (kind, window) in windows where window.resetsAt.map({ $0 <= now }) == true {
            windows.removeValue(forKey: kind)
        }
        let ordered = [AgentUsageWindow.Kind.primary, .secondary].compactMap { windows[$0] }
        let next = AgentUsageSnapshot(provider: .claudeCode, observedAt: now, windows: ordered)
        guard next != snapshot else { return false }
        snapshot = next
        if !live { unconfirmedChanges &+= 1 }
        return true
    }

    /// The window to hold after this report, or `nil` when the report says
    /// nothing usable about it.
    private static func merge(
        _ reported: ClaudeStatusLineReport.Window,
        into held: AgentUsageWindow?,
        kind: AgentUsageWindow.Kind,
        minutes: Int,
        live: Bool,
        now: Date
    ) -> AgentUsageWindow? {
        let latestReset = now.addingTimeInterval(TimeInterval(minutes * 60) + resetSlack)
        guard reported.resetsAt > now, reported.resetsAt <= latestReset,
              let candidate = AgentUsageWindow(kind: kind, usedPercent: reported.usedPercent,
                                               durationMinutes: minutes, resetsAt: reported.resetsAt)
        else { return nil }
        guard let held, let heldReset = held.resetsAt, heldReset > now else { return candidate }
        let distance = reported.resetsAt.timeIntervalSince(heldReset)
        if distance > sameWindowTolerance { return candidate }
        if distance < -sameWindowTolerance { return live ? candidate : nil }
        // The same window. Keep the reset time already held, so a second of
        // difference between two reports is not mistaken for a new window.
        let used = live ? reported.usedPercent : max(held.usedPercent, reported.usedPercent)
        return AgentUsageWindow(kind: kind, usedPercent: used, durationMinutes: minutes, resetsAt: heldReset)
    }

    /// Records the session's API time and says whether it grew since the
    /// session's previous report. A session seen for the first time, or one
    /// that does not say, is not known to be live; nor is a report whose API
    /// time went down, which is an older report arriving late or a session
    /// that started over.
    private mutating func noteSession(of report: ClaudeStatusLineReport, at now: Date) -> Bool {
        guard let id = report.sessionID, let duration = report.apiDurationMilliseconds else { return false }
        let previous = sessions[id]
        sessions[id] = Session(apiDurationMilliseconds: duration, seenAt: now)
        if sessions.count > Self.maximumSessions,
           let oldest = sessions.min(by: { $0.value.seenAt < $1.value.seenAt })?.key {
            sessions.removeValue(forKey: oldest)
        }
        guard let previous else { return false }
        return duration > previous.apiDurationMilliseconds
    }
}

/// The one in-memory place the local listener hands Claude Code's limits to.
/// Nothing is written to disk, and while it is off nothing is kept at all.
public final class ClaudeStatusLineUsageStore: @unchecked Sendable {
    public static let shared = ClaudeStatusLineUsageStore()

    /// The snapshot together with the count that tells whether alerts must
    /// start over from it, read in one step.
    public struct Reading: Equatable, Sendable {
        public let snapshot: AgentUsageSnapshot?
        public let unconfirmedChanges: Int
    }

    private let lock = NSLock()
    private var accumulator = ClaudeUsageAccumulator()
    private var enabled = false
    private var changeHandler: (@Sendable () -> Void)?

    public init() {}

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

    /// Takes one status line payload and returns the line to print in Claude
    /// Code when Dev Island's is the only status line: `5h 24% | 7d 41%`, or
    /// nothing. Plain ASCII, because the launcher prints only that.
    ///
    /// The line has only the windows this session itself reported, so a
    /// session that has no such limits (one on an API key, say) is not shown
    /// another session's. The numbers are the best known for those windows.
    @discardableResult
    func accept(payload: Data, now: Date = .now) -> String {
        guard let report = ClaudeStatusLineReport(payload: payload) else { return "" }
        var reported: Set<AgentUsageWindow.Kind> = []
        if report.fiveHour.map({ $0.resetsAt > now }) == true { reported.insert(.primary) }
        if report.sevenDay.map({ $0.resetsAt > now }) == true { reported.insert(.secondary) }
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
            case ClaudeUsageAccumulator.fiveHourMinutes: label = "5h"
            case ClaudeUsageAccumulator.sevenDayMinutes: label = "7d"
            default: return nil
            }
            // 99.6 is not shown as 100: the limit has not been reached.
            let percent = window.usedPercent >= 100 ? 100 : min(99, Int(window.usedPercent.rounded(.down)))
            return "\(label) \(percent)%"
        }.joined(separator: " | ")
    }
}
