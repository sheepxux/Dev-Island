import AppKit
import Foundation

/// Selects a session's own tab in Terminal or Ghostty by Apple events, for
/// users who turned `TerminalAutomation` on and allowed it in macOS.
///
/// Everything sent to a terminal is in the two constant scripts below. They
/// read, for each tab, the terminal device (and in Ghostty the folder and
/// the terminal's id), and then select the one that is the session's. They
/// never read what a tab shows, never type into one and never run anything
/// in one. Values from a hook are passed to the scripts as parameters of an
/// Apple event and are never made part of script text.
enum TerminalAutomationNavigator {
    /// What is known about the session that could identify its tab.
    struct Session: Equatable {
        /// `/dev/ttys012`, or `nil` when the hook reported no terminal.
        var device: String?
        /// The session's folder, or `nil`.
        var workingDirectory: String?
    }

    /// One Ghostty terminal as its scripting dictionary reports it. `tty`
    /// is empty in a Ghostty that has no such property: the released 1.3.1
    /// does not, its development branch does.
    struct GhosttyTerminal: Equatable {
        var id: String
        var workingDirectory: String
        var tty: String
    }

    /// Finds the tab whose device is the session's, selects it, and brings
    /// its window to the front of Terminal's windows. The window is taken
    /// by its id first: references by position move once a window is raised.
    ///
    /// The timeout is for each question put to the terminal, and one that
    /// goes unanswered ends the script: a `try` that kept going would wait
    /// again for every further tab while the app's main thread stands still.
    static let terminalSource = """
    on focustab(wantedDevice)
    	tell application id "com.apple.Terminal"
    		with timeout of 1 second
    			repeat with aWindow in windows
    				set windowID to id of aWindow
    				set devices to {}
    				try
    					set devices to tty of every tab of aWindow
    				on error number errorNumber
    					if errorNumber is -1712 then error number -1712
    				end try
    				repeat with tabNumber from 1 to (count of devices)
    					if (item tabNumber of devices) is wantedDevice then
    						set theWindow to window id windowID
    						set selected of tab tabNumber of theWindow to true
    						if miniaturized of theWindow then set miniaturized of theWindow to false
    						set frontmost of theWindow to true
    						return true
    					end if
    				end repeat
    			end repeat
    		end timeout
    	end tell
    	return false
    end focustab
    """

    /// Lists each terminal's id, folder and device, and focuses one by id.
    /// Where Ghostty has no `tty` property (1.3.1 has none) the read fails
    /// and the device stays empty. Ghostty's `focus` also brings Ghostty
    /// forward.
    static let ghosttySource = """
    on listterminals()
    	set found to {}
    	tell application id "com.mitchellh.ghostty"
    		with timeout of 1 second
    			repeat with aTerminal in terminals
    				if (count of found) is greater than 511 then exit repeat
    				set theFolder to ""
    				set theDevice to ""
    				try
    					set theFolder to (working directory of aTerminal) as text
    				on error number errorNumber
    					if errorNumber is -1712 then error number -1712
    				end try
    				try
    					set theDevice to (tty of aTerminal) as text
    				on error number errorNumber
    					if errorNumber is -1712 then error number -1712
    				end try
    				set end of found to {(id of aTerminal) as text, theFolder, theDevice}
    			end repeat
    		end timeout
    	end tell
    	return found
    end listterminals

    on focusterminal(wantedID)
    	tell application id "com.mitchellh.ghostty"
    		with timeout of 1 second
    			focus (first terminal whose id is wantedID)
    		end timeout
    	end tell
    	return true
    end focusterminal
    """

    static let maximumGhosttyTerminals = 512

    /// What identifies `task`'s tab, or `nil` when nothing does. Inside
    /// tmux, GNU screen or Zellij nothing does: the device is the
    /// multiplexer's own, and the folder of the tab showing it is wherever
    /// the multiplexer was started.
    static func session(for task: AgentTask) -> Session? {
        guard task.jumpContext?.isInsideMultiplexer != true else { return nil }
        let device = task.jumpContext?.tty.flatMap(TerminalSessionLiveness.devicePath(forTTY:))
        let session = Session(device: device, workingDirectory: workingDirectory(of: task))
        return session.device == nil && session.workingDirectory == nil ? nil : session
    }

    /// The session's folder as a plain absolute path.
    static func workingDirectory(of task: AgentTask) -> String? {
        guard let url = URL(string: task.taskURL), url.isFileURL else { return nil }
        return normalizedDirectory(url.path)
    }

    /// One spelling for a folder however it was written: a path or a file
    /// URL, with or without a trailing slash.
    static func normalizedDirectory(_ raw: String) -> String? {
        var path = raw
        if raw.hasPrefix("file://"), let url = URL(string: raw), url.isFileURL { path = url.path }
        guard path.hasPrefix("/"), path.utf8.count <= 4_096,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        // The hook may report the physical folder and the terminal the one
        // the shell was told, or the other way round.
        let standard = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return standard.isEmpty ? nil : standard
    }

    /// The Ghostty terminal that is the session's, or `nil` when none or
    /// more than one could be.
    ///
    /// A device is exact. When Ghostty reports devices and none is the
    /// session's, the tab is gone, and a folder must not stand in for it.
    /// Only a Ghostty that reports no devices at all is matched by folder,
    /// and then only when exactly one terminal is in the session's folder
    /// and every terminal says where it is: one whose folder is unknown
    /// could be the session's own.
    ///
    /// A folder is still a guess. A session started in another folder than
    /// its tab's shell is in is not found, and a different tab that happens
    /// to be alone in the session's folder is selected.
    static func ghosttyTerminal(for session: Session, among terminals: [GhosttyTerminal]) -> String? {
        if terminals.contains(where: { !$0.tty.isEmpty }) {
            guard let device = session.device else { return nil }
            // Either spelling of a device: "/dev/ttys004" or "ttys004".
            let matches = terminals.filter { TerminalSessionLiveness.devicePath(forTTY: $0.tty) == device }
            return matches.count == 1 ? matches[0].id : nil
        }
        guard let directory = session.workingDirectory else { return nil }
        let folders = terminals.map { normalizedDirectory($0.workingDirectory) }
        guard !folders.contains(nil) else { return nil }
        let matches = zip(terminals, folders).filter { $0.1 == directory }
        return matches.count == 1 ? matches[0].0.id : nil
    }

    /// What `select` needs from the system, so the order of its steps can
    /// be checked without a terminal, a prompt or an Apple event.
    struct Environment {
        /// The current answer for a terminal process. Never prompts.
        var permission: (pid_t) async -> TerminalAutomation.Permission
        /// Lets macOS ask about a terminal, without waiting for the answer.
        var requestPermission: (pid_t) -> Void
        /// Whether that process still runs and is still that terminal.
        var isRunning: @MainActor (_ bundleIdentifier: String, _ processIdentifier: pid_t) -> Bool
        /// Calls one handler of one of the two scripts.
        var call: @MainActor (_ handler: String, _ parameters: [String], _ source: String,
                              _ bundleIdentifier: String, _ processIdentifier: pid_t) -> NSAppleEventDescriptor?

        @MainActor static let live = Environment(
            permission: { await TerminalAutomation.permission(forProcess: $0) },
            requestPermission: { TerminalAutomation.requestPermissionInBackground(forProcess: $0) },
            isRunning: { bundleIdentifier, processIdentifier in
                guard let live = NSRunningApplication(processIdentifier: processIdentifier) else { return false }
                return !live.isTerminated && live.bundleIdentifier == bundleIdentifier
            },
            call: { scripts.call($0, $1, source: $2, for: $3, process: $4) }
        )
    }

    /// Select the session's tab in the terminal that hosts it. `false` when
    /// the feature is off, not allowed, or the tab could not be told apart;
    /// the caller activates the app either way.
    ///
    /// Nothing is asked of macOS or of a terminal while the feature is off.
    @MainActor
    static func select(
        _ task: AgentTask,
        hostBundleIdentifier: String,
        hostProcessIdentifier: pid_t,
        isEnabled: Bool = TerminalAutomation.isEnabled,
        environment: Environment = .live,
        isCancelled: @escaping @Sendable () -> Bool
    ) async -> Bool {
        guard isEnabled, !isCancelled(),
              TerminalAutomation.supportedBundleIdentifiers.contains(hostBundleIdentifier),
              let session = session(for: task) else { return false }
        let isTerminal = hostBundleIdentifier == TerminalAutomation.terminalBundleIdentifier
        // Terminal tells its tabs apart by device only.
        if isTerminal, session.device == nil { return false }

        switch await environment.permission(hostProcessIdentifier) {
        case .granted:
            break
        case .undetermined:
            // The user turned this on but macOS has not asked about this
            // terminal yet. Let it ask, without holding up this jump.
            environment.requestPermission(hostProcessIdentifier)
            return false
        case .denied, .notRunning, .unknown:
            return false
        }
        // The script names the terminal by bundle identifier and would
        // start it if it had quit in the meantime.
        guard !isCancelled(), environment.isRunning(hostBundleIdentifier, hostProcessIdentifier) else { return false }

        if isTerminal {
            guard let device = session.device else { return false }
            return environment.call("focustab", [device], terminalSource, hostBundleIdentifier,
                                    hostProcessIdentifier)?.booleanValue == true
        }
        guard let rows = environment.call("listterminals", [], ghosttySource, hostBundleIdentifier,
                                          hostProcessIdentifier),
              let id = ghosttyTerminal(for: session, among: ghosttyTerminals(from: rows)),
              !isCancelled(), environment.isRunning(hostBundleIdentifier, hostProcessIdentifier) else { return false }
        return environment.call("focusterminal", [id], ghosttySource, hostBundleIdentifier,
                                hostProcessIdentifier) != nil
    }

    /// The rows `listterminals` returned: lists of three texts.
    static func ghosttyTerminals(from rows: NSAppleEventDescriptor) -> [GhosttyTerminal] {
        guard rows.numberOfItems > 0 else { return [] }
        return (1...min(rows.numberOfItems, maximumGhosttyTerminals)).compactMap { index in
            guard let row = rows.atIndex(index), row.numberOfItems == 3,
                  let id = row.atIndex(1)?.stringValue, !id.isEmpty, id.utf8.count <= 128 else { return nil }
            return GhosttyTerminal(id: id,
                                   workingDirectory: row.atIndex(2)?.stringValue ?? "",
                                   tty: row.atIndex(3)?.stringValue ?? "")
        }
    }

    @MainActor private static let scripts = Scripts()

    /// Compiled scripts, kept per terminal process: a script knows only the
    /// properties of the dictionary it was compiled against, and a terminal
    /// that was started again may be a newer version with one more.
    @MainActor
    final class Scripts {
        private var compiled: [String: NSAppleScript] = [:]

        func call(_ handler: String, _ parameters: [String], source: String,
                  for bundleIdentifier: String, process: pid_t) -> NSAppleEventDescriptor? {
            guard let script = script(source: source, for: bundleIdentifier, process: process) else { return nil }
            var error: NSDictionary?
            let result = script.executeAppleEvent(Self.event(handler, parameters), error: &error)
            return error == nil ? result : nil
        }

        private func script(source: String, for bundleIdentifier: String, process: pid_t) -> NSAppleScript? {
            let key = bundleIdentifier + "\n" + String(process)
            if let script = compiled[key] { return script }
            guard let script = NSAppleScript(source: source) else { return nil }
            var error: NSDictionary?
            guard script.compileAndReturnError(&error), error == nil else { return nil }
            compiled = compiled.filter { !$0.key.hasPrefix(bundleIdentifier + "\n") }
            compiled[key] = script
            return script
        }

        /// A call of one handler with text parameters. The parameters travel
        /// as data of the event; they are never compiled.
        static func event(_ handler: String, _ parameters: [String]) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(
                eventClass: fourCharacterCode("ascr"),   // kASAppleScriptSuite
                eventID: fourCharacterCode("psbr"),      // kASSubroutineEvent
                targetDescriptor: nil,
                returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID)
            )
            event.setDescriptor(NSAppleEventDescriptor(string: handler),
                                forKeyword: fourCharacterCode("snam"))   // keyASSubroutineName
            let list = NSAppleEventDescriptor.list()
            for (offset, parameter) in parameters.enumerated() {
                list.insert(NSAppleEventDescriptor(string: parameter), at: offset + 1)
            }
            event.setDescriptor(list, forKeyword: keyDirectObject)
            return event
        }

        private static func fourCharacterCode(_ text: String) -> FourCharCode {
            text.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
        }
    }
}
