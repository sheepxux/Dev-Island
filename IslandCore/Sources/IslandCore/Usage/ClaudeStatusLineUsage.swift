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

    /// The same report in the form every status line shares. Claude Code's
    /// API time is what grows with each response.
    var usageReport: StatusLineUsageReport {
        let readings = [
            ("five_hour", AgentUsageWindow.Kind.primary, ClaudeUsageAccumulator.fiveHourMinutes, fiveHour),
            ("seven_day", AgentUsageWindow.Kind.secondary, ClaudeUsageAccumulator.sevenDayMinutes, sevenDay),
        ].compactMap { series, kind, minutes, window in
            window.map {
                StatusLineUsageReading(series: series, kind: kind, minutes: minutes,
                                       usedPercent: $0.usedPercent, resetsAt: $0.resetsAt)
            }
        }
        return StatusLineUsageReport(readings: readings, sessionID: sessionID, progress: apiDurationMilliseconds)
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
/// of the account's limits. Pure and in memory. The rules are the ones every
/// status line shares, in `StatusLineUsageAccumulator`; here they are fed
/// Claude Code's two windows, and a report is live when the session's API
/// time has grown since its previous report.
struct ClaudeUsageAccumulator: Sendable {
    static let fiveHourMinutes = StatusLineUsageStore.fiveHourMinutes
    static let sevenDayMinutes = StatusLineUsageStore.sevenDayMinutes
    static let sameWindowTolerance = StatusLineUsageAccumulator.sameWindowTolerance
    static let resetSlack = StatusLineUsageAccumulator.resetSlack
    static let maximumSessions = StatusLineUsageAccumulator.maximumSessions

    private var accumulator = StatusLineUsageAccumulator(provider: .claudeCode)

    var snapshot: AgentUsageSnapshot? { accumulator.snapshot }
    var unconfirmedChanges: Int { accumulator.unconfirmedChanges }

    mutating func reset() {
        accumulator.reset()
    }

    /// Returns whether the snapshot changed.
    @discardableResult
    mutating func accept(_ report: ClaudeStatusLineReport, at now: Date) -> Bool {
        accumulator.accept(report.usageReport, at: now)
    }
}

/// The one in-memory place the local listener hands Claude Code's limits to.
/// Nothing is written to disk, and while it is off nothing is kept at all.
public final class ClaudeStatusLineUsageStore: StatusLineUsageStore, @unchecked Sendable {
    public static let shared = ClaudeStatusLineUsageStore()

    public init() {
        super.init(provider: .claudeCode, maximumPayloadBytes: ClaudeStatusLineReport.maximumBytes) { payload, _ in
            ClaudeStatusLineReport(payload: payload)?.usageReport
        }
    }
}
