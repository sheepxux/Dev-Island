import AppKit
import CoreServices
import Foundation

/// The opt-in that lets a task click select the session's own tab in
/// terminals that can only be asked through Apple events: Terminal and
/// Ghostty.
///
/// It is off until the user turns it on, and macOS then asks, once for each
/// terminal, whether Dev Island may control it. That consent is the
/// system's and is coarse: it covers everything the terminal's scripting
/// dictionary offers. Dev Island sends only what `TerminalAutomationNavigator`
/// contains, which reads each tab's device or folder to find the session's
/// tab and then selects it.
public enum TerminalAutomation {
    /// `UserDefaults` key, `false` when absent.
    public static let preferenceKey = "island.terminalTabAutomation"

    public static let terminalBundleIdentifier = "com.apple.Terminal"
    public static let ghosttyBundleIdentifier = "com.mitchellh.ghostty"
    /// Terminals whose tab can be selected this way, in display order.
    public static let supportedBundleIdentifiers = [terminalBundleIdentifier, ghosttyBundleIdentifier]

    public static var isEnabled: Bool { isEnabled(in: .standard) }

    /// Only a stored `true` turns it on.
    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool == true
    }

    public enum Permission: Equatable, Sendable {
        /// The user allowed Dev Island to control this terminal.
        case granted
        /// The user declined, or the build may not ask. Only System Settings
        /// can change it.
        case denied
        /// macOS has not asked yet; the next request shows its prompt.
        case undetermined
        /// The terminal is not running, so macOS has no answer to give.
        case notRunning
        /// The check failed or did not come back in time.
        case unknown

        init(status: OSStatus) {
            switch status {
            case noErr: self = .granted
            case OSStatus(errAEEventNotPermitted): self = .denied
            case OSStatus(errAEEventWouldRequireUserConsent): self = .undetermined
            case OSStatus(procNotFound): self = .notRunning
            default: self = .unknown
            }
        }
    }

    /// How long a check that must not prompt may take. The system call has
    /// been known to stall, and a jump must not wait on it: it answers in
    /// milliseconds or the jump goes on without a tab.
    static let checkTimeout: TimeInterval = 1

    /// The current answer for a running terminal. Never shows a prompt.
    public static func permission(forProcess processIdentifier: pid_t) async -> Permission {
        await determine(processIdentifier, askUserIfNeeded: false, timeout: checkTimeout)
    }

    /// The current answer for the running copy of a terminal, if any.
    @MainActor
    public static func permission(forBundleIdentifier bundleIdentifier: String) async -> Permission {
        guard let application = runningApplication(bundleIdentifier) else { return .notRunning }
        return await permission(forProcess: application.processIdentifier)
    }

    /// Ask macOS to ask the user, if it has not yet. Returns once the user
    /// has answered, which can be a long time, so nothing should wait on it
    /// that the user is waiting on.
    public static func requestPermission(forProcess processIdentifier: pid_t) async -> Permission {
        await determine(processIdentifier, askUserIfNeeded: true, timeout: nil)
    }

    /// Ask for every supported terminal that is running, one after another,
    /// so two prompts never compete. Used when the user turns the feature
    /// on. Returns once the user has answered each prompt, without holding
    /// the main thread meanwhile.
    @MainActor
    public static func requestPermissionForRunningTerminals() async {
        await requestPermission(
            forProcesses: supportedBundleIdentifiers.compactMap { runningApplication($0)?.processIdentifier },
            isEnabled: { isEnabled },
            request: { await requestPermission(forProcess: $0) }
        )
    }

    /// The preference is read again before each terminal: a user who turned
    /// the feature off while the first prompt was up is not asked about the
    /// next one.
    @MainActor
    static func requestPermission(
        forProcesses processes: [pid_t],
        isEnabled: () -> Bool,
        request: (pid_t) async -> Permission
    ) async {
        for process in processes {
            guard isEnabled() else { return }
            guard await prompts.begin(process) else { continue }
            _ = await request(process)
            await prompts.end(process)
        }
    }

    /// Ask once for one terminal without waiting for the answer.
    static func requestPermissionInBackground(forProcess processIdentifier: pid_t) {
        Task.detached(priority: .userInitiated) {
            guard await prompts.begin(processIdentifier) else { return }
            _ = await requestPermission(forProcess: processIdentifier)
            await prompts.end(processIdentifier)
        }
    }

    /// Where the user changes a decision already made.
    public static let systemSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
    )

    @MainActor
    static func runningApplication(_ bundleIdentifier: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { !$0.isTerminated }
    }

    // MARK: - The system call

    /// One prompt per terminal process at a time.
    private actor PromptLedger {
        private var inFlight: Set<pid_t> = []
        func begin(_ process: pid_t) -> Bool { inFlight.insert(process).inserted }
        func end(_ process: pid_t) { inFlight.remove(process) }
    }

    private static let prompts = PromptLedger()

    /// Runs the check on its own thread. With a timeout the caller gets
    /// `.unknown` when it passes, and the late answer is discarded.
    private static func determine(
        _ processIdentifier: pid_t,
        askUserIfNeeded: Bool,
        timeout: TimeInterval?
    ) async -> Permission {
        guard processIdentifier > 1 else { return .unknown }
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            Thread.detachNewThread {
                once.resume(Permission(status: status(processIdentifier, askUserIfNeeded: askUserIfNeeded)))
            }
            if let timeout {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                    once.resume(.unknown)
                }
            }
        }
    }

    private static func status(_ processIdentifier: pid_t, askUserIfNeeded: Bool) -> OSStatus {
        var process = processIdentifier
        var address = AEAddressDesc()
        guard AECreateDesc(DescType(typeKernelProcessID), &process, MemoryLayout<pid_t>.size, &address) == noErr else {
            return OSStatus(paramErr)
        }
        defer { AEDisposeDesc(&address) }
        return AEDeterminePermissionToAutomateTarget(&address, typeWildCard, typeWildCard, askUserIfNeeded)
    }

    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Permission, Never>?

        init(_ continuation: CheckedContinuation<Permission, Never>) {
            self.continuation = continuation
        }

        func resume(_ value: Permission) {
            let pending = lock.withLock { () -> CheckedContinuation<Permission, Never>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: value)
        }
    }
}
