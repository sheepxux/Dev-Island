import Foundation
import XCTest
@testable import IslandCore

/// An approval for a file edit should show what changes, not the tool's raw
/// JSON. The preview is built from the request's own tool input and nothing
/// else; these pin its shape, its bounds, and what it refuses.
final class AgentFileChangeTests: XCTestCase {
    private func change(_ json: String, cwd: String? = "/Users/dev/Code/app") throws -> AgentFileChange? {
        let value = try JSONDecoder().decode(HookJSONValue.self, from: Data(json.utf8))
        return AgentFileChange(toolInput: try XCTUnwrap(value.objectValue), workingDirectory: cwd)
    }

    func testEditShowsOnlyWhatChangesWithItsSurroundings() throws {
        let preview = try XCTUnwrap(change(#"""
        {"file_path":"/Users/dev/Code/app/Sources/Theme/Metrics.swift",
         "old_string":"struct Metrics {\n    static let inset = 10\n    static let radius = 12\n}",
         "new_string":"struct Metrics {\n    static let inset = 12\n    static let gap = 6\n    static let radius = 12\n}"}
        """#))

        XCTAssertEqual(preview.kind, .edit)
        XCTAssertEqual(preview.fileName, "Metrics.swift")
        XCTAssertEqual(preview.directory, "Sources/Theme", "inside the project the path is relative to it")
        XCTAssertEqual(preview.lines.map(\.change), [.context, .removed, .added, .added, .context, .context])
        XCTAssertEqual(preview.lines.map(\.text), [
            "struct Metrics {",
            "    static let inset = 10",
            "    static let inset = 12",
            "    static let gap = 6",
            "    static let radius = 12",
            "}",
        ])
        XCTAssertEqual(preview.addedCount, 2)
        XCTAssertEqual(preview.removedCount, 1)
        XCTAssertEqual(preview.summary, "+2 −1")
        XCTAssertEqual(preview.hiddenLineCount, 0)
    }

    func testContextIsLimitedToTwoLinesOnEachSide() throws {
        let shared = (1...6).map { "line \($0)" }.joined(separator: #"\n"#)
        let tail = #"\ntail 1\ntail 2\ntail 3"#
        let json = "{\"file_path\":\"a.txt\",\"old_string\":\"" + shared + #"\nold"# + tail
            + "\",\"new_string\":\"" + shared + #"\nnew"# + tail + "\"}"
        let preview = try XCTUnwrap(change(json))
        XCTAssertEqual(preview.lines.map(\.text), ["line 5", "line 6", "old", "new", "tail 1", "tail 2"])
        XCTAssertEqual(preview.summary, "+1 −1")
    }

    func testMultiEditSeparatesItsEdits() throws {
        let preview = try XCTUnwrap(change(#"""
        {"file_path":"/Users/dev/Code/app/README.md",
         "edits":[{"old_string":"alpha","new_string":"beta"},{"old_string":"one\ntwo","new_string":"one"}]}
        """#))
        XCTAssertEqual(preview.directory, nil, "a file at the top of the project needs no directory")
        XCTAssertEqual(preview.lines.map(\.change), [.removed, .added, .separator, .context, .removed])
        XCTAssertEqual(preview.summary, "+1 −2")
    }

    func testWriteShowsTheWholeContentAsAdded() throws {
        let preview = try XCTUnwrap(change(##"{"file_path":"/tmp/notes/todo.md","content":"# Todo\n- ship\n"}"##))
        XCTAssertEqual(preview.kind, .write)
        XCTAssertEqual(preview.directory, "/tmp/notes", "outside the project the directory stays absolute and short")
        XCTAssertEqual(preview.lines.map(\.change), [.added, .added])
        XCTAssertEqual(preview.lines.map(\.text), ["# Todo", "- ship"], "a trailing newline is not one more line")
        XCTAssertEqual(preview.summary, "+2")
    }

    func testDeepPathsOutsideTheProjectKeepTheirLastTwoDirectories() throws {
        let preview = try XCTUnwrap(change(#"{"file_path":"/opt/homebrew/etc/app/conf.d/site.conf","content":"x"}"#))
        XCTAssertEqual(preview.fileName, "site.conf")
        XCTAssertEqual(preview.directory, "…/app/conf.d")
        XCTAssertEqual(AgentFileChange.location(of: "notes.md", workingDirectory: "/Users/dev")?.directory, nil)
        XCTAssertEqual(AgentFileChange.location(of: "docs/notes.md", workingDirectory: nil)?.directory, "docs")
    }

    func testLongChangesAreBoundedAndSayHowMuchIsHidden() throws {
        let content = (1...500).map { "line \($0)" }.joined(separator: "\\n")
        let preview = try XCTUnwrap(change("{\"file_path\":\"big.txt\",\"content\":\"\(content)\"}"))
        XCTAssertEqual(preview.lines.count, AgentFileChange.maximumLines)
        XCTAssertEqual(preview.addedCount, 500, "totals count everything")
        XCTAssertEqual(preview.hiddenLineCount, 500 - AgentFileChange.maximumLines)

        let long = String(repeating: "x", count: 1_000)
        let wide = try XCTUnwrap(change("{\"file_path\":\"wide.txt\",\"content\":\"\(long)\"}"))
        XCTAssertEqual(wide.lines[0].text.count, AgentFileChange.maximumLineCharacters + 1)
        XCTAssertTrue(wide.lines[0].text.hasSuffix("…"))
    }

    func testControlCharactersNeverReachTheText() throws {
        let preview = try XCTUnwrap(change(#"{"file_path":"a.txt","old_string":"a\tb","new_string":"a\u0007b\u001b[31m"}"#))
        XCTAssertEqual(preview.lines.map(\.text), ["a b", "a b [31m"])
    }

    func testAnythingThatIsNotAFileEditHasNoPreview() throws {
        XCTAssertNil(try change(#"{"command":"rm -rf build","description":"Clean"}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt"}"#), "a read names a file but changes nothing")
        XCTAssertNil(try change(#"{"file_path":42,"content":"x"}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","edits":[]}"#))
        XCTAssertNil(try change(#"{"file_path":"a.txt","edits":[{"old_string":"a"}]}"#), "a malformed edit is not guessed at")
        XCTAssertNil(try change(#"{"file_path":"bad\nname.txt","content":"x"}"#))
        XCTAssertNil(try change("{\"file_path\":\"\(String(repeating: "d/", count: 200))f.txt\",\"content\":\"x\"}"))
    }

    func testPermissionRequestCarriesThePreviewOnlyForFileEdits() throws {
        let edit = Data(#"""
        {"hook_event_name":"PermissionRequest","session_id":"11111111-1111-4111-8111-111111111111",
         "cwd":"/Users/dev/Code/app","tool_name":"Edit",
         "tool_input":{"file_path":"/Users/dev/Code/app/main.swift","old_string":"let a = 1","new_string":"let a = 2"}}
        """#.utf8)
        let request = try XCTUnwrap(ClaudePermissionHook.decodeRequest(edit))
        XCTAssertEqual(request.fileChange?.fileName, "main.swift")
        XCTAssertEqual(request.fileChange?.summary, "+1 −1")
        XCTAssertNotNil(request.detail, "the raw input stays available as text")

        let shell = Data(#"""
        {"hook_event_name":"PermissionRequest","session_id":"11111111-1111-4111-8111-111111111111",
         "cwd":"/Users/dev/Code/app","tool_name":"Bash","tool_input":{"command":"swift build","description":"Build"}}
        """#.utf8)
        XCTAssertNil(try XCTUnwrap(ClaudePermissionHook.decodeRequest(shell)).fileChange)
    }
}
