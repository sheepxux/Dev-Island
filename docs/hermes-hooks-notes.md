# Hermes Agent shell hooks — Preview contract

Reviewed 2026-09-25 against NousResearch/hermes-agent **0.21.5**, commit
[`749220ef0007f8d87bd1531f1c24b0fe93816385`](https://github.com/NousResearch/hermes-agent/tree/749220ef0007f8d87bd1531f1c24b0fe93816385).
This remains a source-backed Preview integration. On 2026-09-25, a real
Hermes Desktop running task was observed again after Dev Island restarted.
That bounded observation does not establish full lifecycle or native-approval
acceptance.

## Primary sources

All links are pinned to the reviewed commit:

- [`agent/shell_hooks.py`](https://github.com/NousResearch/hermes-agent/blob/749220ef0007f8d87bd1531f1c24b0fe93816385/agent/shell_hooks.py): config parsing, stdin envelope, POSIX command splitting, timeouts, consent, and observer responses.
- [`website/docs/user-guide/features/hooks.md`](https://github.com/NousResearch/hermes-agent/blob/749220ef0007f8d87bd1531f1c24b0fe93816385/website/docs/user-guide/features/hooks.md): event semantics, shell hooks, independent first-use consent.
- [`tests/tools/test_approval_hook_session_id.py`](https://github.com/NousResearch/hermes-agent/blob/749220ef0007f8d87bd1531f1c24b0fe93816385/tests/tools/test_approval_hook_session_id.py): approval `session_id` comes from bound observability context and can be absent on legacy paths.
- [`hermes_cli/hooks.py`](https://github.com/NousResearch/hermes-agent/blob/749220ef0007f8d87bd1531f1c24b0fe93816385/hermes_cli/hooks.py): `hermes hooks list` reports configured command pairs and vendor allowlist state.
- [`pyproject.toml`](https://github.com/NousResearch/hermes-agent/blob/749220ef0007f8d87bd1531f1c24b0fe93816385/pyproject.toml): version 0.21.5.

## Supported behavior

| Hook | Dev Island behavior |
| --- | --- |
| `on_session_start` | Running |
| `pre_llm_call` | Running at each turn |
| `pre_approval_request` | Generic approval attention; smart automatic decisions are ignored |
| `post_approval_response` | Resume observation of the running turn; smart automatic decisions are ignored |
| `on_session_end` | Completed, failed, or interrupted according to explicit outcome booleans; missing outcome stays ignored |
| `on_session_finalize` | Remove the session |

`pre_llm_call` is once per user turn, not a tool/streaming heartbeat. A restart
of Dev Island during a turn therefore needs a fresh native runtime snapshot
to recover a running card. For an exactly installed and individually consented
default-profile connection, a bounded one-shot probe at startup, wake or manual
retry queries `session.active_list` from the live Desktop backend. Process
identity and default-profile Desktop leases constrain discovery and session
matching; no historical row is promoted to live state. Only missing working
or starting rows are restored, with fixed labels and no recovery notification.
Waiting/idle rows, titles and previews are excluded. Hooks supersede recovery,
and shutdown, sleep, connection changes or a concurrent Hook invalidate an
unfinished read. This does not create or resume a Hermes conversation.

`on_session_end` means a **turn** ended, not that a session was deleted.
An approval carrying only `session_key`, an empty ID, or a malformed ID is
ignored: it cannot be joined safely to the lifecycle session. Raw commands,
error text, prompts, titles and conversation history never become task labels.
No tool gating, automatic approval, question answering, plan review, stop
control, or verified vendor session deep link is provided.

Jump back activates a running Hermes Desktop app using bundle identifier
`com.nousresearch.hermes`, verified in the installed Desktop 0.17.6 app.
This brings Desktop forward; it does not select the exact conversation.
A captured terminal host takes precedence for CLI sessions, and a running
terminal remains the fallback when Hermes Desktop is absent.

## Installation and activation

Only an explicit connection action adds the managed entries to the default
profile's `~/.hermes/config.yaml`. Custom `HERMES_HOME`, named profiles and
remote hosts are outside this installer's scope. Shell hooks may fire from
other Hermes surfaces using that same default profile; real CLI/TUI/gateway
acceptance remains pending.

Hermes runs POSIX argv splitting with `shell=False`, unlike vendors that
interpret the whole command in a shell. Each stable Dev Island definition
therefore uses a fixed `/bin/sh -c` argv; its script quotes `${HOME}` so a home
path containing spaces or shell metacharacters remains one executable path:

```text
/bin/sh -c '"${HOME}/Library/Application Support/island-app/bin/dev-island-hook" --route /hooks/hermes --event <event> --port 7824 || true'
```

The event is a descriptor constant. Vendor payload only enters stdin. The six
command strings remain unchanged, preserving Hermes' existing per-command
consents. For `/hooks/hermes`, the shared POSIX launcher runs the bundled native
payload helper with a hard two-second budget before sending only its filtered
output to the authenticated `127.0.0.1` listener with a separate two-second HTTP
deadline. It discards stdout and fails open. Each YAML hook retains `timeout: 5`.
Other connectors keep their existing launcher behavior. No synchronous decision
protocol is exposed to Hermes.

The App bundles `Contents/Helpers/IslandHookPayload`, a Foundation/Darwin
executable, and copies it to
`~/Library/Application Support/island-app/bin/dev-island-hermes-payload`.
The installed helper is current-user-owned, mode `0700`, and uses the shared
launcher's atomic write and no-link safety checks. It does not make network
requests or change Hermes configuration or native consent.

Hermes separately asks for first-use consent for each `(event, command)` pair.
Dev Island never changes `hooks_auto_accept`, `HERMES_ACCEPT_HOOKS`, or
`shell-hooks-allowlist.json`, and never starts Hermes to obtain consent.
Settings, Welcome and Support stay **Configured** until an authenticated,
decoded Hermes Hook reaches this app process. A receipt plus the exact current
configuration promotes the status to **Connected** and removes the repeated
setup prompt; it proves observed transport activity, not consent for all six
commands or complete lifecycle acceptance. Desktop recovery, history and other
Agents' receipts cannot supply that evidence. Successful install, update,
disconnect or a new listener cycle clears prior receipts. Delayed status
callbacks preserve receipts newer than that cycle boundary, and `.listening`
does not erase a new arrival. Reset also invalidates cached reporting health
and any earlier diagnostic read, including when no receipt existed yet.
The CLI, which has no in-process receipt,
remains **Configured**. The setup command is
`hermes --profile default --cli`: it opens the default profile in the classic
interactive terminal so Hermes can request consent for each managed command.
`hermes hooks list` is read-only and cannot complete that consent.
Hermes Desktop's non-TTY backend cannot show the first-use prompt and skips
unapproved hooks. After terminal consent, create a new Desktop session or
restart Desktop so a newly constructed agent registers the hooks. Installed
0.21.5 source at `ee5ee84a345204a3b1d6ef6ba1ab747e602867b9` additionally confirms
Desktop registration in `tui_gateway/server.py` and
non-TTY rejection in `agent/shell_hooks.py`. All six native consents were
completed in the local verification environment, and Desktop recovery was
observed on 2026-09-25; broader real lifecycle acceptance remains pending.
Safe mode, declined consent and an already-running process can prevent events
from firing even when the config is present.

Disconnect removes only exact owned blocks, using the same prepare-first,
compare-before-write and rollback mechanism as other connectors. Hermes
callbacks already registered in a running process can remain active until it
restarts. The vendor allowlist is preserved; deleting it is not required for
safe removal of the configuration entries.

## YAML and file safety

Yams is pinned to **6.2.2**, commit
[`a27b21e0c81c5bf42049b897a62aaf387e80f279`](https://github.com/jpsim/Yams/tree/a27b21e0c81c5bf42049b897a62aaf387e80f279),
with its MIT license and bundled CYaml parser. The full document is parsed
before and after edits; no object construction, script execution or vendor
configuration evaluation occurs. Parser errors are not surfaced with config
contents.

The editor preserves all bytes outside exact managed comment blocks. It
supports a normal top-level block `hooks:` mapping, two-space event keys and
four-space hook list items, and appends a mapping when no hooks key exists.
Existing user hook entries and unrelated `outbound`/`output_spill` sections
remain unchanged. It refuses duplicate keys, multiple documents, aliases,
anchors, custom tags, complex keys, flow/empty hook layouts requiring a
rewrite, edited/malformed managed blocks, or ambiguous ownership. Failure
leaves the file untouched rather than normalizing it. A marker-looking YAML
multiline scalar is never treated as an owned comment.

The Yams parser is retained through validation because its nodes hold weak
anchor references. Layout checks use parsed source marks and the original
lines; they do not rely on Yams 6.2.2's mapping/sequence style field. Config I/O
inherits `ManagedConfigFile` size, ownership, no-follow, single-link and
atomic compare-before-write checks. Aggregate diagnostics report only source,
display name and state.

## Data boundary

The native helper reads raw stdin only in memory, up to **32 MiB**, under a hard
**two-second** helper budget. It accepts a JSON object and emits a fresh object
of at most **16 KiB**, limited to:

- `hook_event_name`, matching the launcher's fixed `--event` argument;
- a valid `session_id` of at most 256 UTF-8 bytes, plus optional absolute `cwd`
  of at most 4,096 UTF-8 bytes;
- strict Boolean `extra.completed`, `extra.failed` and `extra.interrupted`;
- `extra.surface` only when its value is the fixed `smart` marker.

History, prompts, tool inputs, approval commands, titles, error strings and
other user/vendor text are excluded before transmission. A missing helper,
invalid input, overflow, timeout or helper failure produces **no request**;
the launcher never falls back to raw stdin. The helper makes no network
requests of its own. Only its successful filtered output is sent, with a separate
two-second HTTP deadline. The listener's existing **1 MiB** body limit is
unchanged. Inputs beyond the helper's bounds remain unobserved, so this is not
a claim of support for arbitrarily large histories.

The decoder normalizes only the same allowlisted identity and category fields.
Vendor text is neither persisted nor included in Support diagnostics. Existing
bounded terminal/tmux hints use the shared local launcher path.

## Verification and remaining acceptance

Hermetic tests cover event/approval normalization, rejected missing or invalid
IDs, smart-approval suppression, no invented turn success, Preview capability
and vendor consent, stable argv execution through the pinned POSIX splitting
contract with a metacharacter-containing fake HOME, YAML round trips,
idempotence, stale-port upgrade, malformed/edited/ambiguous config refusal,
symlink refusal, diagnostic states, and cross-format disconnect rollback.

The complete pinned official `cli-config.yaml.example` is retained only as a
test fixture at `IslandCoreTests/Fixtures/Hermes/config.yaml`, with its adjacent
upstream MIT notice. SHA-256:
`77bc4ae491f726e4af08470ecad4555bc2a0816c5ac3afd42adabf14577a54ff`.
A test installs, diagnoses, and uninstalls against all 122,075 original bytes
and requires exact restoration. The fixture does not enter the app bundle.

The 2026-09-25 local Desktop check established running-card recovery after an
island restart, with all six native Hook consents already present. Before
stable support, a disposable signed-in default-profile Hermes 0.21.5
environment must still verify a second turn, native Allow and Deny,
interrupted and failed turns, session exit, stopped-listener fail-open,
filtered long-history payload behavior and restart after disconnect. These
remaining real-agent checks are not replaced by fixture or argv tests.
