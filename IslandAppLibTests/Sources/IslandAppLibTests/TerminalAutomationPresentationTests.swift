import XCTest
@testable import IslandAppLib
import IslandCore

/// The words in Settings around exact tab jump in Terminal and Ghostty.
final class TerminalAutomationPresentationTests: XCTestCase {
    private typealias Entry = TerminalAutomationPresentation.Entry
    private let terminal = TerminalAutomation.terminalBundleIdentifier
    private let ghostty = TerminalAutomation.ghosttyBundleIdentifier

    func testEachTerminalIsNamedWithWhatMacOSDecided() {
        let entries = [Entry(bundleIdentifier: terminal, permission: .granted),
                       Entry(bundleIdentifier: ghostty, permission: .notRunning)]
        XCTAssertEqual(TerminalAutomationPresentation.summary(entries, language: .english),
                       "Terminal: Access allowed · Ghostty: Not running")
        XCTAssertEqual(TerminalAutomationPresentation.summary(entries, language: .simplifiedChinese),
                       "Terminal：已允许 · Ghostty：未运行")
        XCTAssertEqual(TerminalAutomationPresentation.summary([], language: .english), "")
    }

    func testEveryAnswerHasItsOwnWordsInBothLanguages() {
        let all: [TerminalAutomation.Permission] = [.granted, .denied, .undetermined, .notRunning, .unknown]
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            let words = all.map { TerminalAutomationPresentation.status($0, language: language) }
            XCTAssertEqual(Set(words).count, all.count, "\(language)")
        }
        XCTAssertEqual(TerminalAutomationPresentation.status(.denied, language: .english), "Access not allowed")
        XCTAssertEqual(TerminalAutomationPresentation.status(.undetermined, language: .simplifiedChinese), "尚未询问")
        XCTAssertEqual(TerminalAutomationPresentation.status(.unknown, language: .simplifiedChinese), "无法检查")
    }

    func testOnlyARefusalSendsTheUserToSystemSettings() {
        // macOS does not ask a second time; every other state resolves by
        // itself or with the system's own prompt.
        XCTAssertTrue(TerminalAutomationPresentation.needsSystemSettings([
            Entry(bundleIdentifier: terminal, permission: .granted),
            Entry(bundleIdentifier: ghostty, permission: .denied),
        ]))
        for permission in [TerminalAutomation.Permission.granted, .undetermined, .notRunning, .unknown] {
            XCTAssertFalse(TerminalAutomationPresentation.needsSystemSettings(
                [Entry(bundleIdentifier: terminal, permission: permission)]), "\(permission)")
        }
        XCTAssertFalse(TerminalAutomationPresentation.needsSystemSettings([]))
    }

    @MainActor
    func testWhileItIsOffSettingsDoesNotAskMacOSAboutAnyTerminal() async {
        var asked: [String] = []
        let off = await TerminalAutomationPresentation.currentEntries(
            isEnabled: false, permission: { asked.append($0); return .granted })
        XCTAssertEqual(off, [])
        XCTAssertEqual(asked, [])

        let on = await TerminalAutomationPresentation.currentEntries(
            isEnabled: true,
            permission: { asked.append($0); return $0 == self.terminal ? .granted : .undetermined })
        XCTAssertEqual(asked, [terminal, ghostty])
        XCTAssertEqual(on, [Entry(bundleIdentifier: terminal, permission: .granted),
                            Entry(bundleIdentifier: ghostty, permission: .undetermined)])
    }

    func testTheSettingsCopyIsTranslated() {
        for key in ["Jump to the Exact Terminal Tab", "Terminal Access"] {
            XCTAssertNotEqual(L10n.string(key, language: .simplifiedChinese), key, "\(key) is translated")
        }
    }
}
