import Darwin
import Foundation

/// Whether the terminal a local session last reported from still runs
/// anything besides a shell.
///
/// Hooks fail open, and an Agent that is killed, crashes, or loses its
/// terminal tab never sends the event that ends its session. Without a
/// second signal the island would keep showing that session as running
/// until the day-long stale TTL. The terminal itself is that signal: the
/// managed launcher already reports the session's TTY for jump-back, and
/// the kernel knows which processes still have it as their controlling
/// terminal.
///
/// The check is metadata-only. It reads the device node's type and number
/// and the short process names attached to that terminal; it never opens
/// the terminal, reads its contents, or looks at arguments or environment.
/// Every doubt resolves to `.unknown`, which is never by itself a reason to
/// end a session. Neither is `.occupied`. For both, the only thing that can
/// still end the session is the Agent's own process having exited; see
/// `AgentProcessWitness`.
public enum TerminalSessionLiveness {
    public enum Verdict: Equatable, Sendable {
        /// Something other than a shell is attached to the terminal.
        case occupied
        /// The device is gone, or only shells waiting at a prompt remain.
        case vacant
        /// Could not tell. The terminal says nothing either way.
        case unknown
    }

    /// Names that mean a terminal has gone back to its prompt. An Agent,
    /// an editor, a build, or anything unrecognized keeps the terminal
    /// occupied, so an unusual shell errs toward keeping the session.
    static let shellProcessNames: Set<String> = [
        "login", "zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "csh", "nu",
    ]

    /// Upper bound on processes read for one terminal.
    static let maximumProcesses = 4_096

    /// Pure classification, separate from the kernel query so it is testable.
    static func verdict(processNames: [String]) -> Verdict {
        processNames.contains { !shellProcessNames.contains($0) } ? .occupied : .vacant
    }

    public static func verdict(forTTY tty: String) -> Verdict {
        guard let device = devicePath(forTTY: tty) else { return .unknown }
        var info = stat()
        guard lstat(device, &info) == 0 else { return errno == ENOENT ? .vacant : .unknown }
        guard (info.st_mode & S_IFMT) == S_IFCHR else { return .unknown }
        guard let names = processNames(onTerminalDevice: info.st_rdev) else { return .unknown }
        return verdict(processNames: names)
    }

    /// `ttys012` or `/dev/ttys012` only: a plain device name, never a path
    /// that could leave `/dev`.
    static func devicePath(forTTY tty: String) -> String? {
        var name = Substring(tty)
        if name.hasPrefix("/dev/") { name = name.dropFirst(5) }
        guard name.hasPrefix("tty"), name.utf8.count > 3, name.utf8.count <= 16,
              name.utf8.allSatisfy({ byte in
                  (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
              }) else { return nil }
        return "/dev/" + name
    }

    /// Short names of the live processes whose controlling terminal is
    /// `device`. `nil` when the kernel query fails or the list grew past the
    /// buffer between the sizing call and the read.
    static func processNames(onTerminalDevice device: dev_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_TTY, Int32(truncatingIfNeeded: device)]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0 else { return nil }
        guard size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        let capacity = min(size / stride + 16, maximumProcesses)
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * stride
        let status = processes.withUnsafeMutableBytes { buffer in
            sysctl(&mib, UInt32(mib.count), buffer.baseAddress, &size, nil, 0)
        }
        guard status == 0 else { return nil }
        return processes.prefix(size / stride).compactMap { process in
            // A zombie is a finished process waiting to be reaped.
            guard Int32(process.kp_proc.p_stat) != SZOMB else { return nil }
            return withUnsafePointer(to: process.kp_proc.p_comm) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
        }
    }
}
