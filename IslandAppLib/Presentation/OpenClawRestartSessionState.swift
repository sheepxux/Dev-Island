import Foundation
import Observation
import IslandCore

/// In-flight state survives Settings windows. A validated installation receipt
/// restores only a waiting state after an App restart, never plugin activity.
@MainActor @Observable
final class OpenClawRestartSessionState {
    static let shared = OpenClawRestartSessionState(invalidateReceipt: OpenClawRestartReceipts.invalidate)
    @ObservationIgnored private let invalidateReceipt: () -> Void
    private var receiptRefreshID: UUID?
    private(set) var requestID: UUID?
    private(set) var result: OpenClawGatewayRestartResult?
    private(set) var isRequesting = false
    private(set) var connectionCheckID: UUID?
    private(set) var connectionCheckResult: OpenClawGatewayConnectionCheckResult?
    private(set) var isCheckingConnection = false

    /// Fixtures remain inert unless they explicitly inject a receipt store.
    init(invalidateReceipt: @escaping () -> Void = {}) {
        self.invalidateReceipt = invalidateReceipt
    }

    var isBusy: Bool { isRequesting || isCheckingConnection }

    var hasPendingRequest: Bool {
        isRequesting || result.map(OpenClawRestartPresentation.waitsForActivity) == true
    }

    @discardableResult
    func begin(id: UUID, hasCurrentPluginActivityAfterReset: Bool) -> Bool {
        // The caller must clear TaskStore's old activation evidence first.
        // A previously cached success must not resolve this new request.
        guard !hasPendingRequest, !isCheckingConnection, !hasCurrentPluginActivityAfterReset else { return false }
        receiptRefreshID = nil
        invalidateConnectionCheck()
        requestID = id
        result = nil
        isRequesting = true
        return true
    }

    func finish(id: UUID, result: OpenClawGatewayRestartResult,
                hasCurrentPluginActivityAfterReset: Bool) {
        guard requestID == id else { return }
        self.result = result
        isRequesting = false
        observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: hasCurrentPluginActivityAfterReset)
    }

    /// Read directly from the current TaskStore, never from a captured scan.
    /// Every request started after reset, so only later scoped current-plugin activity
    /// can clear it. Activity received before command return is also retained.
    func observeCurrentPluginActivity(hasCurrentPluginActivityAfterReset: Bool) {
        guard requestID != nil, hasCurrentPluginActivityAfterReset else { return }
        if !isRequesting {
            clearPendingRequest()
            invalidateConnectionCheck()
        }
    }

    func configurationChanged() {
        receiptRefreshID = nil
        invalidateReceipt()
        clearPendingRequest()
        invalidateConnectionCheck()
    }

    private func clearPendingRequest() {
        requestID = nil
        result = nil
        isRequesting = false
    }

    func beginReceiptRefresh(id: UUID = UUID()) -> UUID? {
        guard !isRequesting else { return nil }
        receiptRefreshID = id
        return id
    }

    /// The worker has already matched config, profile and all managed files.
    /// Use current activity, not an earlier captured TaskStore snapshot.
    func restoreReceipt(_ receipt: OpenClawRestartReceipt?, for id: UUID,
                        hasCurrentPluginActivity: Bool) {
        guard receiptRefreshID == id, !isRequesting else { return }
        receiptRefreshID = nil
        if hasCurrentPluginActivity {
            clearPendingRequest()
        } else if let receipt {
            requestID = receipt.requestID
            result = receipt.outcome == .accepted ? .requestAccepted : .timedOut
        } else if result.map(OpenClawRestartPresentation.waitsForActivity) == true {
            clearPendingRequest()
        }
    }

    func beginConnectionCheck(id: UUID) -> Bool {
        guard !isBusy else { return false }
        connectionCheckID = id
        connectionCheckResult = nil
        isCheckingConnection = true
        return true
    }

    func finishConnectionCheck(id: UUID, result: OpenClawGatewayConnectionCheckResult) {
        guard connectionCheckID == id, isCheckingConnection else { return }
        connectionCheckResult = result
        isCheckingConnection = false
        // Even a healthy Gateway says nothing about the pending restart or
        // loaded observer. Only current-plugin activity in this scope may resolve that state.
    }

    func invalidateConnectionCheck() {
        connectionCheckID = nil
        connectionCheckResult = nil
        isCheckingConnection = false
    }

    func connectionSetupUnavailable() {
        guard connectionCheckID != nil else { return }
        // A companion config refresh may finish before or after the check.
        // Keep its actionable result, while rejecting an older healthy reply.
        invalidateConnectionCheck()
        connectionCheckResult = .installationUnavailable
    }
}

enum OpenClawConnectionCheckPresentation {
    static func messageKey(_ result: OpenClawGatewayConnectionCheckResult) -> String {
        switch result {
        case .reachable:
            return "Gateway is reachable. Activity from the updated plugin is confirmed separately."
        case .installationUnavailable:
            return "Check the OpenClaw connection setup, then try again."
        case .executableUnavailable:
            return "OpenClaw could not be found. Open it to check your connection."
        case .unsupportedVersion:
            return "Check this OpenClaw version in its own app."
        case .authenticationUnavailable:
            return "Check authentication in OpenClaw, then try again."
        case .unconfirmed:
            return "Could not confirm Gateway availability. Check OpenClaw, then try again."
        }
    }
}
