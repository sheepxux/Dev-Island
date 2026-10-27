import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class TaskNavigationCancellationTests: XCTestCase {
    func testCancelledRunnerNeverSpawnsAHelper() throws {
        let fixture = try NavigationProcessFixture()
        defer { fixture.cleanup() }
        let marker = fixture.directory.appendingPathComponent("spawned")
        let executable = try fixture.executable("#!/bin/sh\n/usr/bin/touch '\(marker.path)'\n")
        let cancellation = TaskNavigationCancellation()
        cancellation.cancel()

        XCTAssertNil(BoundedChildProcess.run(
            executableURL: executable, arguments: [], environment: [:],
            outputLimit: 128, timeout: 2, isCancelled: { cancellation.isCancelled }
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testCancellationAfterQueryDoesNotAdmitSelection() throws {
        let cancellation = TaskNavigationCancellation()
        var commands: [[String]] = []
        let result = TmuxSessionNavigator.selectOriginalPane(
            try context(), isCancelled: { cancellation.isCancelled }
        ) { arguments in
            commands.append(arguments)
            cancellation.cancel()
            return Data("@8\n".utf8)
        }
        XCTAssertFalse(result)
        XCTAssertEqual(commands.count, 1)
        XCTAssertTrue(commands[0].contains("display-message"))
    }

    func testCancellationDuringQueryReapsHelperWithoutStartingSelection() async throws {
        let fixture = try NavigationProcessFixture()
        defer { fixture.cleanup() }
        let pidFile = fixture.directory.appendingPathComponent("pid")
        let selected = fixture.directory.appendingPathComponent("selected")
        let executable = try fixture.executable("""
        #!/bin/sh
        case " $* " in
          *" display-message "*)
            trap '' TERM
            printf '%s\\n' "$$" > '\(pidFile.path)'
            while :; do :; done
            ;;
          *) /usr/bin/touch '\(selected.path)' ;;
        esac
        """)
        let cancellation = TaskNavigationCancellation()
        let context = try context()
        let operation = Task.detached {
            TmuxSessionNavigator.selectOriginalPane(
                context, executableOverride: executable.path, timeout: 10,
                isCancelled: { cancellation.isCancelled }
            )
        }
        defer { cancellation.cancel() }
        for _ in 0..<500 {
            if FileManager.default.fileExists(atPath: pidFile.path) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let pid = try XCTUnwrap(Int32(
            String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        ))
        let cancelledAt = Date()
        cancellation.cancel()
        let result = await operation.value
        XCTAssertFalse(result)
        XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 3,
                          "Cancellation must use process cleanup, not wait for the ten-second deadline")
        let probe = Darwin.kill(pid, 0)
        let probeError = errno
        XCTAssertEqual(probe, -1)
        XCTAssertEqual(probeError, ESRCH)
        XCTAssertFalse(FileManager.default.fileExists(atPath: selected.path))
    }

    @MainActor
    func testAwaitedPaneFailureStillActivatesHostOnlyAfterCompletion() async throws {
        let cancellation = TaskNavigationCancellation()
        let held = HeldPaneSelection()
        let task = try task()
        let host = SourceAppResolver.HostApplication(bundleIdentifier: "com.apple.Terminal", processIdentifier: 42)
        var activations: [SourceAppResolver.HostApplication] = []
        let operation = Task { @MainActor in
            await SourceAppResolver.activateAppAwaitingHandoff(
                for: task, cancellation: cancellation, runningApplications: [host],
                selectPane: { _, _ in await held.run() },
                activateHost: { activations.append($0); return true }
            )
        }
        await held.waitUntilStarted()
        XCTAssertTrue(activations.isEmpty)
        await held.resume(false)
        let result = await operation.value
        XCTAssertTrue(result, "A failed pane lookup keeps the existing app-activation fallback")
        XCTAssertEqual(activations, [host])
    }

    @MainActor
    func testCancelledSelectionCannotActivateEvenIfLateWorkerReportsSuccess() async throws {
        let cancellation = TaskNavigationCancellation()
        let held = HeldPaneSelection()
        let task = try task()
        var activations = 0
        let operation = Task { @MainActor in
            await SourceAppResolver.activateAppAwaitingHandoff(
                for: task, cancellation: cancellation,
                runningApplications: [.init(bundleIdentifier: "com.apple.Terminal", processIdentifier: 42)],
                selectPane: { _, _ in await held.run() },
                activateHost: { _ in activations += 1; return true }
            )
        }
        await held.waitUntilStarted()
        cancellation.cancel()
        await held.resume(true)
        let result = await operation.value
        XCTAssertFalse(result)
        XCTAssertEqual(activations, 0)
    }

    @MainActor
    func testPaneSuccessIsNotSuccessWhenActualHostActivationFails() async throws {
        let result = await SourceAppResolver.activateAppAwaitingHandoff(
            for: try task(), cancellation: TaskNavigationCancellation(),
            runningApplications: [.init(bundleIdentifier: "com.apple.Terminal", processIdentifier: 42)],
            selectPane: { _, _ in true }, activateHost: { _ in false }
        )
        XCTAssertFalse(result)
    }

    private func context() throws -> SessionJumpContext {
        try XCTUnwrap(SessionJumpContext(
            terminalProgram: "Apple_Terminal", tmuxEnvironment: "/tmp/synthetic-tmux,55,0", tmuxPane: "%3"
        ))
    }

    private func task() throws -> AgentTask {
        var task = AgentTask(id: "synthetic-session", source: "claude-code", title: "Synthetic", status: .running,
                             createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")
        task.jumpContext = try context()
        return task
    }
}

private actor HeldPaneSelection {
    private var completion: CheckedContinuation<Bool, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func run() async -> Bool {
        await withCheckedContinuation {
            completion = $0
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if completion != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func resume(_ result: Bool) {
        completion?.resume(returning: result)
        completion = nil
    }
}

private struct NavigationProcessFixture {
    let directory: URL

    init() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        directory = repository.appendingPathComponent(".build/navigation-process-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func executable(_ script: String) throws -> URL {
        let url = directory.appendingPathComponent("tmux")
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    func cleanup() { try? FileManager.default.removeItem(at: directory) }
}
