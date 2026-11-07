import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

/// The words around the file-change preview: the gutter marks that carry
/// the meaning without colour, and what VoiceOver hears.
final class FileChangePresentationTests: XCTestCase {
    private func request(_ toolInput: String) throws -> AgentActionRequest {
        let payload = """
        {"hook_event_name":"PermissionRequest","session_id":"11111111-1111-4111-8111-111111111111",
         "cwd":"/Users/dev/Code/app","tool_name":"Edit","tool_input":\(toolInput)}
        """
        return try XCTUnwrap(LocalAgentDescriptor.claudeCode.decodeActionRequest?(Data(payload.utf8)))
    }

    func testGutterMarksEveryKindOfLine() {
        XCTAssertEqual(FileChangePresentation.gutter(.added), "+")
        XCTAssertEqual(FileChangePresentation.gutter(.removed), "−")
        XCTAssertEqual(FileChangePresentation.gutter(.context), " ")
    }

    func testVoiceOverHearsTheFileTheTotalsAndEachChange() throws {
        let change = try XCTUnwrap(try request(#"""
        {"file_path":"/Users/dev/Code/app/Sources/Metrics.swift","old_string":"a\nb","new_string":"a\nc\nd"}
        """#).fileChange)

        XCTAssertEqual(FileChangePresentation.accessibilitySummary(change, language: .english),
                       "Metrics.swift: 2 lines added, 1 removed")
        XCTAssertEqual(FileChangePresentation.accessibilitySummary(change, language: .simplifiedChinese),
                       "Metrics.swift：新增 2 行，删除 1 行")
        XCTAssertEqual(change.lines.map { FileChangePresentation.accessibilityLabel($0, language: .english) },
                       ["a", "Removed: b", "Added: c", "Added: d"])
    }

    func testHiddenLinesAreCounted() {
        XCTAssertEqual(FileChangePresentation.hiddenLinesNote(340, language: .english),
                       "340 more changed lines not shown")
        XCTAssertEqual(FileChangePresentation.hiddenLinesNote(340, language: .simplifiedChinese),
                       "还有 340 行改动未显示")
    }

    func testOnlyFileEditsCarryAPreview() throws {
        XCTAssertNil(try request(#"{"command":"swift build"}"#).fileChange)
        XCTAssertNotNil(try request(##"{"file_path":"notes.md","content":"# Notes"}"##).fileChange)
    }
}
