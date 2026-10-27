import XCTest
@testable import IslandCore
@testable import IslandAppLib

@MainActor
final class OpenClawQuestionPresentationTests: XCTestCase {
    func testSharedQueueKeepsOpenClawSessionSeparateFromSameCodexID() throws {
        let entry = try entry()
        let session = AgentTask(id: "same-session", source: "openclaw", title: "OpenClaw",
            status: .waiting, createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        let codex = AgentTask(id: "same-session", source: "codex", title: "Codex",
            status: .waiting, createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        let attention = IslandAttentionPresentation(tasks: [session, codex], requests: [],
                                                    nativeEntries: [entry], queue: .init())
        XCTAssertEqual(attention.count, 2)
        XCTAssertEqual(attention.items.first?.taskIdentity, session.identity)
        XCTAssertEqual(attention.representedTaskIDs, [session.identity])
        XCTAssertEqual(NativeQuestionListPresentation(entries: [entry]).representedTaskIDs, [session.identity])
        XCTAssertEqual(entry.group.islandSourceName, "OpenClaw")
    }

    func testUnsupportedQuestionStaysInNativeFallbackWithoutAnswerControl() throws {
        let entry = try entry(unsupported: true)
        let list = NativeQuestionListPresentation(entries: [entry])
        XCTAssertEqual(list.fallbackEntries.map(\.id), [entry.id])
        XCTAssertEqual(NativeQuestionListPresentation.label(for: entry), .nativeFallback)
        XCTAssertEqual(NativeQuestionPresentationSnapshot(entries: [entry]).pendingCount, 0)
    }

    private func entry(unsupported: Bool = false) throws -> CodexQuestionEntry {
        let coordinator = CodexQuestionCoordinator()
        let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "openclaw-local")
        coordinator.bind(epoch: binding.epoch)
        coordinator.setCapabilities(blocking: true, asynchronous: false)
        let group = CodexNativeQuestionGroup(id: "openclaw:question", hostID: "openclaw-local",
            conversationID: "same-session", turnID: "turn", sourceItemID: "question", kind: .blocking,
            questions: [.init(id: "q", header: "", prompt: "Choose a theme", options: [])],
            requestID: .string("question"), unsupportedReason: unsupported ? "native-only-question" : nil)
        coordinator.apply(snapshot: .init(hostID: group.hostID, conversationID: group.conversationID,
            revision: 1, binding: binding, groups: [group]))
        return try XCTUnwrap(coordinator.entries.first)
    }
}
