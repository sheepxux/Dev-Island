import Foundation
import XCTest
@testable import IslandCore

final class AgentUsageReaderTests: XCTestCase {
    func testReadsLatestProviderAuthoredWindowsWithoutReturningContent() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        try fixture.write(
            name: "rollout-current.jsonl",
            lines: [
                #"{"timestamp":"2026-08-26T06:30:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":999}},"rate_limits":{"primary":{"used_percent":42.5,"window_minutes":300,"resets_at":1787745937},"secondary":{"used_percent":11,"window_minutes":10080,"resets_at":1788332737}}}}"#,
                #"{"type":"event_msg","payload":{"type":"user_message","message":"private token_count text must not become usage"}}"#,
            ],
            modifiedAt: Date(timeIntervalSince1970: 2_000)
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(
            codexDirectory: fixture.root
        ).latestSnapshot())

        XCTAssertEqual(snapshot.provider, .codex)
        XCTAssertEqual(snapshot.observedAt, ISO8601DateFormatter().date(from: "2026-08-26T06:30:00Z"))
        XCTAssertEqual(snapshot.windows.map(\.kind), [.primary, .secondary])
        XCTAssertEqual(snapshot.windows[0].usedPercent, 42.5)
        XCTAssertEqual(snapshot.windows[0].durationMinutes, 300)
        XCTAssertEqual(snapshot.windows[1].usedPercent, 11)
        XCTAssertEqual(snapshot.windows[1].durationMinutes, 10_080)
    }

    func testMalformedNewestRecordFallsBackWithoutInventingLimits() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        try fixture.write(
            name: "rollout-valid.jsonl",
            lines: [usageLine(primary: 25, secondary: 50)],
            modifiedAt: Date(timeIntervalSince1970: 1_000)
        )
        try fixture.write(
            name: "rollout-invalid.jsonl",
            lines: [usageLine(primary: 101, secondary: -1)],
            modifiedAt: Date(timeIntervalSince1970: 2_000)
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(
            codexDirectory: fixture.root
        ).latestSnapshot())

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [25, 50])
    }

    func testNewerFileModificationCannotReplaceNewerProviderEvent() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        try fixture.write(
            name: "rollout-fresh-limits.jsonl",
            lines: [usageLine(primary: 20, secondary: 30, timestamp: "2026-08-26T06:32:00Z")],
            modifiedAt: Date(timeIntervalSince1970: 1_000)
        )
        try fixture.write(
            name: "rollout-new-text-old-limits.jsonl",
            lines: [
                usageLine(primary: 80, secondary: 90, timestamp: "2026-08-26T06:30:00Z"),
                #"{"type":"event_msg","payload":{"type":"agent_message","message":"New unrelated activity"}}"#,
            ],
            modifiedAt: Date(timeIntervalSince1970: 2_000)
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(codexDirectory: fixture.root).latestSnapshot())

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [20, 30])
        XCTAssertEqual(snapshot.observedAt, ISO8601DateFormatter().date(from: "2026-08-26T06:32:00Z"))
    }

    func testOutOfOrderEventsInOneTailSelectNewestProviderTime() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        try fixture.write(
            name: "rollout-out-of-order.jsonl",
            lines: [
                usageLine(primary: 12, secondary: 23, timestamp: "2026-08-26T06:32:00Z"),
                usageLine(primary: 91, secondary: 92, timestamp: "2026-08-26T06:30:00Z"),
            ],
            modifiedAt: Date(timeIntervalSince1970: 2_000)
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(codexDirectory: fixture.root).latestSnapshot())

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [12, 23])
        XCTAssertEqual(snapshot.observedAt, ISO8601DateFormatter().date(from: "2026-08-26T06:32:00Z"))
    }

    func testFractionalProviderTimeIsPreservedAndComparedWithWholeSeconds() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        try fixture.write(
            name: "rollout-fractional.jsonl",
            lines: [usageLine(primary: 14, secondary: 28, timestamp: "2026-08-26T06:30:00.125Z")],
            modifiedAt: Date(timeIntervalSince1970: 1_000)
        )
        try fixture.write(
            name: "rollout-whole.jsonl",
            lines: [usageLine(primary: 70, secondary: 80, timestamp: "2026-08-26T06:30:00Z")],
            modifiedAt: Date(timeIntervalSince1970: 2_000)
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(codexDirectory: fixture.root).latestSnapshot())
        let wholeSecond = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-08-26T06:30:00Z"))

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [14, 28])
        XCTAssertEqual(snapshot.observedAt.timeIntervalSince(wholeSecond), 0.125, accuracy: 0.000_001)
    }

    func testMissingOrMalformedProviderTimeNeverUsesFileModificationTime() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }
        let missing = usageLine(primary: 12, secondary: 24, timestamp: nil)
        let null = missing.replacingOccurrences(of: #"{"type""#, with: #"{"timestamp":null,"type""#)
        let invalid = usageLine(primary: 12, secondary: 24, timestamp: "not-a-date")

        try fixture.write(
            name: "rollout-untrusted-times.jsonl",
            lines: [missing, null, invalid],
            modifiedAt: .now
        )

        XCTAssertNil(try CodexLocalUsageReader(codexDirectory: fixture.root).latestSnapshot())
    }

    func testInvalidTimestampRecordDoesNotHideValidOlderRecord() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        try fixture.write(
            name: "rollout-invalid-latest-time.jsonl",
            lines: [
                usageLine(primary: 15, secondary: 25),
                usageLine(primary: 95, secondary: 99, timestamp: "not-a-date"),
            ],
            modifiedAt: .now
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(codexDirectory: fixture.root).latestSnapshot())

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [15, 25])
        XCTAssertEqual(snapshot.observedAt, ISO8601DateFormatter().date(from: "2026-08-26T06:30:00Z"))
    }

    func testFutureSnapshotAndInvalidClockAreNeverFresh() throws {
        let window = try XCTUnwrap(AgentUsageWindow(kind: .primary, usedPercent: 10,
                                                   durationMinutes: 300, resetsAt: nil))
        let observedAt = Date(timeIntervalSince1970: 10_000)
        let snapshot = try XCTUnwrap(AgentUsageSnapshot(provider: .codex, observedAt: observedAt,
                                                       windows: [window]))

        XCTAssertTrue(snapshot.isStale(at: observedAt.addingTimeInterval(-1)))
        for invalid in [TimeInterval.infinity, -TimeInterval.infinity, TimeInterval.nan] {
            XCTAssertTrue(snapshot.isStale(at: Date(timeIntervalSince1970: invalid)))
        }
        XCTAssertFalse(snapshot.isStale(at: observedAt, maximumAge: 0))
        XCTAssertFalse(snapshot.isStale(at: observedAt.addingTimeInterval(900), maximumAge: 900))
        XCTAssertTrue(snapshot.isStale(at: observedAt.addingTimeInterval(901), maximumAge: 900))
    }

    func testReaderUsesBoundedSuffixAndSnapshotStalenessIsExplicit() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }

        let largeNonUsageRecord = #"{"type":"event_msg","payload":{"type":"user_message","message":""#
            + String(repeating: "x", count: 12_000)
            + #""}}"#
        try fixture.write(
            name: "rollout-bounded.jsonl",
            lines: [largeNonUsageRecord, usageLine(primary: 4, secondary: 8)],
            modifiedAt: Date(timeIntervalSince1970: 3_000)
        )

        let snapshot = try XCTUnwrap(CodexLocalUsageReader(
            codexDirectory: fixture.root,
            maximumTailBytes: 4 * 1_024
        ).latestSnapshot())

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [4, 8])
        XCTAssertFalse(snapshot.isStale(
            at: snapshot.observedAt.addingTimeInterval(899),
            maximumAge: 900
        ))
        XCTAssertTrue(snapshot.isStale(
            at: snapshot.observedAt.addingTimeInterval(901),
            maximumAge: 900
        ))
    }

    func testMissingLocalActivityReturnsNil() throws {
        let fixture = try UsageFixture(createSessions: false)
        defer { fixture.remove() }

        XCTAssertNil(try CodexLocalUsageReader(
            codexDirectory: fixture.root
        ).latestSnapshot())
    }

    func testConcurrentGrowthCannotEscapeMeasuredTailBoundary() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }
        let url = try fixture.write(
            name: "rollout-growing.jsonl",
            lines: [usageLine(primary: 12, secondary: 24)],
            modifiedAt: Date(timeIntervalSince1970: 4_000)
        )
        let appended = Data((
            #"{"type":"event_msg","payload":{"type":"user_message","message":""#
                + String(repeating: "x", count: 2 * 1_024 * 1_024)
                + #""}}"#
                + "\n"
                + usageLine(primary: 99, secondary: 98)
                + "\n"
        ).utf8)
        let reader = CodexLocalUsageReader(
            codexDirectory: fixture.root,
            maximumTailBytes: 4 * 1_024,
            maximumCandidateFiles: 24,
            maximumEnumeratedEntries: 8 * 1_024,
            beforeBoundedRead: { candidate in
                guard let handle = try? FileHandle(forWritingTo: candidate) else { return }
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: appended)
            }
        )

        let snapshot = try XCTUnwrap(reader.latestSnapshot())

        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [12, 24])
        XCTAssertGreaterThan(
            try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
            2 * 1_024 * 1_024
        )
    }

    func testEnumerationPressureFailsAtHardEntryBudget() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }
        for index in 0..<4 {
            try fixture.write(
                name: "rollout-pressure-\(index).jsonl",
                lines: [usageLine(primary: Double(index), secondary: 10)],
                modifiedAt: Date(timeIntervalSince1970: TimeInterval(5_000 + index))
            )
        }
        let reader = CodexLocalUsageReader(
            codexDirectory: fixture.root,
            maximumTailBytes: 4 * 1_024,
            maximumCandidateFiles: 2,
            maximumEnumeratedEntries: 5
        )

        XCTAssertThrowsError(try reader.latestSnapshot()) { error in
            XCTAssertEqual(
                error as? CodexLocalUsageReaderError,
                .enumerationLimitExceeded
            )
        }
    }

    func testWritableRolloutCandidateFailsClosedBeforeReading() throws {
        let fixture = try UsageFixture()
        defer { fixture.remove() }
        let url = try fixture.write(
            name: "rollout-writable.jsonl",
            lines: [usageLine(primary: 7, secondary: 14)],
            modifiedAt: Date(timeIntervalSince1970: 6_000)
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o622],
            ofItemAtPath: url.path
        )

        XCTAssertThrowsError(try CodexLocalUsageReader(
            codexDirectory: fixture.root
        ).latestSnapshot()) { error in
            XCTAssertEqual(error as? CodexLocalUsageReaderError, .unsafeCandidate)
        }
    }

    private func usageLine(primary: Double, secondary: Double,
                           timestamp: String? = "2026-08-26T06:30:00Z") -> String {
        let timestampField = timestamp.map { #""timestamp":"\#($0)","# } ?? ""
        return #"{\#(timestampField)"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":\#(primary),"window_minutes":300,"resets_at":1787745937},"secondary":{"used_percent":\#(secondary),"window_minutes":10080,"resets_at":1788332737}}}}"#
    }
}

private struct UsageFixture {
    let root: URL
    let sessions: URL

    init(createSessions: Bool = true) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-usage-\(UUID().uuidString)")
        sessions = root.appendingPathComponent("sessions/2026/08/26", isDirectory: true)
        if createSessions {
            try FileManager.default.createDirectory(
                at: sessions,
                withIntermediateDirectories: true
            )
        } else {
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true
            )
        }
    }

    @discardableResult
    func write(name: String, lines: [String], modifiedAt: Date) throws -> URL {
        let url = sessions.appendingPathComponent(name)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: modifiedAt],
            ofItemAtPath: url.path
        )
        return url
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
