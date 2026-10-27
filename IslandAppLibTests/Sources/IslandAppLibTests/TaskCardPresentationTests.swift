import XCTest
import IslandCore
@testable import IslandAppLib

final class TaskCardPresentationTests: XCTestCase {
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
