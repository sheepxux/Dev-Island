import XCTest
import IslandCore
@testable import IslandAppLib

final class PreviewAgentActivityPresentationTests: XCTestCase {
    func testFixedPreviewActivityIsLocalizedWithoutTranslatingVendorContent() {
        for (source, input, expected) in [
            ("hermes", "Needs approval", "需要审批"),
            ("hermes", "Interrupted", "已中断"),
            ("hermes", "Turn failed", "本轮执行失败"),
            ("hermes", "Approval needed in Hermes Agent", "请在 Hermes Agent 中完成审批"),
            ("openclaw", "Message sent", "消息已发送"),
            ("openclaw", "Delivery failed", "消息发送失败"),
            ("openclaw", "Stopped", "已停止"),
        ] {
            XCTAssertEqual(PreviewAgentActivityPresentation.text(input, source: source, language: .simplifiedChinese), expected)
            XCTAssertEqual(PreviewAgentActivityPresentation.text(input, source: source, language: .english), input)
        }
        XCTAssertEqual(PreviewAgentActivityPresentation.text("Turn failed", source: "claude-code", language: .simplifiedChinese), "Turn failed")
        XCTAssertEqual(PreviewAgentActivityPresentation.text("My project", source: "hermes", language: .simplifiedChinese), "My project")
        XCTAssertNil(PreviewAgentActivityPresentation.text(nil, source: "openclaw"))
    }
}
