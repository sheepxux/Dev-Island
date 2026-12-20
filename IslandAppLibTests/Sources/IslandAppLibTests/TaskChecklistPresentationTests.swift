import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

final class TaskChecklistPresentationTests: XCTestCase {
    private func checklist(_ steps: [(String, CodexTaskChecklist.Status)]) throws -> CodexTaskChecklist {
        try XCTUnwrap(CodexTaskChecklist(taskIdentity: .init(source: "codex", id: "session"), turnID: "turn",
            steps: steps.compactMap { CodexTaskChecklist.Step(text: $0.0, status: $0.1) }, updatedAt: .now))
    }

    func testPreviewPrioritizesCurrentWorkWithoutInventingACompletedStep() throws {
        let value = try checklist([("Done", .completed), ("Next", .pending), ("Current", .inProgress)])
        XCTAssertEqual(TaskChecklistPresentation.preview(value), "Current")
        XCTAssertEqual(TaskChecklistPresentation.preview(try checklist([("Next", .pending)])), "Next")
        XCTAssertNil(TaskChecklistPresentation.preview(try checklist([("Done", .completed)])))
    }

    func testProgressAndStepStatesAreLocalized() throws {
        let value = try checklist([("Done", .completed), ("Next", .pending)])
        XCTAssertEqual(TaskChecklistPresentation.progress(value, language: .english), "1 of 2 complete")
        XCTAssertEqual(TaskChecklistPresentation.progress(value, language: .simplifiedChinese), "已完成 1 / 2")
        XCTAssertEqual(TaskChecklistPresentation.status(.pending, language: .english), "Pending")
        XCTAssertEqual(TaskChecklistPresentation.status(.inProgress, language: .simplifiedChinese), "进行中")
    }

    func testTruncatedStepAndCollapsedPreviewDiscloseCutoffLocally() throws {
        let value = try checklist([(String(repeating: "Synthetic bounded text. ", count: 30), .inProgress)])
        let step = value.steps[0]
        XCTAssertTrue(step.isTruncated)
        XCTAssertEqual(TaskChecklistPresentation.displayText(step), step.text + "…")
        XCTAssertEqual(TaskChecklistPresentation.preview(value), step.text + "…")
        let complete = try XCTUnwrap(CodexTaskChecklist.Step(text: "Complete text", status: .pending))
        XCTAssertEqual(TaskChecklistPresentation.displayText(complete), "Complete text")
    }
}
