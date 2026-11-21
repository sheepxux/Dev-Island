import XCTest
import IslandCore
@testable import IslandAppLib

final class TaskCardPresentationTests: XCTestCase {
    // MARK: - The card as Vibe Island lays it out

    func testTheFirstLineNamesTheProjectOnlyWhenNoHeadingDoes() {
        var titled = task(title: "Dev Island")
        titled.sessionTitle = AgentSessionTitle(prompt: "Fix the session card")
        let alone = TaskCardPresentation.titleParts(for: titled, namesProject: true, projectContextTitle: nil,
                                                    language: .english)
        XCTAssertEqual(alone.project, "Dev Island")
        XCTAssertEqual(alone.session, "Fix the session card")
        let grouped = TaskCardPresentation.titleParts(for: titled, namesProject: false,
                                                      projectContextTitle: "Dev Island", language: .english)
        XCTAssertNil(grouped.project, "the heading above already names it")
        XCTAssertEqual(grouped.session, "Fix the session card")

        let untitled = task(title: "Dev Island")
        let folderOnly = TaskCardPresentation.titleParts(for: untitled, namesProject: true,
                                                         projectContextTitle: nil, language: .english)
        XCTAssertNil(folderOnly.project)
        XCTAssertEqual(folderOnly.session, "Dev Island", "a session with no title of its own is its project")
        XCTAssertEqual(TaskCardPresentation.titleParts(for: untitled, namesProject: false,
            projectContextTitle: "Dev Island", language: .english).session, "Session · #abcdef12")
    }

    func testTheSecondLineIsWhatTheUserLastAsked() {
        var session = task(title: "Dev Island")
        XCTAssertNil(TaskCardPresentation.promptLine(for: session, title: "Dev Island", language: .english),
                     "an Agent that reports no prompt has no such line")
        session.latestPrompt = "Now move the time capsule to the right"
        XCTAssertEqual(TaskCardPresentation.promptLine(for: session, title: "Fix the session card", language: .english),
                       "You: Now move the time capsule to the right")
        XCTAssertEqual(TaskCardPresentation.promptLine(for: session, title: "Fix the session card",
                                                       language: .simplifiedChinese),
                       "你：Now move the time capsule to the right")
        XCTAssertNil(TaskCardPresentation.promptLine(for: session, title: "Now move the time capsule to the right",
                                                     language: .english),
                     "the title already is that line: not said twice")
        session.latestPrompt = "   "
        XCTAssertNil(TaskCardPresentation.promptLine(for: session, title: "x", language: .english))
    }

    func testVisibleProjectContextReplacesOnlyAnExactFolderTitle() {
        let task = task(title: "  Dev Island\n")
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: "Dev Island",
                                                  language: .english), "Session · #abcdef12")
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: nil,
                                                  language: .english), task.title)
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: "Dev",
                                                  language: .english), task.title)
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: "dev island",
                                                  language: .english), task.title)
    }

    func testActualTaskTitleIsNeverReplacedByAProjectSubstring() {
        let task = task(title: "Fix Dev Island’s session layout")
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: "Dev Island",
                                                  language: .english), task.title)
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: "",
                                                  language: .english), task.title)
    }

    func testSharedSessionIDPrefixStillProducesDistinctVisibleReferences() {
        let first = task(title: "workspace", id: "claude-subagent:parent:abcdef12")
        let second = task(title: "workspace", id: "claude-subagent:parent:98765432")
        XCTAssertNotEqual(TaskCardPresentation.title(for: first, projectContextTitle: "workspace"),
                          TaskCardPresentation.title(for: second, projectContextTitle: "workspace"))
    }

    func testReferenceRetainsShortIDsAndUsesChosenLanguage() {
        let task = task(title: "项目", id: "abcd")
        XCTAssertEqual(TaskCardPresentation.title(for: task, projectContextTitle: "项目",
                                                  language: .simplifiedChinese), "会话 · #abcd")
    }

    private func task(title: String, id: String = "12345678-abcd-ef12-1234-1234abcdef12") -> AgentTask {
        AgentTask(id: id, source: "codex", title: title, status: .running,
                  createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
    }
}
