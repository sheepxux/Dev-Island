import XCTest
import UserNotifications
@testable import IslandAppLib

final class UsageNotificationTestRoutingTests: XCTestCase {
    func testTestMarkerAndNamespaceMustBothMatchBeforeCleanupOrRouting() {
        let id = UsageNotificationTestController.identifierPrefix + UUID().uuidString
        XCTAssertTrue(UsageNotificationTestRouting.matches(request(id: id, marker: true)))
        XCTAssertFalse(UsageNotificationTestRouting.matches(request(id: id, marker: false)))
        XCTAssertFalse(UsageNotificationTestRouting.matches(request(id: id, marker: "true")))
        XCTAssertFalse(UsageNotificationTestRouting.matches(request(id: id, marker: nil)))
        for otherID in ["task-waiting-codex:session", "usage-alert-window-exhausted", "pending-reminder-1", "completion-reminder-1"] {
            XCTAssertFalse(UsageNotificationTestRouting.matches(request(id: otherID, marker: true)),
                "Testing must never claim another notification category")
        }
    }

    private func request(id: String, marker: Any?) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        if let marker { content.userInfo = [UsageNotificationTestRouting.markerKey: marker] }
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }
}
