import Foundation
import XCTest
@testable import IslandCore

final class HermesRuntimeOriginTests: XCTestCase {
    private func event(_ origin: String?) -> LocalAgentEvent? {
        let suffix = origin.map { ",\"origin\":\($0)" } ?? ""
        return LocalAgentDescriptor.hermes.decodeEvent(Data(
            "{\"hook_event_name\":\"pre_llm_call\",\"session_id\":\"fixture-session\",\"turn_id\":\"turn-1\"\(suffix)}".utf8))
    }

    func testLegacyObserverKeepsItsHookWithoutReconciliationProvenance() throws {
        let event = try XCTUnwrap(event(nil))
        XCTAssertEqual(event.action, .running)
        XCTAssertEqual(event.generationId, "turn-1")
        XCTAssertNil(event.runtimeOrigin)
    }

    func testDesktopOriginIsCanonicalAndSurvivesTerminalContextAttachment() throws {
        let event = try XCTUnwrap(event(#"{"surface":"desktop","pid":1234,"process_start_time":1790000000.125}"#))
        let origin = try XCTUnwrap(event.runtimeOrigin)
        XCTAssertEqual(origin.pid, 1234)
        XCTAssertEqual(origin.processStartMicroseconds, 1_790_000_000_125_000)
        XCTAssertEqual(event.withJumpContext(nil).runtimeOrigin, origin)
        XCTAssertTrue(origin.matches(.init(pid: 1234, processStartMicroseconds: 1_790_000_000_125_999, port: 41000)))
        XCTAssertFalse(origin.matches(.init(pid: 1234, processStartMicroseconds: 1_790_000_000_126_000, port: 41000)))
        XCTAssertFalse(origin.matches(.init(pid: 1235, processStartMicroseconds: origin.processStartMicroseconds, port: 41000)))
    }

    func testMalformedExplicitOriginsDoNotBecomeUnboundHooks() {
        for origin in [
            #"{"surface":"cli","pid":1234,"process_start_time":1790000000.125}"#,
            #"{"surface":"desktop","pid":true,"process_start_time":1790000000.125}"#,
            #"{"surface":"desktop","pid":0,"process_start_time":1790000000.125}"#,
            #"{"surface":"desktop","pid":2147483648,"process_start_time":1790000000.125}"#,
            #"{"surface":"desktop","pid":1234,"process_start_time":true}"#,
            #"{"surface":"desktop","pid":1234,"process_start_time":0}"#,
            #"{"surface":"desktop","pid":1234,"process_start_time":1e100}"#,
            #"{"pid":1234,"process_start_time":1790000000.125}"#,
        ] {
            XCTAssertNil(event(origin), origin)
        }
        XCTAssertNil(LocalAgentRuntimeOrigin.microseconds(.infinity))
        XCTAssertNil(LocalAgentRuntimeOrigin.microseconds(.nan))
        XCTAssertNil(LocalAgentRuntimeOrigin.microseconds(-1))
    }
}
