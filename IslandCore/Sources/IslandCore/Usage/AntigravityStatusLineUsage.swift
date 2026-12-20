import Foundation

/// What Dev Island keeps from one Antigravity CLI status line payload: the
/// provider-authored quota buckets, and two values that tell a new model
/// response from a repeat of an old one.
///
/// Non-usage content fields are never modeled. The payload also names the
/// working folder, the conversation's title, the path of its transcript, the
/// model, the plan and the email address of the signed-in account; none of
/// that is decoded, returned or logged.
///
/// Google documents the fields at
/// https://antigravity.google/docs/cli/statusline (read 2026-12-06): `quota`
/// "maps quota bucket IDs to their status: `remaining_fraction` or
/// `remaining_amount`, `reset_time`, `reset_in_seconds`, and `disabled`".
/// The one bucket ID the page shows is `gemini-weekly`. The page for
/// `/usage` says each group of models (Gemini; Claude and GPT) shares a
/// weekly limit and a five-hour limit. The other bucket IDs are not
/// published, and no real payload was seen when this was written.
struct AntigravityStatusLineReport: Equatable, Sendable {
    struct Bucket: Equatable, Sendable {
        /// The bucket's ID. It tells buckets apart and says whether one is
        /// weekly; it is never shown, stored or logged.
        let id: String
        /// What is left of the bucket, 0 to 1.
        let remainingFraction: Double
        let resetsAt: Date
    }

    /// A real payload is a few kilobytes.
    static let maximumBytes = 256 * 1_024
    static let maximumSessionIDBytes = 128
    static let maximumBucketIDBytes = 64
    static let maximumBuckets = 16

    /// In the order of their IDs, so two equal payloads are equal reports.
    let buckets: [Bucket]
    /// Which conversation reported, and how many tokens it has used in all.
    /// The second grows with every model response.
    let sessionID: String?
    let tokenTotal: Double?

    init(buckets: [Bucket], sessionID: String? = nil, tokenTotal: Double? = nil) {
        self.buckets = buckets.sorted { $0.id < $1.id }
        self.sessionID = sessionID
        self.tokenTotal = tokenTotal
    }

    /// `nil` when the bytes are not a JSON object. A payload with no quota
    /// decodes to a report with no buckets.
    ///
    /// `now` is used only for a bucket that gives the seconds to its reset
    /// and not the time of it.
    init?(payload: Data, now: Date) {
        guard !payload.isEmpty, payload.count <= Self.maximumBytes,
              let decoded = try? JSONDecoder().decode(Payload.self, from: payload) else { return nil }
        let usable = (decoded.quota?.buckets ?? []).compactMap { $0.bucket(now: now) }
        buckets = Array(usable.sorted { $0.id < $1.id }.prefix(Self.maximumBuckets))
        sessionID = [decoded.sessionID, decoded.conversationID].compactMap { $0 }.first { id in
            !id.isEmpty && id.utf8.count <= Self.maximumSessionIDBytes
        }
        tokenTotal = decoded.contextWindow?.tokenTotal
    }

    /// The same report in the form every status line shares.
    ///
    /// Which window a bucket is has to be worked out, because only one ID is
    /// published:
    /// - A bucket whose ID has "week" in it is the weekly limit, as
    ///   `gemini-weekly` is.
    /// - Any other bucket is taken for the five-hour limit only while its
    ///   reset is no more than five hours away, which a five-hour window's
    ///   always is. One that resets later is something Dev Island does not
    ///   know, and is left out rather than guessed at.
    func usageReport(at now: Date) -> StatusLineUsageReport {
        let fiveHours = TimeInterval(StatusLineUsageStore.fiveHourMinutes * 60)
        let latestFiveHourReset = now.addingTimeInterval(fiveHours + StatusLineUsageAccumulator.resetSlack)
        let readings = buckets.compactMap { bucket -> StatusLineUsageReading? in
            // To a millionth of a percent: what is left is a binary
            // fraction, and 1 - 0.9 comes out a hair under 0.1, which would
            // be shown as 9% used.
            let used = ((1 - bucket.remainingFraction) * 100_000_000).rounded() / 1_000_000
            if bucket.id.lowercased().contains("week") {
                return StatusLineUsageReading(series: bucket.id, kind: .secondary,
                                              minutes: StatusLineUsageStore.sevenDayMinutes,
                                              usedPercent: used, resetsAt: bucket.resetsAt)
            }
            guard bucket.resetsAt <= latestFiveHourReset else { return nil }
            return StatusLineUsageReading(series: bucket.id, kind: .primary,
                                          minutes: StatusLineUsageStore.fiveHourMinutes,
                                          usedPercent: used, resetsAt: bucket.resetsAt)
        }
        return StatusLineUsageReport(readings: readings, sessionID: sessionID, progress: tokenTotal)
    }

    /// Every field is read leniently: one of an unexpected type is treated as
    /// absent and does not cost the rest of the report.
    private struct Payload: Decodable {
        let sessionID: String?
        let conversationID: String?
        let contextWindow: ContextWindow?
        let quota: Quota?

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id"
            case conversationID = "conversation_id"
            case contextWindow = "context_window"
            case quota
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            sessionID = (try? container.decodeIfPresent(String.self, forKey: .sessionID)) ?? nil
            conversationID = (try? container.decodeIfPresent(String.self, forKey: .conversationID)) ?? nil
            contextWindow = (try? container.decodeIfPresent(ContextWindow.self, forKey: .contextWindow)) ?? nil
            quota = (try? container.decodeIfPresent(Quota.self, forKey: .quota)) ?? nil
        }

        struct ContextWindow: Decodable {
            let tokenTotal: Double?

            enum CodingKeys: String, CodingKey {
                case input = "total_input_tokens"
                case output = "total_output_tokens"
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let counts = [CodingKeys.input, .output].compactMap { key in
                    ((try? container.decodeIfPresent(Double.self, forKey: key)) ?? nil)
                        .flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                }
                tokenTotal = counts.isEmpty ? nil : counts.reduce(0, +)
            }
        }

        struct Quota: Decodable {
            let buckets: [RawBucket]

            private struct BucketID: CodingKey {
                let stringValue: String
                var intValue: Int? { nil }
                init?(stringValue: String) { self.stringValue = stringValue }
                init?(intValue: Int) { nil }
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: BucketID.self)
                buckets = container.allKeys.compactMap { key in
                    guard var bucket = try? container.decode(RawBucket.self, forKey: key) else { return nil }
                    bucket.id = key.stringValue
                    return bucket
                }
            }
        }

        struct RawBucket: Decodable {
            var id = ""
            let remainingFraction: Double?
            let resetTime: String?
            let resetInSeconds: Double?
            let disabled: Bool

            enum CodingKeys: String, CodingKey {
                case remainingFraction = "remaining_fraction"
                case resetTime = "reset_time"
                case resetInSeconds = "reset_in_seconds"
                case disabled
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                remainingFraction = (try? container.decodeIfPresent(Double.self, forKey: .remainingFraction)) ?? nil
                resetTime = (try? container.decodeIfPresent(String.self, forKey: .resetTime)) ?? nil
                resetInSeconds = (try? container.decodeIfPresent(Double.self, forKey: .resetInSeconds)) ?? nil
                disabled = ((try? container.decodeIfPresent(Bool.self, forKey: .disabled)) ?? nil) ?? false
            }

            /// `nil` for a bucket that is switched off, that gives an amount
            /// and not a share (an amount alone is not a percentage), or
            /// that does not say when it resets. Less than nothing left is
            /// nothing left; more than all of it is all of it.
            func bucket(now: Date) -> Bucket? {
                guard !disabled,
                      !id.isEmpty, id.utf8.count <= AntigravityStatusLineReport.maximumBucketIDBytes,
                      !id.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
                      let remainingFraction, remainingFraction.isFinite,
                      let resetsAt = resetDate(now: now) else { return nil }
                return Bucket(id: id, remainingFraction: min(max(remainingFraction, 0), 1), resetsAt: resetsAt)
            }

            private func resetDate(now: Date) -> Date? {
                if let resetTime, resetTime.utf8.count <= 64 {
                    if let date = try? Date.ISO8601FormatStyle().parse(resetTime) { return date }
                    if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(resetTime) {
                        return date
                    }
                }
                guard let resetInSeconds, resetInSeconds.isFinite, resetInSeconds > 0,
                      resetInSeconds <= 366 * 24 * 3_600, now.timeIntervalSince1970.isFinite else { return nil }
                return now.addingTimeInterval(resetInSeconds)
            }
        }
    }
}

/// The one in-memory place the local listener hands Antigravity's limits to.
/// Nothing is written to disk, and while it is off nothing is kept at all.
public final class AntigravityStatusLineUsageStore: StatusLineUsageStore, @unchecked Sendable {
    public static let shared = AntigravityStatusLineUsageStore()

    public init() {
        super.init(provider: .antigravity,
                   maximumPayloadBytes: AntigravityStatusLineReport.maximumBytes) { payload, now in
            AntigravityStatusLineReport(payload: payload, now: now)?.usageReport(at: now)
        }
    }
}
