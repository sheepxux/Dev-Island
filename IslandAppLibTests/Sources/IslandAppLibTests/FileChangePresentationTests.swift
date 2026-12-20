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
                       "Metrics.swift: 2 lines added, 1 removed, in Sources")
        XCTAssertEqual(FileChangePresentation.accessibilitySummary(change, language: .simplifiedChinese),
                       "Metrics.swift：新增 2 行，删除 1 行，位于 Sources")
        XCTAssertEqual(change.lines.map { FileChangePresentation.accessibilityLabel($0, language: .english) },
                       ["a", "Removed: b", "Added: c", "Added: d"])
    }

    func testVoiceOverHearsWhereTheFileIsAndThatItIsWrittenWhole() throws {
        // A write outside the project must not sound like one inside it.
        let outside = try XCTUnwrap(try request(#"{"file_path":"/Users/me/.ssh/config","content":"Host *\n  User me\n"}"#).fileChange)
        XCTAssertEqual(FileChangePresentation.accessibilitySummary(outside, language: .english),
                       "config: 2 lines added, 0 removed, in …/me/.ssh, Writes the whole file")
        let inside = try XCTUnwrap(try request(#"{"file_path":"/Users/dev/Code/app/config","content":"a"}"#).fileChange)
        XCTAssertEqual(FileChangePresentation.accessibilitySummary(inside, language: .english),
                       "config: 1 lines added, 0 removed, Writes the whole file")
    }

    func testAReplacementOfEveryOccurrenceIsSaidInWordsAndToVoiceOver() throws {
        let all = try XCTUnwrap(try request(
            #"{"file_path":"config.ts","old_string":"true","new_string":"false","replace_all":true}"#
        ).fileChange)
        XCTAssertEqual(FileChangePresentation.note(all, language: .english), "Replaces every occurrence in the file")
        XCTAssertEqual(FileChangePresentation.note(all, language: .simplifiedChinese), "替换文件中所有匹配之处")
        XCTAssertEqual(FileChangePresentation.accessibilitySummary(all, language: .english),
                       "config.ts: 1 lines added, 1 removed, Replaces every occurrence in the file")

        let some = try XCTUnwrap(try request(#"""
        {"file_path":"a.txt","edits":[{"old_string":"a","new_string":"b","replace_all":true},{"old_string":"c","new_string":"d"}]}
        """#).fileChange)
        XCTAssertEqual(FileChangePresentation.note(some, language: .english),
                       "1 of these edits replace every occurrence")

        let plain = try XCTUnwrap(try request(#"{"file_path":"a.txt","old_string":"a","new_string":"b"}"#).fileChange)
        XCTAssertNil(FileChangePresentation.note(plain, language: .english))
        let write = try XCTUnwrap(try request(#"{"file_path":"a.txt","content":"a"}"#).fileChange)
        XCTAssertEqual(FileChangePresentation.note(write, language: .english), "Writes the whole file")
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
