import Foundation

/// Deterministic continuous time: fake waits advance only when a test releases
/// them, so global read spacing and the two-hour deadline are both observable.
final class HermesSamplerTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock().now

    func now() -> ContinuousClock.Instant {
        lock.lock()
        defer { lock.unlock() }
        return instant
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        instant = instant.advanced(by: .seconds(seconds))
        lock.unlock()
    }
}
