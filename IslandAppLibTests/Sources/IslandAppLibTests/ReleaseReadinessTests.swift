import AppKit
import ServiceManagement
import SwiftUI
import XCTest
@testable import IslandAppLib

/// The defects the review before 0.4.0 found in the app around the island.
@MainActor
final class ReleaseReadinessTests: XCTestCase {
    /// SwiftUI reports the island's rect only when it changes. A display
    /// coming or going must not shrink an open panel's clickable area to
    /// the bar, or Allow and Deny clicks land in the app behind.
    func testRepositioningKeepsTheAreaThatTakesClicks() throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("needs a display") }
        let window = IslandWindow()
        defer { window.close() }
        // An open panel, as the last report had it.
        let reported = CGRect(x: 60, y: 0, width: window.frame.width - 120, height: 420)
        window.reportedLocalRect = reported
        window.reposition()
        XCTAssertEqual(window.silhouetteScreenRect.size, reported.size)
        XCTAssertEqual(window.silhouetteScreenRect.minX, window.frame.minX + reported.minX, accuracy: 0.01)
        XCTAssertEqual(window.silhouetteScreenRect.maxY, window.frame.maxY - reported.minY, accuracy: 0.01)
    }

    func testTheSwitchShowsWhatMacOSWillDo() {
        func outcome(_ wanted: Bool, failed: Bool = false, _ status: SMAppService.Status) -> LoginItem.Outcome {
            LoginItem.outcome(wanted: wanted, failed: failed, status: status)
        }
        XCTAssertEqual(outcome(true, .enabled), .init(isOn: true, message: nil))
        XCTAssertEqual(outcome(false, .notRegistered), .init(isOn: false, message: nil))
        // Accepted without an error, and still off until the user allows it.
        let waiting = outcome(true, .requiresApproval)
        XCTAssertFalse(waiting.isOn)
        XCTAssertNotNil(waiting.message)
        XCTAssertNotNil(outcome(true, failed: true, .notFound).message)
        let stuck = outcome(false, failed: true, .enabled)
        XCTAssertTrue(stuck.isOn)
        XCTAssertNotNil(stuck.message)
        for message in [waiting.message, stuck.message].compactMap({ $0 }) {
            XCTAssertNotEqual(L10n.string(message, language: .simplifiedChinese), message)
        }
    }

    func testAButtonRowIsInViewByItsMiddle() {
        let row = CGRect(x: 0, y: 0, width: 200, height: 30)
        XCTAssertTrue(DecisionKeyClaim.isInView(row: row, visible: nil), "outside any list")
        XCTAssertTrue(DecisionKeyClaim.isInView(row: row, visible: CGRect(x: 0, y: -300, width: 200, height: 320)))
        XCTAssertFalse(DecisionKeyClaim.isInView(row: row, visible: CGRect(x: 0, y: 16, width: 200, height: 300)))
        XCTAssertFalse(DecisionKeyClaim.isInView(row: row, visible: CGRect(x: 0, y: -310, width: 200, height: 300)))
    }

    /// The list is not lazy, so a card scrolled away keeps its place in the
    /// tree. Its keys must go back until its buttons are in view again.
    func testKeysGoBackWhileTheButtonsAreScrolledAway() async throws {
        let claims = DecisionKeyClaims()
        let card = IslandAttentionItem.ID.action(UUID())
        let host = NSHostingView(rootView: ScrollView {
            VStack(spacing: 0) {
                Color.clear.frame(height: 40)
                    .modifier(DecisionKeyClaim(id: card, isActive: true, claims: claims))
                Color.clear.frame(height: 900)
            }
        }.frame(width: 300, height: 200).environment(\.islandDecisionKeysLive, true))
        let window = NSWindow(contentRect: NSRect(x: -4_000, y: -4_000, width: 300, height: 200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        func settles(_ owner: IslandAttentionItem.ID?) async throws -> Bool {
            for _ in 0..<150 {
                host.layoutSubtreeIfNeeded()
                if claims.owner == owner { return true }
                try await Task.sleep(for: .milliseconds(10))
            }
            return false
        }
        func scrollView(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let started = try await settles(card)
        XCTAssertTrue(started)
        let list = try XCTUnwrap(scrollView(in: host))
        for (y, owner) in [(CGFloat(400), nil), (0, card)] as [(CGFloat, IslandAttentionItem.ID?)] {
            list.contentView.scroll(to: NSPoint(x: 0, y: y))
            list.reflectScrolledClipView(list.contentView)
            let moved = try await settles(owner)
            XCTAssertTrue(moved, "scrolled to \(y)")
        }
    }
}
