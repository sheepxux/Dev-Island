import Foundation

/// How fast the Agent wrote this turn's replies, in output tokens per second,
/// measured from its own session log: the output tokens each reply reports,
/// over the time from what started the reply (the turn's start or a tool's
/// result) to the reply's last item. The wait for the first token counts, as
/// it does for the person watching. Shown on the session row; never stored
/// or sent anywhere.
public struct AgentOutputSpeed: Hashable, Sendable {
    /// Less writing time than this says nothing reliable.
    public static let minimumSeconds: TimeInterval = 1
    static let maximumShownRate = 9_999.0

    public let outputTokens: Int
    public let seconds: TimeInterval

    public init?(outputTokens: Int, seconds: TimeInterval) {
        guard outputTokens > 0, seconds.isFinite, seconds >= Self.minimumSeconds else { return nil }
        self.outputTokens = outputTokens
        self.seconds = seconds
    }

    public var tokensPerSecond: Double { Double(outputTokens) / seconds }

    /// "42", or "7.4" below ten, in ASCII digits whatever the locale.
    public var displayNumber: String {
        let rate = min(tokensPerSecond, Self.maximumShownRate)
        if rate < 9.95 {
            let tenths = Int((rate * 10).rounded())
            return "\(tenths / 10).\(tenths % 10)"
        }
        return String(Int(rate.rounded()))
    }
}

/// Times each reply of the current turn against the output tokens Codex
/// reports for it. Codex writes a usage record after every reply: newer
/// versions a `token_usage_record` right after the reply's last item, older
/// ones only a `token_count` event, sometimes not until the tool the reply
/// called has finished. A reply is matched to the first usage that follows
/// it, so the late one still finds it, and a usage with nothing to match
/// (a repeat, or one already matched) is ignored.
struct AgentOutputSpeedMeter: Equatable, Sendable {
    /// A longer reply is the Mac asleep or a log replayed, not writing.
    static let maximumReplySeconds: TimeInterval = 15 * 60
    static let maximumReplyTokens = 1_000_000

    private struct Reply: Equatable, Sendable {
        /// Nil when the reader came in after what started the reply.
        let start: Date?
        var end: Date
    }

    private var inputAt: Date?
    private var writing: Reply?
    private var written: Reply?
    private var tokens = 0
    private var seconds: TimeInterval = 0

    var speed: AgentOutputSpeed? { AgentOutputSpeed(outputTokens: tokens, seconds: seconds) }

    /// A new turn, or a gap in what was read: nothing measured so far counts.
    mutating func reset() { self = Self() }

    /// Something the model will read next: the turn's start, a message or a
    /// tool's result. A reply being written is now finished.
    mutating func input(at date: Date) {
        if let writing {
            written = writing
            self.writing = nil
        }
        inputAt = date
    }

    /// One item of the reply being written.
    mutating func output(at date: Date) {
        if var reply = writing {
            reply.end = max(reply.end, date)
            writing = reply
        } else {
            // A reply no usage ever came for is not timed.
            written = nil
            writing = Reply(start: inputAt, end: date)
        }
    }

    /// The output tokens Codex reports for the reply just written.
    mutating func usage(outputTokens: Int, at date: Date) {
        guard let reply = writing ?? written else { return }
        writing = nil
        written = nil
        // The next reply, if no tool runs first, starts now.
        inputAt = date
        guard let start = reply.start,
              outputTokens > 0, outputTokens <= Self.maximumReplyTokens else { return }
        let duration = reply.end.timeIntervalSince(start)
        guard duration > 0, duration <= Self.maximumReplySeconds else { return }
        tokens += outputTokens
        seconds += duration
    }
}
