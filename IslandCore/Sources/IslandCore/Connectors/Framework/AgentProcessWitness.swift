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

/// The Agent process behind a hook, kept as evidence of whether its session
/// is alive when its terminal cannot say.
///
/// A vacant terminal normally means the Agent is gone. It also describes an
/// Agent that outlived its tab: one started in the background and disowned,
/// or one that ignores the hangup. The managed launcher therefore reports
/// its parent process, and the liveness sweep leaves a session alone while
/// that process still exists.
///
/// The opposite case needs the witness too. A terminal that is still in use
/// says nothing about an Agent that was killed in it: the prompt may keep a
/// helper running, or the user may have started something else in the tab.
/// There the Agent's own exit is the only evidence, and it is accepted only
/// from an **established** witness: a process that had already been running
/// for longer than any hook may take when a hook reported it. A helper
/// started to run one hook is never that old, so its exit ends nothing.
///
/// A witness that cannot be read never ends a session. Like the terminal
/// check this is metadata-only: process ids, short names and start times,
/// never arguments or environment.
public enum AgentProcessWitness {
    struct Record: Equatable {
        let name: String
        let parent: Int32
        let startSeconds: Int
        let startMicroseconds: Int
    }

    /// What the kernel says about a process once reported as the Agent's.
    public enum State: Equatable, Sendable {
        /// The same process is still running.
        case alive
        /// It has exited, or its pid now names another process.
        case gone
        /// The kernel could not be asked. Never a reason to end a session.
        case unknown
    }

    enum Lookup: Equatable {
        case found(Record)
        /// No such process, or one that has finished and only waits to be
        /// reaped.
        case absent
        /// The query itself failed.
        case failed
    }

    /// How long a process must already have been running, when a hook
    /// reported it, for its later exit to end a session. Longer than the
    /// longest hook, so nothing started to serve one hook can qualify.
    public static let establishedAge: TimeInterval = 120

    /// Whether the process was already `establishedAge` old at `reportedAt`.
    public static func isEstablished(_ identity: AgentProcessIdentity, reportedAt: Date) -> Bool {
        let started = TimeInterval(identity.startSeconds) + TimeInterval(identity.startMicroseconds) / 1_000_000
        let age = reportedAt.timeIntervalSince1970 - started
        return age.isFinite && age >= establishedAge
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

    /// Alive, gone, or not known. Unlike `isAlive`, this tells a process
    /// that has exited from a question the kernel did not answer.
    public static func state(of identity: AgentProcessIdentity) -> State {
        state(of: identity, lookup: lookup(_:))
    }

    static func state(of identity: AgentProcessIdentity, lookup: (Int32) -> Lookup) -> State {
        switch lookup(identity.processIdentifier) {
        case .failed:
            return .unknown
        case .absent:
            return .gone
        case .found(let record):
            return record.startSeconds == identity.startSeconds
                && record.startMicroseconds == identity.startMicroseconds ? .alive : .gone
        }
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
    /// waits to be reaped, and also when the kernel could not be asked.
    static func record(for pid: Int32) -> Record? {
        if case .found(let record) = lookup(pid) { return record }
        return nil
    }

    /// The kernel answers a query for a pid nobody has with success and no
    /// entry; only a failed call is `failed`.
    static func lookup(_ pid: Int32) -> Lookup {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else {
            return errno == ESRCH ? .absent : .failed
        }
        guard size > 0 else { return .absent }
        guard size >= MemoryLayout<kinfo_proc>.stride, info.kp_proc.p_pid == pid else { return .failed }
        guard Int32(info.kp_proc.p_stat) != SZOMB else { return .absent }
        let name = withUnsafePointer(to: info.kp_proc.p_comm) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
        let start = info.kp_proc.p_un.__p_starttime
        return .found(Record(name: name, parent: info.kp_eproc.e_ppid,
                             startSeconds: Int(start.tv_sec), startMicroseconds: Int(start.tv_usec)))
    }
}
