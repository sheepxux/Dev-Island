import CryptoKit
import Darwin
import Foundation

/// Reviewed local source runtime only. Unknown packages/install layouts remain
/// observe-only. No shell, git process, environment dump, or native RPC is used.
enum HermesNativeApprovalCompatibility {
    static let reviewedCommit = "8fe53200c7fcb65ef0650d6ede59b28d5cd761e9"
    static let mainHash = "5bb55fd789a92814f2dd5ed6f2c955b156a4513ba6eaae1095759d6c79f77a73"
    static let sourceHashes = [
        "tui_gateway/server.py": "1a6d3899dc27629eaba436a8b03e79d1e28a4d865e1e398c6010b4024ee46302",
        "tui_gateway/methods_prompt.py": "4041e5ecb55752b05ec65070e60225d1f5f8e065f9004abadd725ae1bc69fac3",
        "tui_gateway/methods_session.py": "eaeeaf9d7ea7a5012cf12de2c45346c0cab6a13051356292695c99a392bc7570",
        "tui_gateway/ws.py": "fca9b4f073820798fe5a13d821c83b6ee679476238899c0c12b93701e6b84a6f",
        "tools/approval.py": "166ba3a30d3606912b07aa5a585ee66e4730bb2caf2e9370eb357f1efd126a8d",
        "tools/approval_gateway_wait.py": "5b4233b2d0aff4ff70857e29a391978914937bf8ef294e4b1bfb4000997ed056",
        "hermes_cli/_launchers.py": "d6fc90ff21944378cd3c1a08467693e5e9ae920eeb617ca5fe9b6d1059d1335b",
        "hermes_cli/process_identity.py": "332876c66e006a9b057eb3d88432d6ca73e396ec2d40f2ea3c624447cb47d88f",
        "hermes_bootstrap.py": "c4ee07362ec5267da96ce842f51b70d6446e8ac608a6f437623f07b7779c8b44",
        "hermes_constants.py": "c4c05cf7b39676cad069bf924418cef7d37b4f11495a8e13f4b2e148f1b445fe",
        "hermes_cli/main.py": "cbf21b554e43e09375af9e05e9aec7437062c6239a39382ca527f64e9bd446ec",
    ]

    struct Launch: Equatable {
        let executable: String
        let arguments: [String]
        // Only these non-secret runtime selectors are retained from KERN_PROCARGS2.
        let home: String?
        let pythonPath: String?
        let pythonHome: String?
        let desktop: String?
        let overrideRoot: String?
        let runtimeRoot: String?
        let pythonSourceRoot: String?
    }

    static func supports(_ identity: HermesDesktopRuntimeProbe.Backend, home: URL) -> Bool {
        guard let process = information(identity.pid), process.pbi_uid == geteuid(),
              process.pbi_ruid == geteuid(),
              abs(startedAt(process) - identity.startedAt) < 0.001,
              let parent = information(Int32(process.pbi_ppid)), parent.pbi_uid == geteuid(),
              let path = executable(Int32(process.pbi_ppid)),
              path.hasSuffix("/Hermes.app/Contents/MacOS/Hermes"),
              let launch = launch(identity.pid), accepts(launch, home: home) else { return false }
        let package = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()
        struct Stamp: Decodable { let commit: String; let dirty: Bool }
        guard let stampBytes = read(package.appendingPathComponent("Resources/install-stamp.json"), maximum: 8_192),
              let stamp = try? JSONDecoder().decode(Stamp.self, from: stampBytes),
              stamp.commit == reviewedCommit, !stamp.dirty,
              matches(package.appendingPathComponent("Resources/app.asar.unpacked/dist/electron-main.mjs"),
                      hash: mainHash, olderThan: startedAt(parent), maximum: 4_194_304) else { return false }
        let source = home.appendingPathComponent(".hermes/hermes-agent")
        for (relative, hash) in sourceHashes {
            guard matches(source.appendingPathComponent(relative), hash: hash,
                          olderThan: identity.startedAt, maximum: 1_048_576) else { return false }
        }
        return information(identity.pid).map { $0.pbi_ppid == process.pbi_ppid && startedAt($0) == startedAt(process) } == true
    }

    static func accepts(_ launch: Launch, home: URL, installedPython: URL? = nil) -> Bool {
        let root = home.appendingPathComponent(".hermes").path
        let source = root + "/hermes-agent"
        let executable = URL(fileURLWithPath: launch.executable).resolvingSymlinksInPath().path
        let expected = URL(fileURLWithPath: source + "/venv/bin/python").resolvingSymlinksInPath().path
        let tail = ["--profile", "default", "serve", "--host", "127.0.0.1", "--port", "0"]
        guard launch.home == root, (launch.pythonHome ?? "").isEmpty, launch.desktop == "1",
              (launch.overrideRoot ?? "").isEmpty || launch.overrideRoot == source,
              (launch.runtimeRoot ?? "").isEmpty || launch.runtimeRoot == root + "/tools",
              (launch.pythonSourceRoot ?? "").isEmpty || launch.pythonSourceRoot == source else { return false }
        if executable == expected, launch.pythonPath == source,
           launch.arguments.dropFirst() == ["-m", "hermes_cli.main"] + tail { return true }
        // The ordinary installation launcher uses isolated store Python with
        // the exact official bootstrap. Never accept arbitrary `python -c`.
        guard (launch.pythonPath ?? "").isEmpty, let script = installedBootstrap(source: source),
              launch.arguments.dropFirst() == ["-I", "-c", script] + tail,
              let python = installedPython ?? installedInterpreter(home: home) else { return false }
        return executable == python.resolvingSymlinksInPath().path
    }

    static func installedBootstrap(source: String) -> String? {
        // Python repr uses this exact quoting for the supported install root.
        guard source.utf8.allSatisfy({ (32...126).contains($0) && $0 != 39 && $0 != 92 }) else { return nil }
        return #"""
        import os, re, sys
        os.environ.pop('PYTHONHOME', None)
        os.environ.pop('PYTHONPATH', None)
        sys.path.insert(0, '\#(source)')
        if sys.argv[1:2] == ['--print-runtime-command']: sys.dont_write_bytecode = True
        from hermes_constants import get_default_hermes_root
        os.environ['HERMES_HOME'] = os.environ.get('HERMES_HOME') or str(get_default_hermes_root())
        if sys.argv[1:2] == ['--print-runtime-command']:
            from pathlib import Path
            from hermes_cli._launchers import print_runtime_command
            print_runtime_command(Path('\#(source)'), sys.argv[2:])
            sys.exit(0)
        import hermes_bootstrap
        if sys.argv[1:2] == ['--run-module']:
            import runpy
            if len(sys.argv) < 3: sys.exit('hermes: --run-module needs a module')
            module = sys.argv.pop(2)
            del sys.argv[1]
            runpy.run_module(module, run_name='__main__', alter_sys=True)
            sys.exit(0)
        from hermes_cli.main import main
        sys.argv[0] = re.sub(r'(-script\.pyw|\.exe)?$', '', sys.argv[0])
        sys.exit(main())
        """# + "\n"
    }

    private static func installedInterpreter(home: URL) -> URL? {
        struct Facts: Decodable {
            struct Package: Decodable { let entry: String }
            struct Packages: Decodable { let python: Package }
            let packages: Packages
        }
        let store = home.appendingPathComponent(".hermes/tools")
        guard let bytes = read(store.appendingPathComponent("facts.json"), maximum: 262_144),
              let facts = try? JSONDecoder().decode(Facts.self, from: bytes),
              case let entry = facts.packages.python.entry, entry.hasPrefix("python-"), entry.utf8.count <= 128,
              entry.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || [43, 45, 46, 95].contains($0) }) else { return nil }
        return store.appendingPathComponent(entry).appendingPathComponent("bin/python3")
    }

    static func parseLaunch(_ data: Data) -> Launch? {
        guard data.count >= 8, data.count <= 1_048_576 else { return nil }
        let count = data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard (1...64).contains(count) else { return nil }
        let bytes = Array(data)
        var cursor = 4
        func take() -> String? {
            let start = cursor
            while cursor < bytes.count, bytes[cursor] != 0 { cursor += 1 }
            guard cursor < bytes.count, cursor - start <= 16_384,
                  let value = String(bytes: bytes[start..<cursor], encoding: .utf8) else { return nil }
            cursor += 1
            return value
        }
        guard let executable = take(), !executable.isEmpty else { return nil }
        while cursor < bytes.count, bytes[cursor] == 0 { cursor += 1 }
        var args: [String] = []
        for _ in 0..<count { guard let value = take() else { return nil }; args.append(value) }
        let wanted: Set<String> = ["HERMES_HOME", "PYTHONPATH", "PYTHONHOME", "HERMES_DESKTOP", "HERMES_DESKTOP_HERMES_ROOT", "HERMES_RUNTIME_DIR", "HERMES_PYTHON_SRC_ROOT"]
        var selected: [String: String] = [:]
        while cursor < bytes.count, bytes[cursor] != 0 {
            guard let item = take(), let split = item.firstIndex(of: "=") else { return nil }
            let name = String(item[..<split])
            if wanted.contains(name) {
                guard selected[name] == nil else { return nil }
                selected[name] = String(item[item.index(after: split)...])
            }
        }
        return Launch(executable: executable, arguments: args, home: selected["HERMES_HOME"],
                      pythonPath: selected["PYTHONPATH"], pythonHome: selected["PYTHONHOME"],
                      desktop: selected["HERMES_DESKTOP"], overrideRoot: selected["HERMES_DESKTOP_HERMES_ROOT"],
                      runtimeRoot: selected["HERMES_RUNTIME_DIR"], pythonSourceRoot: selected["HERMES_PYTHON_SRC_ROOT"])
    }

    private static func launch(_ pid: Int32) -> Launch? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, (8...1_048_576).contains(size) else { return nil }
        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
        guard result == 0, size <= data.count else { return nil }
        data.count = size
        return parseLaunch(data)
    }

    private static func information(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }
    private static func executable(_ pid: Int32) -> String? {
        var value = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &value, UInt32(value.count)) > 0 else { return nil }
        return String(cString: value)
    }
    private static func startedAt(_ info: proc_bsdinfo) -> Double {
        Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }
    private static func read(_ url: URL, maximum: Int) -> Data? {
        try? ManagedConfigFile.snapshotIfExists(at: url, maximumBytes: maximum)?.data
    }
    private static func matches(_ url: URL, hash: String, olderThan start: Double, maximum: Int) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate, modified.timeIntervalSince1970 <= start,
              let bytes = read(url, maximum: maximum) else { return false }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == hash
    }
}
