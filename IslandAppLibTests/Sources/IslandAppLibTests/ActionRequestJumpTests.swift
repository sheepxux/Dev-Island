import AppKit
import SwiftUI
import XCTest
@testable import IslandAppLib
@testable import IslandCore

/// Contract v7.2.88: a waiting request's card offers the way to its session
/// beside the time left, as Vibe Island's card does. The keys are covered in
/// `ActionRequestKeyboardContractTests`; here the card is drawn.
@MainActor
final class ActionRequestJumpTests: XCTestCase {
    func testTheArrowIsDrawnBesideTheCountdownOnlyWhenThereIsASessionToGoTo() throws {
        let with = try render(onOpenSession: {})
        let without = try render(onOpenSession: nil)
        XCTAssertEqual(with.width, without.width)
        XCTAssertEqual(with.height, without.height, "the arrow never makes the card taller")
        guard with.height == without.height, with.width == without.width else { return }

        let scale = CGFloat(with.width) / cardWidth
        let headerBottom = Int(40 * scale)
        let trailing = Int((cardWidth - 70) * scale)
        XCTAssertGreaterThan(
            differingPixels(with, without, x: trailing..<with.width, y: 0..<headerBottom), 40,
            "the header line ends in the arrow")
        XCTAssertEqual(
            differingPixels(with, without, x: 0..<with.width, y: headerBottom..<with.height), 0,
            "nothing under the header moves")
        XCTAssertEqual(
            differingPixels(with, without, x: 0..<Int(200 * scale), y: 0..<headerBottom), 0,
            "the label, Agent and session stay where they were")
    }

    func testTheButtonIsNamedInBothLanguages() {
        for language in [DevIslandLanguage.english, .simplifiedChinese] {
            XCTAssertFalse(L10n.string("Go to session", language: language).isEmpty)
        }
        XCTAssertEqual(L10n.string("Go to session", language: .simplifiedChinese), "前往会话")
    }

    // MARK: - Helpers

    private let cardWidth: CGFloat = 420
    private var fixedNow: Date { Date(timeIntervalSince1970: 1_787_700_000) }

    private func render(onOpenSession: (() -> Void)?) throws -> CGImage {
        let request = AgentActionRequest(
            source: "claude-code", sessionId: "jump", kind: .permission,
            title: "Allow shell command?", message: "Claude wants to run the tests.",
            detail: "swift test", createdAt: fixedNow, timeout: 90)
        let card = ActionRequestSurface(
            request: request, now: fixedNow, isLive: false, onDecision: { _ in }, onOpenSession: onOpenSession)
            .frame(width: cardWidth)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        return try XCTUnwrap(renderer.cgImage)
    }

    private func differingPixels(_ a: CGImage, _ b: CGImage, x: Range<Int>, y: Range<Int>) -> Int {
        let pa = pixels(a), pb = pixels(b)
        var count = 0
        for row in y {
            for column in x {
                let i = (row * a.width + column) * 4
                let delta = (0..<3).map { abs(Int(pa[i + $0]) - Int(pb[i + $0])) }.max() ?? 0
                if delta > 24 { count += 1 }
            }
        }
        return count
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data
    }
}
