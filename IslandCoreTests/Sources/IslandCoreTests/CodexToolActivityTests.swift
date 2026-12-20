import Foundation
import XCTest
@testable import IslandCore

/// Codex reports no tool calls through Hooks, so the island reads the step a
/// running turn is on from Codex's own session log. These pin what a record
/// may become (a short label) and what it may never carry along (output,
/// contents, diffs, MCP arguments, directories, obvious secrets).
final class CodexToolActivityTests: XCTestCase {
    private func arguments(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    // MARK: - Calls the CLI records when it issues them

    func testAShellCallShowsItsFirstLineAsItStarts() throws {
        let step = try XCTUnwrap(CodexToolActivity.started(functionCall: "exec_command", namespace: nil,
            arguments: arguments(["cmd": "swift test --filter AttentionFocusTests\necho done",
                                  "justification": "Run the tests?"])))
        XCTAssertEqual(step.tool, "Bash")
        XCTAssertEqual(step.subject, "swift test --filter AttentionFocusTests")
        XCTAssertEqual(step.stage, .started)
        XCTAssertNil(step.detail)
    }

    func testOnlyTheBuiltInShellCounts() {
        XCTAssertNil(CodexToolActivity.started(functionCall: "exec_command", namespace: "mcp__other",
            arguments: arguments(["cmd": "ls"])), "another namespace cannot impersonate the shell")
        XCTAssertNotNil(CodexToolActivity.started(functionCall: "exec_command", namespace: "functions",
            arguments: arguments(["cmd": "ls"])))
        XCTAssertNil(CodexToolActivity.started(functionCall: "spawn_agent", namespace: "collaboration",
            arguments: arguments(["message": "hello", "task_name": "x"])))
        XCTAssertNil(CodexToolActivity.started(functionCall: "exec_command", namespace: nil,
            arguments: arguments(["cmd": String(repeating: "a", count: CodexToolActivity.maximumArgumentBytes)])),
            "an oversized call is skipped, not parsed")
        XCTAssertNil(CodexToolActivity.started(functionCall: "exec_command", namespace: nil, arguments: "not json"))
    }

    func testAPatchNamesItsFirstFileAndCountsLinesWithoutKeepingThem() throws {
        let patch = """
        *** Begin Patch
        *** Update File: /Users/someone/Secret Project/Sources/TaskCard.swift
        @@
        -let old = 1
        +let new = 2
        +let more = 3
        *** End Patch
        """
        let step = try XCTUnwrap(CodexToolActivity.started(customToolCall: "apply_patch", input: patch))
        XCTAssertEqual(step.tool, "Edit")
        XCTAssertEqual(step.subject, "TaskCard.swift", "only the last path component is shown")
        XCTAssertEqual(step.detail, "+2 −1")
        let two = "*** Begin Patch\n*** Add File: a.swift\n+x\n*** Delete File: dir/b.swift\n*** End Patch"
        XCTAssertEqual(CodexToolActivity.started(customToolCall: "apply_patch", input: two)?.detail, "2 files")
        XCTAssertNil(CodexToolActivity.started(customToolCall: "exec", input: "tools.exec_command({})"),
                     "code-mode cells are not read")
    }

    func testAResultFinishesTheSameStepAndOnlySaysWhetherItWasInterrupted() throws {
        let started = try XCTUnwrap(CodexToolActivity.started(functionCall: "exec_command", namespace: nil,
            arguments: arguments(["cmd": "sleep 40"])))
        let finished = try XCTUnwrap(CodexToolActivity.finished(started, output: "Wall time: 143.2 seconds\nsecret output"))
        XCTAssertEqual(finished.subject, "sleep 40")
        XCTAssertEqual(finished.stage, .finished)
        XCTAssertNil(finished.detail, "output is never kept")
        let aborted = try XCTUnwrap(CodexToolActivity.finished(started, output: "Wall time: 143.2 seconds\naborted by user"))
        XCTAssertEqual(aborted.detail, "interrupted")
        let printed = try XCTUnwrap(CodexToolActivity.finished(started, output:
            "Chunk ID: 1a2b\nWall time: 0.0100 seconds\nProcess exited with code 0\nOutput:\nfinished(...) aborted by user\nDenied in Dev Island."))
        XCTAssertNil(printed.detail, "what a command printed can neither interrupt nor refuse it")
    }

    func testARefusedCallIsNoLongerAStep() throws {
        let started = try XCTUnwrap(CodexToolActivity.started(functionCall: "exec_command", namespace: nil,
            arguments: arguments(["cmd": "rm -rf build"])))
        // The wording Codex really uses for a Deny made in Dev Island: its own
        // failure to start the call, alone or as a failed script's error.
        let wrapped = #"exec_command failed for `/bin/zsh -lc "rm -rf build"`: CreateProcess { message: "Rejected(\"Denied in Dev Island.\")" }"#
        let reasoned = #"exec_command failed for `/bin/zsh -lc "rm -rf build"`: CreateProcess { message: "Rejected(\"Denied in Dev Island. The user said: not on main\")" }"#
        for refusal in ["Denied in Dev Island.", "Denied in Dev Island. The user said: not on main",
                        "exec command rejected by user", "Wall time: 0.0 seconds\nrejected by user",
                        "Permission request denied by user", wrapped, reasoned,
                        "Script failed\nWall time 0.4 seconds\nOutput:\nScript error:\n" + wrapped] {
            XCTAssertNil(CodexToolActivity.finished(started, output: refusal), refusal)
            XCTAssertEqual(CodexToolActivity.outcome(refusal), .refused, refusal)
        }
        XCTAssertEqual(CodexToolActivity.outcome([["type": "input_text", "text": wrapped]]), .refused,
                       "the current client writes the result as a list of text parts")
        XCTAssertEqual(CodexToolActivity.outcome([["type": "input_text", "text": "Wall time: 1 seconds\nOutput:\nok"]]), .ran)
        XCTAssertEqual(CodexToolActivity.outcome(
            "Chunk ID: 1\nWall time: 0.1 seconds\nProcess exited with code 0\nOutput:\nScript error:\n" + wrapped), .ran,
            "a command that printed the same words ran; only a failed script's error counts")
        XCTAssertEqual(CodexToolActivity.outcome(#"{"output":"aborted by user"}"#), .ran,
                       "a structured result is not read")
        XCTAssertTrue(CodexToolActivity.isRefused(item: ["type": "CommandExecution", "status": "declined"]))
        XCTAssertFalse(CodexToolActivity.isRefused(item: ["type": "CommandExecution", "status": "failed"]))
    }

    // MARK: - Steps the desktop app records once they finish

    func testCodexsOwnClassificationNamesTheStep() throws {
        func command(_ parsed: [[String: Any]], status: String = "completed") -> AgentToolActivity? {
            CodexToolActivity.finished(item: ["type": "CommandExecution", "status": status,
                "command": ["/bin/zsh", "-lc", "sed -n 1,80p Sources/App/TaskCard.swift"],
                "aggregated_output": "THE OUTPUT", "cwd": "/Users/someone/Secret Project",
                "parsed_cmd": parsed])
        }
        let read = try XCTUnwrap(command([["type": "read", "cmd": "sed", "name": "TaskCard.swift",
                                           "path": "/Users/someone/Secret Project/Sources/App/TaskCard.swift"]]))
        XCTAssertEqual(read.tool, "Read")
        XCTAssertEqual(read.subject, "TaskCard.swift")
        XCTAssertEqual(read.stage, .finished)
        let search = try XCTUnwrap(command([["type": "search", "cmd": "rg", "query": "currentActivity", "path": "."]]))
        XCTAssertEqual(search.tool, "Search")
        XCTAssertEqual(search.subject, "currentActivity")
        let list = try XCTUnwrap(command([["type": "list_files", "cmd": "ls", "path": "/Users/someone/Secret Project/Sources"]]))
        XCTAssertEqual(list.tool, "List")
        XCTAssertEqual(list.subject, "Sources")
        let shell = try XCTUnwrap(command([["type": "unknown", "cmd": "sed -n 1,80p Sources/App/TaskCard.swift"]]))
        XCTAssertEqual(shell.tool, "Bash")
        XCTAssertEqual(shell.subject, "sed -n 1,80p Sources/App/TaskCard.swift", "a login shell's script is the command")
        let mixed = try XCTUnwrap(command([["type": "read", "cmd": "cat", "name": "a.swift", "path": "a.swift"],
                                           ["type": "search", "cmd": "rg", "query": "x", "path": "."]]))
        XCTAssertEqual(mixed.tool, "Bash", "a command that mixes kinds shows as itself")
        XCTAssertEqual(command([["type": "unknown", "cmd": "false"]], status: "failed")?.detail, "failed")
        for step in [read, search, list, shell, mixed] {
            XCTAssertFalse([step.tool, step.subject ?? "", step.detail ?? ""].joined().contains("Secret Project"),
                           "no directory reaches the island")
            XCTAssertFalse((step.subject ?? "").contains("THE OUTPUT"))
        }
    }

    func testAnMCPCallShowsItsServerAndToolButNeverItsArguments() throws {
        let step = try XCTUnwrap(CodexToolActivity.finished(item: ["type": "McpToolCall",
            "server": "computer-use", "tool": "computer_batch",
            "arguments": ["text": "a private message"], "result": ["content": "RESULT"]]))
        XCTAssertEqual(step.tool, "computer-use: computer_batch")
        XCTAssertNil(step.subject)
        XCTAssertNil(step.detail)
        XCTAssertNil(CodexToolActivity.finished(item: ["type": "McpToolCall", "server": "has space", "tool": "x"]))
    }

    func testAFileChangeNamesItsFileAndCountsItsLines() throws {
        let one = try XCTUnwrap(CodexToolActivity.finished(item: ["type": "FileChange", "status": "completed",
            "changes": ["/Users/someone/Secret Project/b.swift": ["type": "update",
                "unified_diff": "--- a/b.swift\n+++ b/b.swift\n@@\n-old\n+new\n+newer"]]]))
        XCTAssertEqual(one.tool, "Edit")
        XCTAssertEqual(one.subject, "b.swift")
        XCTAssertEqual(one.detail, "+2 −1")
        let two = try XCTUnwrap(CodexToolActivity.finished(item: ["type": "FileChange",
            "changes": ["/p/z.swift": ["type": "add", "content": "x"], "/p/a.swift": ["type": "add", "content": "y"]]]))
        XCTAssertEqual(two.subject, "a.swift")
        XCTAssertEqual(two.detail, "2 files")
    }

    func testOtherItemsAreNotSteps() {
        for type in ["AgentMessage", "Reasoning", "UserMessage", "ImageView", "CollabAgentToolCall", "ContextCompaction"] {
            XCTAssertNil(CodexToolActivity.finished(item: ["type": type, "content": "text"]), type)
        }
    }

    // MARK: - Secrets

    func testASearchQueryIsMaskedLikeTheCommandItCameFrom() throws {
        let search = try XCTUnwrap(CodexToolActivity.finished(item: ["type": "CommandExecution", "status": "completed",
            "command": ["/bin/zsh", "-lc", "rg -n sk-proj-AbCdEf0123456789xyzQ ."],
            "parsed_cmd": [["type": "search", "cmd": "rg", "query": "sk-proj-AbCdEf0123456789xyzQ", "path": "."]]]))
        XCTAssertEqual(search.subject, "•••")
        let web = try XCTUnwrap(CodexToolActivity.finished(item: ["type": "WebSearch",
            "query": "status of OPENAI_API_KEY=abc123"]))
        XCTAssertEqual(web.subject, "status of OPENAI_API_KEY=•••")
    }

    func testACommandsObviousSecretsAreMaskedBeforeItIsShown() throws {
        let step = try XCTUnwrap(CodexToolActivity.started(functionCall: "exec_command", namespace: nil,
            arguments: arguments(["cmd": "GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123 gh api user"])))
        XCTAssertEqual(step.subject, "GITHUB_TOKEN=••• gh api user")
    }
}

/// Best effort, never a guarantee: values that look like credentials are
/// masked and the rest of the command stays readable.
final class CommandTextRedactionTests: XCTestCase {
    private func masked(_ line: String) -> String { CommandTextRedaction.redacted(line) }

    func testCredentialShapesAreMasked() {
        XCTAssertEqual(masked("OPENAI_API_KEY=abc123 python run.py"), "OPENAI_API_KEY=••• python run.py")
        XCTAssertEqual(masked("export DB_PASSWORD='hunter 2' && make"), "export DB_PASSWORD=••• && make")
        XCTAssertEqual(masked(#"curl -H "Authorization: Bearer abc.def" https://api.example.com"#),
                       #"curl -H "Authorization: Bearer •••" https://api.example.com"#)
        XCTAssertEqual(masked("curl -H 'X-Api-Key: 12345' https://api.example.com"),
                       "curl -H 'X-Api-Key: •••' https://api.example.com")
        XCTAssertEqual(masked("git clone https://me:s3cret@github.com/org/repo.git"),
                       "git clone https://me:•••@github.com/org/repo.git")
        XCTAssertEqual(masked("tool login --password=hunter2 --user me"), "tool login --password=••• --user me")
        XCTAssertEqual(masked("tool login --token abc123 --verbose"), "tool login --token ••• --verbose")
        XCTAssertEqual(masked("echo sk-proj-abcdefghijklmnop1234"), "echo •••")
        XCTAssertEqual(masked("echo github_pat_11ABCDEFG0123456789abcdef"), "echo •••")
        XCTAssertEqual(masked("aws configure set aws_access_key_id AKIAABCDEFGHIJKLMNOP"),
                       "aws configure set aws_access_key_id •••")
        XCTAssertEqual(masked("echo xoxb-1234567890-abcdefghij"), "echo •••")
        XCTAssertEqual(masked("echo glpat-abcdefghij0123456789"), "echo •••")
        XCTAssertEqual(masked("deploy " + String(repeating: "a1", count: 24)), "deploy •••",
                       "a long run of mixed letters and digits reads as a key")
        XCTAssertEqual(masked("redis-cli -u redis://:hunter2@localhost:6379/0 ping"),
                       "redis-cli -u redis://:•••@localhost:6379/0 ping", "a URL password without a user name")
        XCTAssertEqual(masked("doctl auth init --access-token dop_v1_abc123"), "doctl auth init --access-token •••")
        XCTAssertEqual(masked("deploy --admin-password hunter2 --host db"), "deploy --admin-password ••• --host db")
        XCTAssertEqual(masked("gpg --batch --passphrase hunter2 -d secrets.gpg"),
                       "gpg --batch --passphrase ••• -d secrets.gpg")
        XCTAssertEqual(masked("tool --secret-key abcd --api-token efgh"), "tool --secret-key ••• --api-token •••")
        XCTAssertEqual(masked(#"curl -d '{"email":"a@b.co","password":"hunter2"}' https://x.io/login"#),
                       #"curl -d '{"email":"a@b.co","password":"•••"}' https://x.io/login"#)
        XCTAssertEqual(masked(#"python -c "post(u, json={'api_key': 'k-123'})""#),
                       #"python -c "post(u, json={'api_key': '•••'})""#, "the value's own quotes stay")
        XCTAssertEqual(masked(#"curl -d "{\"username\":\"admin\",\"password\":\"hunter2\"}" http://localhost:8080/login"#),
                       #"curl -d "{\"username\":\"admin\",\"password\":\"•••\"}" http://localhost:8080/login"#,
                       "JSON inside a double-quoted argument")
        XCTAssertEqual(masked(#"python3 -c "requests.get(u, headers={'Authorization': 'Bearer abc123'})""#),
                       #"python3 -c "requests.get(u, headers={'Authorization': '•••'})""#)
        XCTAssertEqual(masked(#"python3 -c "requests.get(u, headers={'X-Api-Key': 'abc123'})""#),
                       #"python3 -c "requests.get(u, headers={'X-Api-Key': '•••'})""#)
        XCTAssertEqual(masked("curl -d 'password=hunter2&user=me' https://x.io/login"),
                       "curl -d 'password=•••&user=me' https://x.io/login")
        XCTAssertEqual(masked("curl 'https://api.example.com/v1?access_token=abc123&page=2'"),
                       "curl 'https://api.example.com/v1?access_token=•••&page=2'")
        XCTAssertEqual(masked(#"bash -c "export API_TOKEN=abc""#), #"bash -c "export API_TOKEN=•••""#,
                       "the quote that closes the surrounding string survives")
        XCTAssertEqual(masked("tool --access-token=abc123 run"), "tool --access-token=••• run")
        XCTAssertEqual(masked("PGPASSWORD=hunter2 psql -h db app"), "PGPASSWORD=••• psql -h db app")
        XCTAssertEqual(masked("AWS_SECRET_ACCESS_KEY=abc/def aws s3 ls"), "AWS_SECRET_ACCESS_KEY=••• aws s3 ls")
        XCTAssertEqual(masked(#"git commit -m "Add --token flag""#), #"git commit -m "Add --token •••""#,
                       "a flag named in prose is masked too: a word too many is the safe side")
        XCTAssertEqual(masked("curl -u admin:hunter2 http://localhost:8080/api/users"),
                       "curl -u admin:••• http://localhost:8080/api/users")
        XCTAssertEqual(masked(#"curl -u "deploy:Zq8wN2pLx7" https://ci.example.com/job"#),
                       #"curl -u "deploy:•••" https://ci.example.com/job"#)
        XCTAssertEqual(masked("mysql -uroot -pS3cretPass! appdb"), "mysql -uroot -p••• appdb")
        XCTAssertEqual(masked("sshpass -p hunter2 ssh me@host"), "sshpass -p ••• ssh me@host")
    }

    func testOrdinaryCommandsStayAsTheyAre() {
        for command in [
            "swift test --filter AttentionFocusTests",
            #"git commit -m "fix the card""#,
            #"rg -n "currentActivity" "/Volumes/T7 Shield/MacMini/Projects/Dev-Island""#,
            "sed -n 1,80p IslandAppLib/Views/NotchPanel/TaskCard.swift",
            "npm run build -- --mode production",
            "ls -la ~/Library/Application\\ Support",
            "echo " + String(repeating: "abcdefghij", count: 5),
            "npx jest --passWithNoTests",
            "llm --max-tokens 100 --token-budget 5",
            "git push -u origin main",
            "ssh -p 22 me@host",
            "mkdir -p build/out",
            "jq '.token' resp.json",
            "mysql -p appdb",
            "curl http://localhost:8080/path@x",
            "git log --author me",
            "psql --no-password -h localhost -U app appdb",
            "ansible-playbook site.yml --ask-become-pass -i hosts",
            "gh auth login --with-token < token.txt",
            #"llm --max-tokens=100 "hello""#,
            "git log --author=alice",
            "GIT_AUTHOR_NAME=Bot GIT_AUTHOR_EMAIL=bot@example.com git commit -m msg",
            "curl -fsSL https://get.example.com/install.sh | sh && docker run -u 1000:1000 img",
            "curl -s localhost:8080/health; docker exec -u 0:0 web ls",
            "mysqldump appdb > dump.sql && ssh -p2222 me@host",
            "mysql -e 'select 1' && cp -pr build dist",
            "MAX_TOKENS=100 python run.py",
            "BYPASS=1 make",
            "cd $OLDPWD",
            #"echo '{"max_tokens": 100}'"#,
            "docker run -u 1000:1000 img",
        ] {
            XCTAssertEqual(masked(command), command)
        }
    }

    func testOnlyABoundedPrefixIsScanned() {
        let long = String(repeating: "x ", count: 4_000)
        XCTAssertLessThanOrEqual(masked(long).utf8.count, CommandTextRedaction.maximumInputBytes)
    }

    func testClaudesCommandFallbackIsMaskedToo() throws {
        let step = try XCTUnwrap(ClaudeToolActivityPresentation.activity(toolName: "Bash",
            input: ClaudeToolInputSummary(command: "NPM_TOKEN=abc npm publish"), response: nil, stage: .started))
        XCTAssertEqual(step.subject, "NPM_TOKEN=••• npm publish")
        let described = try XCTUnwrap(ClaudeToolActivityPresentation.activity(toolName: "Bash",
            input: ClaudeToolInputSummary(command: "NPM_TOKEN=abc npm publish", description: "Publish the package"),
            response: nil, stage: .started))
        XCTAssertEqual(described.subject, "Publish the package", "Claude's own description still wins")
    }
}
