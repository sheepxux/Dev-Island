import Darwin
import Foundation

@main
struct IslandHookPayloadMain {
    static let deadlineSeconds: UInt32 = 2

    static func main() {
        // The process owns this timer. _exit is async-signal-safe and bounds
        // stalled stdin, JSON parsing and a blocked stdout with one deadline.
        Darwin.signal(SIGALRM) { _ in Darwin._exit(EXIT_FAILURE) }
        Darwin.signal(SIGPIPE, SIG_IGN)
        var signals = sigset_t()
        sigemptyset(&signals)
        sigaddset(&signals, SIGALRM)
        sigprocmask(SIG_UNBLOCK, &signals, nil)
        Darwin.alarm(deadlineSeconds)

        let status = run(arguments: Array(CommandLine.arguments.dropFirst()))
        Darwin.alarm(0)
        Darwin._exit(status)
    }

    private static func run(arguments: [String]) -> Int32 {
        guard arguments.count == 2, arguments[0] == "--hermes-event",
              HermesHookPayload.Event(rawValue: arguments[1]) != nil,
              let input = readInput(),
              let output = HermesHookPayload.filter(input, event: arguments[1])
        else { return EXIT_FAILURE }

        let written = output.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(STDOUT_FILENO, base.advanced(by: offset), bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        return written ? EXIT_SUCCESS : EXIT_FAILURE
    }

    private static func readInput() -> Data? {
        var input = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = chunk.withUnsafeMutableBytes {
                Darwin.read(STDIN_FILENO, $0.baseAddress, $0.count)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            if count == 0 { return input }
            guard count <= HermesHookPayload.maximumInputBytes - input.count else { return nil }
            input.append(contentsOf: chunk.prefix(count))
        }
    }
}
