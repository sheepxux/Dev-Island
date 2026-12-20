import Darwin
import Foundation
import XCTest
@testable import IslandCore
@testable import IslandHookPayload

final class HermesHookPayloadTests: XCTestCase {
    private let event = "pre_llm_call"

    private func data(event: String = "pre_llm_call", session: Any = "fixture-session",
                      cwd: Any = "/fixture/project", extra: Any = [String: Any]()) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "hook_event_name": event, "session_id": session, "cwd": cwd, "extra": extra,
        ])
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testHistoryLargerThanListenerLimitProducesSmallPrivateEnvelope() throws {
        let sentinel = "PRIVATE-HISTORY-SENTINEL"
        let history = String(repeating: "中文\"\\\n" + sentinel, count: 60_000)
        let original = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": event,
            "session_id": "fixture-session",
            "cwd": "/fixture/project",
            "tool_name": sentinel,
            "tool_input": ["command": sentinel],
            "profile": sentinel,
            "unknown": ["nested": sentinel],
            "extra": [
                "conversation_history": [["content": history]],
                "user_message": sentinel,
                "command": sentinel,
                "reasoning": sentinel,
                "surface": sentinel,
            ],
        ])
        XCTAssertGreaterThan(original.count, 1_048_576)
        let filtered = try XCTUnwrap(HermesHookPayload.filter(original, event: event))
        XCTAssertLessThan(filtered.count, 200)
        XCTAssertFalse(String(decoding: filtered, as: UTF8.self).contains(sentinel))
        XCTAssertEqual(Set(try object(filtered).keys), ["hook_event_name", "session_id", "cwd"])
        XCTAssertEqual(LocalAgentDescriptor.hermes.decodeEvent(filtered),
                       LocalAgentDescriptor.hermes.decodeEvent(original))
    }

    func testAllSixEventsAndOutcomesPreserveReceiverSemantics() throws {
        let extras: [[String: Any]] = [
            [:], ["completed": true], ["failed": true], ["interrupted": true],
            ["completed": false, "failed": false, "interrupted": false],
            ["completed": true, "failed": true, "interrupted": true],
            ["surface": "smart"], ["surface": "cli"], ["surface": "gateway"],
            ["surface": "future-vendor-category"],
        ]
        XCTAssertEqual(Set(HermesHookPayload.Event.allCases.map(\.rawValue)),
                       Set(LocalAgentDescriptor.hermes.hookEvents))
        for kind in HermesHookPayload.Event.allCases {
            for extra in extras {
                let original = try data(event: kind.rawValue, extra: extra)
                let filtered = try XCTUnwrap(HermesHookPayload.filter(original, event: kind.rawValue))
                XCTAssertEqual(LocalAgentDescriptor.hermes.decodeEvent(filtered),
                               LocalAgentDescriptor.hermes.decodeEvent(original), "\(kind.rawValue)")
            }
        }
    }

    func testOnlySmartSurfaceAndStrictOutcomeFieldsSurvive() throws {
        let input = try data(extra: ["surface": "smart", "completed": false, "failed": true,
                                     "interrupted": false, "choice": "PRIVATE", "error": "PRIVATE"])
        let output = try object(XCTUnwrap(HermesHookPayload.filter(input, event: event)))
        let extra = try XCTUnwrap(output["extra"] as? [String: Any])
        XCTAssertEqual(Set(extra.keys), ["surface", "completed", "failed", "interrupted"])
        XCTAssertEqual(extra["surface"] as? String, "smart")
        XCTAssertEqual(extra["completed"] as? Bool, false)
        XCTAssertEqual(extra["failed"] as? Bool, true)
        XCTAssertEqual(extra["interrupted"] as? Bool, false)

        for surface in ["cli", "desktop", "gateway", "SMART", " smart ", "PRIVATE"] {
            let filtered = try XCTUnwrap(HermesHookPayload.filter(data(extra: ["surface": surface]), event: event))
            XCTAssertNil(try object(filtered)["extra"])
        }
    }

    func testOptionalNullAndMissingFieldsRemainValid() throws {
        for input in [
            #"{"hook_event_name":"pre_llm_call","session_id":"fixture-session"}"#,
            #"{"hook_event_name":"pre_llm_call","session_id":"fixture-session","cwd":null,"extra":null}"#,
            #"{"hook_event_name":"pre_llm_call","session_id":"fixture-session","extra":{"completed":null,"failed":null,"interrupted":null,"surface":null}}"#,
        ] {
            let bytes = Data(input.utf8)
            let filtered = try XCTUnwrap(HermesHookPayload.filter(bytes, event: event))
            XCTAssertEqual(LocalAgentDescriptor.hermes.decodeEvent(filtered),
                           LocalAgentDescriptor.hermes.decodeEvent(bytes))
            XCTAssertEqual(Set(try object(filtered).keys), ["hook_event_name", "session_id"])
        }
    }

    func testInvalidKnownFieldTypesAreRejectedWithoutCoercion() throws {
        for field in ["completed", "failed", "interrupted"] {
            for invalid: Any in ["true", 1, 0, 1.5, [], [:]] {
                XCTAssertNil(HermesHookPayload.filter(try data(extra: [field: invalid]), event: event), field)
            }
        }
        for invalid: Any in [true, 1, [], [:]] {
            XCTAssertNil(HermesHookPayload.filter(try data(extra: ["surface": invalid]), event: event))
            XCTAssertNil(HermesHookPayload.filter(try data(cwd: invalid), event: event))
        }
        for invalid: Any in [NSNull(), true, 1, [], [:]] {
            XCTAssertNil(HermesHookPayload.filter(try data(session: invalid), event: event))
        }
        for invalid: Any in ["text", true, 1, []] {
            XCTAssertNil(HermesHookPayload.filter(try data(extra: invalid), event: event))
        }
    }

    func testMalformedIncompleteTrailingAndNonObjectJSONAreRejected() {
        for text in ["", " ", "{", "[]", "null", "true", "1", "\"text\"", "{}", "{}{}",
                     #"{"hook_event_name":"pre_llm_call","session_id":"fixture-session"} trailing"#,
                     #"{"hook_event_name":"pre_llm_call","session_id":"fixture-session","extra":{"history":["unfinished"}"#] {
            XCTAssertNil(HermesHookPayload.filter(Data(text.utf8), event: event))
        }
        XCTAssertNil(HermesHookPayload.filter(Data([0xFF, 0xFE, 0xFF]), event: event))
    }

    func testEventMustBeSupportedAndMatchReviewedArgument() throws {
        let input = try data()
        for argument in ["", "pre_llm_call ", "on_session_reset", "on_session_end"] {
            XCTAssertNil(HermesHookPayload.filter(input, event: argument))
        }
        XCTAssertNil(HermesHookPayload.filter(try data(event: "on_session_reset"), event: "on_session_reset"))
    }

    func testSessionValidationMatchesSharedBoundaryWithoutTruncation() throws {
        XCTAssertEqual(HermesHookPayload.maximumSessionIDBytes, LocalAgentEvent.maximumSessionIDBytes)
        let accepted = [" fixture-session\n", String(repeating: "x", count: 256),
                        String(repeating: "é", count: 128), "会话-😀"]
        for session in accepted {
            let output = try XCTUnwrap(HermesHookPayload.filter(data(session: session), event: event))
            XCTAssertEqual(try object(output)["session_id"] as? String, LocalAgentEvent.validSessionId(session))
        }
        for session in ["", " \n", "a\nb", "a\0b", "a\u{7F}b", String(repeating: "x", count: 257),
                        String(repeating: "é", count: 129)] {
            XCTAssertNil(LocalAgentEvent.validSessionId(session))
            XCTAssertNil(HermesHookPayload.filter(try data(session: session), event: event))
        }
    }

    func testInvalidDirectoriesAreOmittedAndValidDirectoriesMatchSharedBoundary() throws {
        XCTAssertEqual(HermesHookPayload.maximumCWDBytes, LocalAgentEvent.maximumCWDBytes)
        for directory in [" /fixture/项目 \n", "/" + String(repeating: "x", count: 4095),
                          "", "relative/path", "~/project", "/a\nb", "/a\0b",
                          "/" + String(repeating: "x", count: 4096)] {
            let original = try data(cwd: directory)
            let output = try XCTUnwrap(HermesHookPayload.filter(original, event: event))
            XCTAssertEqual(LocalAgentDescriptor.hermes.decodeEvent(output),
                           LocalAgentDescriptor.hermes.decodeEvent(original))
        }
    }

    func testInputLimitAcceptsExactBoundaryAndRejectsOverflow() throws {
        let base = try data()
        let padded = base + Data(repeating: 0x20, count: HermesHookPayload.maximumInputBytes - base.count)
        XCTAssertEqual(padded.count, HermesHookPayload.maximumInputBytes)
        XCTAssertNotNil(HermesHookPayload.filter(padded, event: event))
        XCTAssertNil(HermesHookPayload.filter(padded + Data([0x20]), event: event))
    }

    func testMaximalAllowedEscapedFieldsStayWellBelowListenerLimit() throws {
        let input = try data(session: String(repeating: "\"", count: 256),
                             cwd: "/" + String(repeating: "\\", count: 4095),
                             extra: ["surface": "smart", "completed": true, "failed": false, "interrupted": false])
        let output = try XCTUnwrap(HermesHookPayload.filter(input, event: event))
        XCTAssertLessThanOrEqual(output.count, HermesHookPayload.maximumOutputBytes)
        XCTAssertNotNil(LocalAgentDescriptor.hermes.decodeEvent(output))
    }

    func testExecutableWorksWithoutPathToolsAndEmitsOnlyFilteredJSON() throws {
        let result = try runHelper(arguments: ["--hermes-event", event],
                                   input: data(extra: ["conversation_history": ["PRIVATE"]]))
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stderr, Data())
        XCTAssertEqual(result.stdout, HermesHookPayload.filter(try data(), event: event))
    }

    func testExecutableRejectsBadArgumentsAndMalformedInputSilently() throws {
        for arguments in [[], ["--hermes-event"], ["--hermes-event", "on_session_reset"],
                          ["--hermes-event", event, "extra"], ["--other", event]] {
            let result = try runHelper(arguments: arguments, input: Data())
            XCTAssertNotEqual(result.status, 0)
            XCTAssertEqual(result.stdout, Data())
            XCTAssertEqual(result.stderr, Data())
        }
        let result = try runHelper(arguments: ["--hermes-event", event], input: Data("{".utf8))
        XCTAssertNotEqual(result.status, 0)
        XCTAssertEqual(result.stdout, Data())
        XCTAssertEqual(result.stderr, Data())
    }

    func testExecutableDeadlineEndsStalledInputWithoutOutput() throws {
        let result = try runHelper(arguments: ["--hermes-event", event], input: Data("{".utf8), closeInput: false)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertEqual(result.stdout, Data())
        XCTAssertEqual(result.stderr, Data())
        XCTAssertGreaterThanOrEqual(result.seconds, 1.5)
        XCTAssertLessThan(result.seconds, 4.5)
    }

    private func runHelper(arguments: [String], input: Data, closeInput: Bool = true)
        throws -> (status: Int32, stdout: Data, stderr: Data, seconds: TimeInterval) {
        let helper = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("IslandHookPayload")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helper.path), "SPM must build the helper dependency")
        let process = Process()
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = helper
        process.arguments = arguments
        process.environment = ["PATH": "/nonexistent"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let stopped = expectation(description: "payload helper terminated")
        process.terminationHandler = { _ in stopped.fulfill() }
        let started = Date()
        try process.run()
        defer {
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            try? stdin.fileHandleForWriting.close()
        }
        if !input.isEmpty { try stdin.fileHandleForWriting.write(contentsOf: input) }
        if closeInput { try stdin.fileHandleForWriting.close() }
        wait(for: [stopped], timeout: 5)
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        return (process.terminationStatus, stdout.fileHandleForReading.readDataToEndOfFile(),
                stderr.fileHandleForReading.readDataToEndOfFile(), Date().timeIntervalSince(started))
    }
}
