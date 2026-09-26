import XCTest
@testable import IslandAppLib
import IslandCore

final class OnboardingLiveSignalTests: XCTestCase {
    private let listeners: [LocalHookServiceStatus] = [
        .listening, .starting, .retrying(attempt: 1, limit: 5), .stopped, .unavailable,
    ]

    func testReceiptCannotOverrideMissingConfigurationOrVendorAuthorization() {
        let states: [(LocalAgentHookConnectionState?, OnboardingConnectionVerification)] = [
            (nil, .checking),
            (.disconnected, .notConnected),
            (.updateRequired, .needsUpdate),
            (.configured, .needsAuthorization),
        ]
        for (state, expected) in states {
            for listener in listeners {
                for received in [false, true] {
                    XCTAssertEqual(OnboardingConnectionVerification.resolve(
                        state: state,
                        listener: listener,
                        hasReceivedActivity: received
                    ), expected)
                }
            }
        }
    }

    func testReadyConnectionWaitsUntilRealActivityIsReceived() {
        XCTAssertEqual(OnboardingConnectionVerification.resolve(
            state: .connected, listener: .listening, hasReceivedActivity: false
        ), .waitingForActivity)
        XCTAssertEqual(OnboardingConnectionVerification.resolve(
            state: .connected, listener: .listening, hasReceivedActivity: true
        ), .activityReceived)
    }

    func testReceiptCannotOverrideListenerStartupOrFailure() {
        let statuses: [(LocalHookServiceStatus, OnboardingConnectionVerification)] = [
            (.starting, .listenerStarting),
            (.retrying(attempt: 1, limit: 5), .listenerStarting),
            (.stopped, .listenerUnavailable),
            (.unavailable, .listenerUnavailable),
        ]
        for (listener, expected) in statuses {
            for received in [false, true] {
                XCTAssertEqual(OnboardingConnectionVerification.resolve(
                    state: .connected,
                    listener: listener,
                    hasReceivedActivity: received
                ), expected)
            }
        }
    }

    func testConnectionStatesHaveDistinctStatusKeys() {
        let keys: [(OnboardingConnectionVerification, String)] = [
            (.checking, "Checking…"),
            (.notConnected, "Not connected"),
            (.needsUpdate, "Needs update"),
            (.needsAuthorization, "Needs authorization"),
            (.listenerStarting, "The local listener is starting…"),
            (.listenerUnavailable, "Local listener unavailable"),
            (.waitingForActivity, "Waiting for activity"),
            (.activityReceived, "Activity received"),
        ]
        for (state, expected) in keys {
            XCTAssertEqual(state.statusKey, expected)
        }
    }

    func testFinishingWithoutExplicitNotificationSelectionNeverRequestsAuthorization() {
        for attention in [false, true] {
            for completions in [false, true] {
                XCTAssertFalse(OnboardingCompletionPolicy.requestsNotificationAuthorization(
                    userSelectedNotifications: false,
                    attentionRequired: attention,
                    completions: completions
                ))
            }
        }
    }

    func testExplicitNotificationSelectionRequestsOnlyEnabledCategories() {
        for (attention, completions) in [(true, false), (false, true), (true, true)] {
            XCTAssertTrue(OnboardingCompletionPolicy.requestsNotificationAuthorization(
                userSelectedNotifications: true,
                attentionRequired: attention,
                completions: completions
            ))
        }
    }

    func testIslandOnlySelectionDoesNotRequestNotificationAuthorization() {
        XCTAssertFalse(OnboardingCompletionPolicy.requestsNotificationAuthorization(
            userSelectedNotifications: true,
            attentionRequired: false,
            completions: false
        ))
    }
}
