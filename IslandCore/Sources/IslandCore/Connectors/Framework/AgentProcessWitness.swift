import Darwin
import Foundation

/// One process, told apart from a later one that happens to reuse its pid.
public struct AgentProcessIdentity: Hashable, Sendable {
    public let processIdentifier: Int32
    public let startSeconds: Int
    public let startMicroseconds: Int

    public init(processIdentifier: Int32, startSeconds: Int, startMicroseconds: Int) {
        self.processIdentifier = processIdentifier
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }
}

/// The Agent process behind a hook, kept as evidence that its session is
/// alive when its terminal no longer is.
///
/// A vacant terminal normally means the Agent is gone. It also describes an
/// Agent that outlived its tab: one started in the background and disowned,
/// or one that ignores the hangup. The managed launcher therefore reports
/// its parent process, and the liveness sweep leaves a session alone while
/// that process still exists.
///
/// The witness can only keep a session; it never ends one. If it cannot be
/// read, was a short-lived helper, or has exited, the terminal rule decides
/// exactly as it did before. Like the terminal check it is metadata-only:
/// process ids, short names and start times, never arguments or environment.
public enum AgentProcessWitness {
    struct Record: Equatable {
        let name: String
        let parent: Int32
        let startSeconds: Int
        let startMicroseconds: Int
    }

    /// The launcher's parent may be a shell the Agent started to run the
    /// hook, so the walk continues past shells, this many steps at most.
    static let maximumAncestors = 4

    public static func identity(forReportedParent raw: String?) -> AgentProcessIdentity? {
        identity(forReportedParent: raw, lookup: record(for:))
    }

    /// The nearest process at or above the reported one that is not a shell.
    static func identity(forReportedParent raw: String?, lookup: (Int32) -> Record?) -> AgentProcessIdentity? {
        guard var pid = processIdentifier(raw) else { return nil }
        for _ in 0..<maximumAncestors {
            guard let record = lookup(pid) else { return nil }
            if !TerminalSessionLiveness.shellProcessNames.contains(record.name) {
                return AgentProcessIdentity(processIdentifier: pid, startSeconds: record.startSeconds,
                                            startMicroseconds: record.startMicroseconds)
            }
            pid = record.parent
            guard pid > 1 else { return nil }
        }
        return nil
    }

    /// Still the same process, and not merely a pid that has been reused.
    public static func isAlive(_ identity: AgentProcessIdentity) -> Bool {
        isAlive(identity, lookup: record(for:))
    }

    static func isAlive(_ identity: AgentProcessIdentity, lookup: (Int32) -> Record?) -> Bool {
        guard let record = lookup(identity.processIdentifier) else { return false }
        return record.startSeconds == identity.startSeconds
            && record.startMicroseconds == identity.startMicroseconds
    }

    /// One to nine ASCII digits naming a process other than the kernel's
    /// first two; anything else is not a process id.
    static func processIdentifier(_ raw: String?) -> Int32? {
        guard let raw, (1...9).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
              let value = Int32(raw), value > 1 else { return nil }
        return value
    }

    /// `nil` for a process that does not exist or has finished and only
    /// waits to be reaped.
    static func record(for pid: Int32) -> Record? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0,
              size >= MemoryLayout<kinfo_proc>.stride,
              info.kp_proc.p_pid == pid,
              Int32(info.kp_proc.p_stat) != SZOMB else { return nil }
        let name = withUnsafePointer(to: info.kp_proc.p_comm) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
        let start = info.kp_proc.p_un.__p_starttime
        return Record(name: name, parent: info.kp_eproc.e_ppid,
                      startSeconds: Int(start.tv_sec), startMicroseconds: Int(start.tv_usec))
    }
}
