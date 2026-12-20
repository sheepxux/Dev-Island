import Foundation
import XCTest
@testable import IslandCore

/// The preview stands in for the tool's raw input on the approval card, so it
/// may exist only when it accounts for all of that input, and it must say
/// when an edit reaches further than the lines it shows.
final class AgentFileChangeScopeTests: XCTestCase {
    private func change(_ json: String, cwd: String? = "/Users/dev/Code/app") throws -> AgentFileChange? {
        let value = try JSONDecoder().decode(HookJSONValue.self, from: Data(json.utf8))
        return AgentFileChange(toolInput: try XCTUnwrap(value.objectValue), workingDirectory: cwd)
    }

    // MARK: Replace all

    func testAnEditThatReplacesEveryOccurrenceSaysSo() throws {
        let preview = try XCTUnwrap(change(
            #"{"file_path":"config.ts","old_string":"true","new_string":"false","replace_all":true}"#
        ))
        XCTAssertEqual(preview.summary, "+1 −1", "the rows show one occurrence")
        XCTAssertEqual(preview.editCount, 1)
        XCTAssertEqual(preview.editsReplacingEveryOccurrence, 1)

        let single = try XCTUnwrap(change(
            #"{"file_path":"config.ts","old_string":"true","new_string":"false","replace_all":false}"#
        ))
        XCTAssertEqual(single.editsReplacingEveryOccurrence, 0)
    }

    func testAMultiEditCountsWhichOfItsEditsReplaceEveryOccurrence() throws {
        let preview = try XCTUnwrap(change(#"""
        {"file_path":"a.txt","edits":[{"old_string":"a","new_string":"b","replace_all":true},
                                     {"old_string":"c","new_string":"d"},
                                     {"old_string":"e","new_string":"f","replace_all":true}]}
        """#))
        XCTAssertEqual(preview.editCount, 3)
        XCTAssertEqual(preview.editsReplacingEveryOccurrence, 2)
    }

    func testAFlagThatIsNotUnderstoodGivesNoPreview() throws {
        XCTAssertNil(try change(#"{"file_path":"a.txt","old_string":"a","new_string":"b","replace_all":"yes"}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","content":"x","replace_all":true}"#),
                     "a whole-file write has nothing to replace")
        XCTAssertNil(try change(#"{"file_path":"a.txt","edits":[{"old_string":"a","new_string":"b"}],"replace_all":true}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","edits":[{"old_string":"a","new_string":"b","replace_all":1}]}"#))
    }

    // MARK: Input the preview cannot show

    func testAToolWithArgumentsBeyondAFileEditKeepsItsRawInput() throws {
        // A GitHub MCP write: the repository and branch are the point.
        XCTAssertNil(try change(#"""
        {"owner":"acme","repo":"prod-infra","branch":"main","path":"docs/README.md","content":"hello","message":"docs"}
        """#))
        XCTAssertNil(try change(#"{"path":"log.txt","content":"line","mode":"append"}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","old_string":"a","new_string":"b","expected_replacements":3}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","edits":[{"old_string":"a","new_string":"b","line":4}]}"#))
    }

    func testNotebookCellEditsAreNotShownAsWholeFileWrites() throws {
        XCTAssertNil(try change(#"{"notebook_path":"analysis.ipynb","new_source":"","cell_id":"abc","edit_mode":"delete"}"#))
        XCTAssertNil(try change(#"{"notebook_path":"analysis.ipynb","new_source":"x = 1"}"#))
    }

    func testAmbiguousInputGivesNoPreview() throws {
        XCTAssertNil(try change(#"{"file_path":"a.txt","path":"b.txt","content":"x"}"#), "two paths")
        XCTAssertNil(try change(#"{"file_path":"a.txt","content":"x","old_string":"a","new_string":"b"}"#), "two shapes")
        XCTAssertNil(try change(#"{"file_path":"a.txt","old_string":"a"}"#), "half an edit")
        XCTAssertNil(try change(#"{"file_path":"a.txt","content":"x","description":{"text":"why"}}"#))
        XCTAssertNotNil(try change(#"{"path":"a.txt","content":"x","description":"Write the notes"}"#))
    }

    func testTheRequestKeepsItsRawInputWhenThereIsNoPreview() throws {
        let body = Data(#"""
        {"hook_event_name":"PermissionRequest","session_id":"11111111-1111-4111-8111-111111111111",
         "cwd":"/Users/dev/Code/app","tool_name":"mcp__github__create_or_update_file",
         "tool_input":{"owner":"acme","repo":"prod-infra","branch":"main","path":"docs/README.md","content":"hello"}}
        """#.utf8)
        let request = try XCTUnwrap(ClaudePermissionHook.decodeRequest(body))
        XCTAssertNil(request.fileChange)
        let detail = try XCTUnwrap(request.detail)
        XCTAssertTrue(detail.contains(#""repo":"prod-infra""#))
        XCTAssertTrue(detail.contains(#""branch":"main""#))
    }

    // MARK: Every edit is counted

    func testEditsBeyondTheVisibleRowsAreStillCounted() throws {
        let edits = (1...60).map { #"{"old_string":"old \#($0)","new_string":"new \#($0)"}"# }.joined(separator: ",")
        let preview = try XCTUnwrap(change(#"{"file_path":"a.txt","edits":[\#(edits)]}"#))
        XCTAssertEqual(preview.editCount, 60)
        XCTAssertEqual(preview.addedCount, 60)
        XCTAssertEqual(preview.removedCount, 60)
        XCTAssertEqual(preview.lines.count, AgentFileChange.maximumLines)
        let shown = preview.lines.filter { $0.change == .added || $0.change == .removed }.count
        XCTAssertEqual(preview.hiddenLineCount, 120 - shown, "what is not shown is counted, never dropped")
        XCTAssertGreaterThan(preview.hiddenLineCount, 0)
    }

    // MARK: Line endings and long lines

    func testWindowsAndOldMacLineEndingsSplitIntoLines() throws {
        let windows = try XCTUnwrap(change(#"{"file_path":"run.bat","content":"@echo off\r\ncd build\r\nmake\r\n"}"#))
        XCTAssertEqual(windows.lines.map(\.text), ["@echo off", "cd build", "make"])
        XCTAssertEqual(windows.summary, "+3")

        let oldMac = try XCTUnwrap(change(#"{"file_path":"a.txt","content":"one\rtwo"}"#))
        XCTAssertEqual(oldMac.lines.map(\.text), ["one", "two"])

        let edit = try XCTUnwrap(change(
            #"{"file_path":"a.ics","old_string":"A\r\nB\r\nC","new_string":"A\r\nX\r\nC"}"#
        ))
        XCTAssertEqual(edit.lines.map(\.change), [.context, .removed, .added, .context])
        XCTAssertEqual(edit.summary, "+1 −1")
    }

    func testAChangeLateInALongLineIsShownWhereItDiffers() throws {
        let head = String(repeating: "a", count: 400)
        let tail = String(repeating: "z", count: 200)
        let preview = try XCTUnwrap(change(
            "{\"file_path\":\"a.md\",\"old_string\":\"\(head)OLD\(tail)\",\"new_string\":\"\(head)NEW\(tail)\"}"
        ))
        let removed = try XCTUnwrap(preview.lines.first { $0.change == .removed }?.text)
        let added = try XCTUnwrap(preview.lines.first { $0.change == .added }?.text)
        XCTAssertNotEqual(removed, added, "the two rows must show the difference")
        XCTAssertTrue(removed.contains("OLD"))
        XCTAssertTrue(added.contains("NEW"))
        XCTAssertTrue(removed.hasPrefix("…") && removed.hasSuffix("…"), "cut on both sides")
        XCTAssertLessThanOrEqual(removed.count, AgentFileChange.maximumLineCharacters + 2)
    }

    func testAChangeLateInALineOfWideCharactersIsStillShown() throws {
        // 150 two-scalar emoji are well under 240 characters and far over
        // the byte bound: the bytes, not the characters, decide the window.
        let head = String(repeating: "👍🏽", count: 150)
        let wide = try XCTUnwrap(change("{\"file_path\":\"a.txt\",\"old_string\":\"\(head)A\",\"new_string\":\"\(head)B\"}"))
        let removed = try XCTUnwrap(wide.lines.first { $0.change == .removed }?.text)
        let added = try XCTUnwrap(wide.lines.first { $0.change == .added }?.text)
        XCTAssertNotEqual(removed, added)
        XCTAssertTrue(removed.hasSuffix("A") && added.hasSuffix("B"))
        XCTAssertLessThanOrEqual(removed.utf8.count, AgentFileChange.maximumLineUTF8Bytes + 6)

        // A long line changed in its last word.
        let prose = String(repeating: "word ", count: 80)
        let late = try XCTUnwrap(change("{\"file_path\":\"a.md\",\"old_string\":\"\(prose)before\",\"new_string\":\"\(prose)after\"}"))
        XCTAssertTrue(try XCTUnwrap(late.lines.first { $0.change == .removed }?.text).hasSuffix("before"))
        XCTAssertTrue(try XCTUnwrap(late.lines.first { $0.change == .added }?.text).hasSuffix("after"))
    }

    func testALongChangedLineIsShownWhereItDiffersEvenWhenLinesWereAddedBesideIt() throws {
        let head = String(repeating: "a", count: 400)
        let tail = String(repeating: "z", count: 200)
        for new in ["\(head)NEW\(tail)\\nbar", "foo\\n\(head)NEW\(tail)"] {
            let preview = try XCTUnwrap(change(
                "{\"file_path\":\"a.md\",\"old_string\":\"\(head)OLD\(tail)\",\"new_string\":\"\(new)\"}"
            ))
            let removed = try XCTUnwrap(preview.lines.first { $0.change == .removed }?.text)
            XCTAssertTrue(removed.contains("OLD"), "the removed row shows what goes")
            XCTAssertTrue(preview.lines.contains { $0.change == .added && $0.text.contains("NEW") },
                          "an added row shows what comes")
        }
    }

    // MARK: Changes that rows of text cannot show

    func testALineBreakAddedOrRemovedAtTheEndIsARowOfItsOwn() throws {
        // Splitting a commented-out command onto its own line is a change.
        let split = try XCTUnwrap(change(##"{"file_path":"deploy.sh","old_string":"# disabled: ","new_string":"# disabled: \n"}"##))
        XCTAssertEqual(split.summary, "+1")
        XCTAssertEqual(split.lines.map(\.change), [.context, .added])
        XCTAssertEqual(split.lines.last?.text, "", "the added break is an added empty line")

        let joined = try XCTUnwrap(change(#"{"file_path":"run.sh","old_string":"\\\n","new_string":"\\","replace_all":true}"#))
        XCTAssertEqual(joined.summary, "−1")
        XCTAssertEqual(joined.editsReplacingEveryOccurrence, 1)

        // Both sides ending in a break is an ordinary edit, as before.
        let ordinary = try XCTUnwrap(change(#"{"file_path":"a.txt","old_string":"a\nb\n","new_string":"a\nc\n"}"#))
        XCTAssertEqual(ordinary.lines.map(\.text), ["a", "b", "c"])
    }

    func testAnEditWhoseRowsWouldShowNoChangeHasNoPreview() throws {
        XCTAssertNil(try change(#"{"file_path":"a.txt","old_string":"a\r\nb\r\n","new_string":"a\nb\n"}"#),
                     "turning Windows line endings into Unix ones changes every line and no row can say so")
        XCTAssertNil(try change(#"{"file_path":"a.txt","old_string":"a\rb","new_string":"a\nb"}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","old_string":"same","new_string":"same"}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","edits":[{"old_string":"x","new_string":"y"},{"old_string":"same","new_string":"same"}]}"#),
                     "one edit that shows nothing must not hide behind another's counts")
    }

    func testTextThatOnlyLooksTheSameIsAChange() throws {
        // A Greek question mark is canonically equal to a semicolon.
        let preview = try XCTUnwrap(change(#"{"file_path":"a.js","old_string":"x = 1;","new_string":"x = 1\u037e"}"#))
        XCTAssertEqual(preview.summary, "+1 −1")
    }

    func testARowIsBoundedInBytesAsWellAsCharacters() throws {
        // One base letter with thousands of combining marks is one character.
        let marks = String(repeating: "\\u0301", count: 20_000)
        let preview = try XCTUnwrap(change("{\"file_path\":\"a.txt\",\"content\":\"a\(marks) tail\"}"))
        XCTAssertLessThanOrEqual(preview.lines[0].text.utf8.count, AgentFileChange.maximumLineUTF8Bytes + 3)

        let path = "a" + String(repeating: "\u{0301}", count: 2_000) + ".txt"
        XCTAssertNil(AgentFileChange.location(of: path, workingDirectory: nil), "an oversized path is refused")
    }
}
