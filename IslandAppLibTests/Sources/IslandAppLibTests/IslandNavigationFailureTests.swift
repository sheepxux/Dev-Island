import XCTest
@testable import IslandAppLib

final class IslandNavigationFailureTests: XCTestCase {
    func testNativeRecoveryUsesExistingApplicationGuidanceInBothLanguages() {
        let failure = IslandNavigationFailure.nativeApp("Codex")
        XCTAssertEqual(failure.title(language: .english), "Unable to open app")
        XCTAssertEqual(failure.message(language: .simplifiedChinese), "请从“应用程序”中打开 Codex，然后重试。")
    }

    func testSessionRecoveryDoesNotTellCLIToolUsersToFindAnApplication() {
        let failure = IslandNavigationFailure.session(source: "claude-code")
        XCTAssertEqual(failure.title(language: .simplifiedChinese), "无法打开会话")
        XCTAssertEqual(failure.message(language: .english), "Open Claude Code directly, then select this session.")
        XCTAssertEqual(IslandNavigationFailure.session(source: "manus").message(language: .english),
                       "Open Manus directly, then select this session.")
    }
}
