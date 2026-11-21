import XCTest
import IslandCore
@testable import IslandAppLib

/// The Claude Code and Codex readers write a call's result in English; the
/// island shows it in the user's language.
final class ToolActivityPresentationTests: XCTestCase {
    func testTheFixedResultsReadInTheIslandsLanguage() {
        XCTAssertEqual(ToolActivityPresentation.detail("741 lines", language: .english), "741 lines")
        XCTAssertEqual(ToolActivityPresentation.detail("1 line", language: .english), "1 line")
        XCTAssertEqual(ToolActivityPresentation.detail("741 lines", language: .simplifiedChinese), "741 行")
        XCTAssertEqual(ToolActivityPresentation.detail("3 matches", language: .simplifiedChinese), "3 处匹配")
        XCTAssertEqual(ToolActivityPresentation.detail("1 match", language: .simplifiedChinese), "1 处匹配")
        XCTAssertEqual(ToolActivityPresentation.detail("2 files", language: .simplifiedChinese), "2 个文件")
        XCTAssertEqual(ToolActivityPresentation.detail("interrupted", language: .simplifiedChinese), "已中断")
        XCTAssertEqual(ToolActivityPresentation.detail("failed", language: .simplifiedChinese), "失败",
                       "the Codex reader's failed command")
        XCTAssertEqual(ToolActivityPresentation.detail("failed", language: .english), "Failed")
    }

    func testAnythingElseReadsAsItCame() {
        XCTAssertEqual(ToolActivityPresentation.detail("+3 −1", language: .simplifiedChinese), "+3 −1")
        XCTAssertEqual(ToolActivityPresentation.detail("3 widgets", language: .simplifiedChinese), "3 widgets")
        XCTAssertEqual(ToolActivityPresentation.detail("lines", language: .simplifiedChinese), "lines")
    }

    func testTheSummaryCarriesTheTranslatedResult() throws {
        let read = try XCTUnwrap(AgentToolActivity(tool: "Read", subject: "sidebar.tsx", detail: "741 lines", stage: .finished))
        XCTAssertEqual(ToolActivityPresentation.summary(read, language: .simplifiedChinese), "Read sidebar.tsx · 741 行")
        let bash = try XCTUnwrap(AgentToolActivity(tool: "Bash", subject: "npm test", stage: .started))
        XCTAssertEqual(ToolActivityPresentation.summary(bash, language: .simplifiedChinese), "Bash npm test")
    }
}
