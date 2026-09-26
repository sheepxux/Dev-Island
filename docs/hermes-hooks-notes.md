# Hermes Agent shell hooks — Preview contract

Reviewed 2026-09-25 against NousResearch/hermes-agent **0.21.5**, commit
[`749220ef0007f8d87bd1531f1c24b0fe93816385`](https://github.com/NousResearch/hermes-agent/tree/749220ef0007f8d87bd1531f1c24b0fe93816385).
This remains a Preview integration. Bounded local Desktop acceptance on
2026-09-26 verified repeated turns, native Stop, concurrent recovery after an
island restart, native Deny and Run once, stopped-listener fail-open, and removal
after native session close. Separate isolated native-runtime checks exercised
large history and reproduced missing terminal Hooks on provider failures. The
candidate fix subsequently passed bounded failure/recovery checks in a separate
T7 Desktop instance; the user's daily Hermes installation remains unpatched.
The exact evidence and remaining checks are listed below; this does not establish
full lifecycle or release readiness.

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
completed in the local verification environment. Desktop recovery was observed
on 2026-09-25; the additional bounded 2026-09-26 acceptance is recorded below.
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

The 2026-09-26 local check used two independent synthetic QA conversations for
lifecycle checks and a third for stopped-listener behavior, all in the default
profile. Hermes Desktop displayed `v0.21.5+2291 (+1)`. This is the
observed UI version, not an assertion that the vendor checkout's current HEAD
was loaded by the running process; the reviewed source pin above is unchanged.
All six native Hook consents were already present.

| Real Desktop check | Observed result |
| --- | --- |
| First and second user turns | Fixed synthetic reply, then a second Running → Completed transition |
| Native Stop | Running → completed with `Interrupted` phase |
| Two concurrent conversations and island restart | Normal island exit and launch of the same T7 build restored both Running cards with fixed Hermes Agent labels |
| Independent termination | Stopping QA A left QA B Running; QA B later completed normally |
| Native Deny and Run once | Each request showed native human confirmation and island Waiting/approval attention, then resumed Running and Completed after its decision |
| Native session close | Exact QA-only `session.close` returned `closed: true` for QA A and B; GUI card counts fell 4 → 3 → 2, preserving stored history |
| Stopped-listener fail-open and idle recovery exclusion | With port 7824 confirmed unbound before and after its turn, new QA C completed its fixed reply; after the island restarted, QA C had no task row and no live card |

Native close emits an interrupted `on_session_end` before `on_session_finalize`.
The retained QA A/B rows therefore ended as completed/Interrupted before their live
cards were removed; history preservation does not mean preserving the earlier
Completed phase.

The two approval requests used the same newly created T7 QA script that prints
a fixed marker. The existing Smart policy naturally escalated these requests to human
confirmation; no policy was changed. Deny left its script at `0600`; Run once
executed only the fixed-marker script successfully. These are human-decision
checks, not acceptance of smart automatic-decision suppression. A denied tool
followed by a normally completed turn is not a failed-turn test. Decisions and
Stop remained in Hermes, not in Dev Island. Configuration and native-consent
fingerprints were unchanged. Pure-text QA turns requested no tools or external
delivery; the approval probes performed only the described local script action.

Sanitized evidence is in T7
`CodexFiles/DevIsland-Optimization/qa/hermes-native-live-20260926/`.
The stopped-listener check (`listener-off.json`) covers connection refusal,
not a blackhole timeout. After the final island restart, only the two original
Codex cards remained: idle QA C was not restored as Running. QA C was then closed
by exact native `session.close` (`closed: true`), preserving history and leaving
the two-card GUI unchanged. All three QA sessions were closed.

An additional synthetic stdin check of the installed helper, whose SHA matched
the running app's bundled helper, reduced 2,097,465 bytes to 184 bytes containing
only event/session/cwd fields, excluding the prompt/history sentinels (exit 0;
`installed-large-payload.json`). It made no HTTP request and is not a native
Desktop long-history test.

No large history was submitted in this Desktop check. The isolated runtime check
below separately exercises history-bearing `pre_llm_call` without a remote model.

## Isolated native runtime and provider-failure candidate (2026-09-26)

The isolated check loads the installed vendor checkout at commit
`8fe53200c7fcb65ef0650d6ede59b28d5cd761e9`; this is a separate test baseline and
does not replace the reviewed source pin or identify the running Desktop code.
Its real `AIAgent.run_conversation` sends synthetic input only to an exact random
loopback provider. A clean T7 home/config/cache, empty toolset, disabled memory
and background review, and network/file/subprocess guards keep the test separate
from user sessions and credentials. No shell-hook consent or allowlist is changed.

A test-only in-process observer receives native lifecycle callbacks, invokes the
unchanged native shell serializer, and passes its stdin to the existing packaged
`IslandHookPayload`. The original large-history case reduced a **2,098,011-byte**
native `pre_llm_call` payload to **228 bytes** and completed normally. Raw history
and request bodies are not retained; filtered envelopes contain no test prompt,
history or provider-error text. This exercises the engine, serializer and helper,
not Desktop Hook registration, launcher transport or a live island HTTP request.

HTTP 400 and repeated HTTP 500 failures return `failed=true` before
`finalize_turn`, omitting `on_session_end`. The unchanged production Swift
`HermesEvent` decoder therefore sees only Running. An earlier HTTP 500 fixture
used an `invalid_request_error` body and was treated as non-retryable; separate
`server_error` fixtures cover actual retry exhaustion. Original failing results
are preserved, not promoted to passing acceptance.

The T7-only `candidate-native-api-end.patch` adds a native terminal Hook at that
specific API retry-loop return when `failed is True`, preserving
`_persist_disabled` suppression and using a fixed reason without raw error text.
Candidate HTTP 400 and exhausted HTTP 500 envelopes normalize as Running → Failed;
ordinary success, large history and HTTP 500 → 200 recovery each have exactly one
Completed end. Both successful and failed persistence-disabled turns emit no
Hooks. The production decoder is compiled from unchanged repository sources;
neither production app code nor the installed Hermes source is patched.

Evidence, source hashes, the candidate patch and receiver results are in T7
`CodexFiles/DevIsland-Optimization/qa/hermes-isolated-runtime-20260926/`.
The patch is scoped to explicit failed API retry-loop returns: preflight returns,
alternate transports and interrupted-only early exits such as Stop during retry
backoff are not covered. The separate Desktop candidate check below adds native
registration and live transport evidence without changing the daily installation.
Desktop long-history acceptance, blackhole-timeout fail-open, disconnect followed
by a Hermes restart, and CLI/TUI/gateway UI acceptance remain pending. Preview
status and existing release gates remain unchanged.

## Isolated Desktop candidate failure acceptance (2026-09-26)

A separate `Hermes DevIsland QA.app` on T7 launches an archived copy of vendor
commit `8fe53200c7fcb65ef0650d6ede59b28d5cd761e9` containing only the candidate
conversation-loop patch. Its unique bundle identity, separate `HERMES_HOME` and
Electron user-data directory, source `PYTHONPATH`, parent process and backend
spawn identity are verified. The original installed Hermes source and the user's
daily Desktop instance are not the candidate deployment target. This is a real
Desktop backend with a synthetic loopback model, not a paid remote-model test.

The user manually granted native consent for exactly three QA-profile commands:
`pre_llm_call`, `on_session_end` and `on_session_finalize`. The QA client only
reads those matching approvals; it does not write or auto-approve the allowlist.
This does not expand the connector's supported default-profile installer or
attest six consents in the daily profile. Newly minted, fixed-title QA sessions
use a fixed synthetic prompt; only their stored/runtime IDs authorize subsequent
RPCs. The served token stays in memory. Native Hooks pass through the installed
launcher/helper and authenticated loopback listener into the existing Dev Island
build. Exact QA SQLite queries retain only status, phase and update time.

| New Desktop case | Physical provider requests | Verified terminal state |
| --- | --- | --- |
| `candidate-400-v2` | One streaming HTTP 400 | Native `message.complete=error`; island Running → Failed / `Turn failed` |
| `candidate-500-exhausted-v2` | Three HTTP 500 responses, exactly two streaming requests | Native error; island Running → Failed / `Turn failed` |
| `candidate-500-recovered` | HTTP 500, 500, 200, exactly two streaming requests | Native complete; island Running → Completed, without an intermediate Failed state |

The 500 cases use an outer API attempt limit of two. Before propagating the first
streaming 5xx, Hermes makes one non-streaming unmask probe; the agent's 60-second
probe window suppresses a second probe on the outer retry. Thus three physical
requests mean two outer attempts plus one probe, not three outer retries. The
fixtures assert exact request/status counts and exactly two streaming requests.
The explanation is pinned in `fixture-stream-probe-notes.json`; provider metadata
records counts rather than an ordered per-request stream-flag trace.

CUA inspection of each exact QA conversation confirmed the corresponding native
format rejection, server error or synthetic completion, and the live island
displayed failure or completion accordingly. The two passing failure cases also
returned `closed: true` from exact native close and their GUI cards disappeared
(6 → 5); close preserves history and changes retained failed rows to
completed/Interrupted, so pre-close failure evidence is retained separately.
The recovery case also returned true and its GUI card disappeared (6 → 5).
These Desktop receipts record one observed `message.complete` per turn and the
island state sequence; they do not directly count terminal Hook emissions.

The initial `candidate-400` run remains failed evidence: a too-small synthetic
context limit prevented agent initialization, with zero provider requests and no
Hook. The first `candidate-500-exhausted` result also remains `ok: false`: its
Running → Failed transition was correct, but its two-request expectation omitted
the streaming probe. Neither result was rewritten; the new cases have distinct
identities and explicit expectations. Evidence is in T7
`CodexFiles/DevIsland-Optimization/qa/hermes-desktop-failure-20260926/`, including
the `desktop-*-result.json` receipts and `desktop-gui-observations.json`.

After native closes, the QA Desktop quit normally and its backend and local
provider stopped. Final checks preserved all five original config/consent/vendor/
launcher/helper fingerprints and found the original four application processes
still alive. Both QA app bundles passed signature and archive-content checks
before their launchable copies were removed; restorable archives remain on T7.
`final-process-and-fingerprint-check.json` and `archive-cleanup.json` record this
separate cleanup evidence, and CUA confirmed the QA launcher was no longer shown.

This validates the bounded candidate Desktop failure path, not rollout to the
daily Hermes installation, full lifecycle coverage, Desktop long history or
release readiness. The narrow patch scope, Preview status, reviewed source pin
and existing release gates remain unchanged.
