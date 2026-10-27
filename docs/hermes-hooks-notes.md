# Hermes Agent native plugin — Preview contract

The native plugin API was reviewed on 2026-09-26 against installed Hermes source
[`8fe53200c7fcb65ef0650d6ede59b28d5cd761e9`](https://github.com/NousResearch/hermes-agent/tree/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9).
This integration remains Preview. A bounded native-plugin Desktop check observed
preparation, enabled runtime presence and first activity without restarting
Hermes. Full native lifecycle and update/reload acceptance remain open. Earlier
Desktop receipts used the shell-Hook transport and are labeled separately below.

## Primary native-plugin sources

- [`hermes_cli/plugins.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/hermes_cli/plugins.py): `register(ctx)`, lifecycle hooks and profile managers.
- [`hermes_cli/plugins_cmd.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/hermes_cli/plugins_cmd.py): official enable command and discovery.
- [`hermes_cli/plugins_activation.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/hermes_cli/plugins_activation.py): current backend/Gateway notification.
- [`agent/conversation_loop.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/agent/conversation_loop.py): failed early return which can omit `on_session_end`.

Vibe Island's public [Hermes integration](https://vibeisland.app/hermes/) informs
the single-App and explicit activation experience. Its commercial plugin source
was not reviewed or copied. Dev Island uses the verified Hermes public plugin
interface and its own transport, ownership and removal implementation.

## Installation, activation and removal

1. One explicit **Connect and enable** or **Repair connection** action prepares
   `plugin.yaml`, `__init__.py` and
   `.dev-island-active` in `~/.hermes/plugins/dev-island/`. These components are
   generated from the App; there is no extra app, launcher or dependency download
   for the observer itself. After successful preparation, the same operation
   invokes the installed official CLI; a failed file transaction never starts
   activation. An already-prepared, disabled plugin offers the same direct
   **Connect and enable** action without requiring another preparation step.
2. Activation uses the fixed arguments
   `--profile default plugins enable dev-island`, closed stdin, bounded output
   and a ten-second child-process deadline. The environment and working directory
   are fixed to the default profile; no shell or inherited profile/project
   overrides are used. Standard `~/.hermes/hermes-agent` CLI layouts are supported;
   custom installations and named profiles are not yet supported. The user does
   not need to open a terminal. Enablement persists for later Hermes launches;
   it is not a step to repeat for every session.
3. Hermes owns its plugin-manager transaction and may prepare its dependency
   environment, including downloads. This is separate from the observer's
   loopback-only event transport. The current official command can notify a live
   Desktop or Gateway to load the plugin immediately. Dev Island never answers
   additional capability consent prompts and never restarts an Agent. A timeout
   can occur after configuration changes; Settings re-reads the state and reports
   incomplete activation even if the enabled setting was saved. A command exit
   status is not proof of a successful live reload.
4. Preparation, enablement and **Activity received** remain separate evidence.
   The UI automatically waits for activity after setup; it does not submit a test
   prompt, create a vendor session or manufacture a receipt. Only exact managed
   files, vendor enablement and an authenticated
   decoded event received by this App promote the connection to Connected.
   `plugins.disabled` overrides enabled; a stale receipt cannot override revoke.
   Old receipts are cleared before the explicit operation; new receipts arriving
   during enable are retained even if the command times out. File-transaction
   failure clears that attempt's evidence because rollback may have revoked an
   older worker. Use Hermes normally to verify activity; safe mode and vendor
   policy can still prevent loading.
5. **Disconnect / Disconnect All** prepares configuration and owned-file removal
   together. The runtime marker is removed first, stopping subsequent queued sends
   from loaded callbacks. Source/marker replacement never revives an old worker.
   Already sent requests may still arrive; restarting Hermes fully unloads code.
   A failed removal can restore file bytes without reviving the old worker; its
   receipt is cleared and Settings asks for a Desktop restart. The same restart
   fallback applies when source or marker replacement changes an already-enabled
   plugin, since official enable is a no-op for an already-enabled ID. A no-op
   repair or config-only legacy migration does not request a restart. If activity
   does not return, the user can reopen Hermes after their current work finishes;
   receipt of new activity hides the reminder.
   Only owned files and exact `dev-island` config references are removed; unrelated
   plugins, config and shell consent records remain intact.

Migration removes only exact legacy managed shell blocks, with preflight,
compare-before-write and rollback. The shared old shell launcher now exits for
Hermes, including callbacks already loaded by an older process; it cannot double
report or revive after native-plugin disconnect. The old packaged payload helper
remains a compatibility artifact, not the native transport.

Native files use `0600`, new directories `0700`; unsafe links, partial foreign
ownership, ambiguous config and concurrent edits fail closed. Yams remains pinned
to 6.2.2 for full validation and source-range edits preserving unrelated bytes.
The connection operation checks the current plugin before invoking the CLI,
whose discovery is separately checked for conflicting plugin identities.

This connection-flow change does not extend the live acceptance evidence below.
Those dated records retain their original preparation and activation steps;
full native lifecycle and update/reload verification remain Preview gates.

## Observed events and privacy

| Hook | Dev Island behavior |
| --- | --- |
| `on_session_start` | Running |
| `pre_llm_call` | Running at each user turn, not a heartbeat |
| `pre_approval_request` | Generic attention; smart automatic decisions ignored |
| `post_approval_response` | Resume observation; no decision returned |
| `on_session_end` | Explicit completed/failed/interrupted result only |
| `on_session_finalize` | Remove session |

Callbacks accept narrow metadata parameters and never serialize history, prompts,
tool input, approval commands or raw errors. The fresh JSON is bounded to 16 KiB:
fixed event, valid session ID ≤256 UTF-8 bytes, optional turn ID ≤256 UTF-8 bytes,
optional absolute cwd ≤4,096 bytes,
strict Boolean outcome fields and the fixed `smart` category. CLI/TUI terminal
hints are bounded; Desktop uses its normal App jump target. No exact conversation
deep link or island-side approval is provided.

A single daemon worker drains at most 64 queued envelopes. Queue saturation loses
observation rather than blocking Hermes or inventing outcomes. Each numeric
`127.0.0.1` connect/send has a one-second total HTTP deadline, including at most 8 KiB of response headers before
starting the next queued request. It reads the existing
private authorization header safely for every request, bypasses proxies, follows
no redirects and retains no response body. Missing/unsafe authorization or a
revoked marker sends nothing. Raw objects never enter the queue. The listener's
existing 1 MiB limit is unchanged.

A Desktop recovery probe at startup, wake or explicit retry requires
an exact enabled default-profile plugin, verified process identity and live
Desktop leases. It reads only native `session.active_list` and recovers missing
working/starting cards with fixed labels. Historical SQLite rows, idle/waiting
rows and recovery itself are not Hook-activation evidence. Revoke or lease change
during a read invalidates the result.

Only identities recovered by that discovery receive serial 15-second follow-up
reads. Working/starting refreshes preserve their creation time; idle, waiting or
absence withdraws the recovered card without creating a completion, failure,
notification or history entry. An unavailable read hides the card immediately
and retains only a bounded, invisible recovery scope for retries after 5, 15 and
30 seconds; a third unavailable retry ends that scope. Hooks retain exact-session
ownership in every status and cancel the loop when they claim its last candidate.
An unrelated Hook changing during a read invalidates the whole sample; three such
superseded samples since the last valid snapshot also withdraw the recovery scope.
Unavailable reads do not reset that separate conflict budget. Sleep withdraws
recovered cards and cancels the loop; wake starts fresh discovery. Replacement
discovery cannot reuse the previous retry scope if its initial sample is
superseded. Recovery never infers a terminal outcome from elapsed time or absence.

Switching from shell Hooks to native hooks does not repair missing upstream
terminal events. API failure paths can still leave Running cards. The candidate
vendor patch described below is not bundled or installed into users' Hermes.
The bounded native Desktop check below establishes initial enablement and first
activity. Complete native Desktop lifecycle, reload after an update, non-default
profiles and complete CLI/TUI/Gateway acceptance remain independent work; Preview
and release gates stay unchanged.

## Repeated-turn callback ordering (2026-10-05)

The native observer now retains the official opaque `turn_id` for bounded,
in-memory generation bookkeeping. At the same reviewed upstream commit,
[`agent/turn_context.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/agent/turn_context.py#L757)
emits it on `pre_llm_call`,
[`agent/turn_finalizer.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/agent/turn_finalizer.py#L750)
on `on_session_end`, and
[`tools/approval_context.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/tools/approval_context.py#L65)
on approval request/response hooks. The vendor's
[`plugins_dispatch.py`](https://github.com/NousResearch/hermes-agent/blob/8fe53200c7fcb65ef0650d6ede59b28d5cd761e9/hermes_cli/plugins_dispatch.py#L26)
can abandon a timed-out turn-hook worker without joining it; a callback can
therefore arrive after newer turn activity.

A known superseded or finished turn cannot replace the current turn's waiting
card with a late Running, approval or terminal event. Multiple approvals within
the current turn still resume normally, and a new turn or finalized/reopened
session remains usable. This immutable-turn policy is enabled only for Hermes
events with valid IDs; Cursor and other sources keep their existing behavior.
Absent IDs and Hermes' empty-string legacy approval context retain best-effort
behavior. Other malformed nonempty IDs are dropped, never silently downgraded.
Unknown IDs are not chronologically comparable. The existing bounded generation
cache can evict old IDs, so this is not a guarantee of total event ordering.
The turn ID is not added to task/history persistence and no conversation text,
command or error detail is collected by this change.

The updated transport takes effect only after the ordinary App's managed plugin
update and the vendor loads that exact source. An already-enabled plugin with
changed managed files can require Hermes to close and reopen after current work
finishes; re-running enable alone is not proof of reload. This change neither
edits vendor code nor bypasses activation or native-approval consent. Existing
loaded callbacks and missing upstream terminal outcomes remain outside its
guarantee. Regression fixtures are not real Desktop lifecycle acceptance.

## Remaining state and navigation contracts (2026-09-29)

Stale Running convergence needs a small model change before implementation.
`TaskStatus` currently has only Running, Waiting, Completed and Failed; none means
"no longer active, result unconfirmed". `HermesDesktopRuntimeSession` also drops
the validated backend PID/start time, lease ID and runtime ID before publishing
its two-field result. Preserve that identity across reads, bind it to the
observed Hook turn (the vendor's `pre_llm_call` already supplies `turn_id`), and
add a neutral presentation/status with explicit counting, notification and
history rules. Only a later explicit Idle for the same live identity, with no
newer Hook or pending approval, may retire Running. A missing row, unavailable
probe, replaced lease or changed backend proves no outcome. The current
one-shot recovery therefore continues to restore missing activity only; it does
not rewrite existing Hook tasks or invent a terminal result.

The reviewed local Desktop package has an install stamp for commit
`8fe53200c7fcb65ef0650d6ede59b28d5cd761e9`; its plist version fields are both
`0.0.0` and cannot alone identify a compatible release. Its generic
`hermes://open/<stored-session-id>` handler navigates a route but carries no
connection/profile owner. On an uncached ID, native resume tries the active
connection/profile and then other profiles; the local default-profile lease
does not constrain that search. `active-profile.json` is a launch preference,
not proof of the renderer's current connection. Keep app-level navigation until
a reviewed route can carry an explicit local/default owner (or equivalent live
owner evidence is available). Gate any future exact jump on the actual running
package/renderer identity, a matching default-profile live lease and a validated
durable ID; navigate only after the user's click. The current generic route also
does not promise to preserve the current tab. Package hashes and source anchors
are recorded in T7 QA `vibe-experience-20260929/hermes-navigation-contract-review.md`.

## Native-plugin isolated verification (2026-09-26)

A no-model, isolated test at vendor commit `8fe53200c7fcb65ef0650d6ede59b28d5cd761e9`
used the real PluginManager to discover, opt-in, load and dispatch all six events
through authenticated local HTTP. Extra content arguments were filtered by the
native dispatcher; marker removal stopped the old callbacks, and vendor disable
took precedence. The fixture wrote only its own test configuration, excluded
unrelated bundled/entry-point plugins, and did not invoke the real enable CLI,
Desktop, Gateway or user profile.

Six separate transport fixtures cover lifecycle/privacy, invalid fields,
authorization rotation and unsafe files, marker/source replacement and unload,
queue bounds/revoke, and stopped/stalled/redirect/proxy/frontend behavior.
Evidence is retained on T7 at
`CodexFiles/DevIsland-Optimization/qa/hermes-native-plugin-20260926/`:
`native-manager-result.json` and `standalone-fixture-results-v2.json`.
These isolated results establish the native callback/transport contract, not live Desktop
activation or upstream failure-event completeness.

## Native Desktop enablement and first activity (2026-09-26)

A bounded check of the default profile observed native-plugin preparation,
enablement and real Desktop activity in the running Dev Island App. Sanitized
evidence is retained on T7 at
`CodexFiles/DevIsland-Optimization/qa/hermes-native-desktop-20260926/`:
`before.json`, `prepared.json`, `prepared-component-verification.json`,
`enabled.json`, `runtime-plugin-status.json`, `activity-first-observation.json`,
`activity-origin.json`, `activity-observations.json`,
`activity-final-observation.json` and `activity-received.png`.

| Check | Observed result |
| --- | --- |
| Preparation without enablement | Three regular, user-owned `0600` files appeared; the plugin was not yet explicitly enabled and was not in the disabled list. All six legacy managed shell declarations were removed; the shell consent fingerprint was unchanged. |
| Prepared component identity | The manifest matched the verified fixture, and the activation marker matched the installed module. The module matched after accounting for fixture port `17824` versus production port `7824`; the initial raw hash difference is preserved with this explanation. |
| Enabled state | `plugins.enabled` contained `dev-island`, `plugins.disabled` did not, and Settings displayed **Plugin enabled · waiting for first activity**. |
| Runtime registry | The existing Desktop backend's `plugins.list` returned an enabled plugin entry. This API alone exposes neither registered callbacks nor sender health. |
| First activity observed | Settings changed to **Preview · Activity received**, also captured in the screenshot. A new island task was Running; its verified live lease identified the same Desktop backend with an explicit default profile. |
| Process and source continuity | Desktop, backend and Gateway process identities were unchanged, as were shell consent and vendor conversation-loop fingerprints. The running island binary hash matched the build under test. |

The enable initiator is not established. The automation click was not accepted
after the UI changed, so these receipts record the resulting enabled state and
activity, not a successful assistant-performed Activate action or measured
official-CLI completion within its ten-second deadline. The same-process
observation demonstrates that a full Hermes restart was unnecessary in this
instance; it does not identify the activation mechanism or establish update/reload
behavior for an already-enabled plugin.

The final metadata-only observation at 17:25:54 UTC still showed the same task
Running. Completed, Stop/interrupted,
approval request/response, finalize, disconnect and reconnect have not passed
this native-plugin Desktop check. Repeated turns, delivery of all six callbacks,
failure handling and full lifecycle acceptance are also unproven by these
receipts. Earlier shell-Hook checks and isolated native fixtures remain separate
evidence; Preview status and release gates are unchanged.

## Historical shell-Hook verification and remaining acceptance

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
was loaded by the running process; the historical shell-Hook source pin remains 749220ef0007f8d87bd1531f1c24b0fe93816385.
All six shell-command Hook consents were already present.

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


## Explicit external payload storage (October 5, verification pending)

The App now prepares an explicit destination-bound storage plan rather than
repointing a global plugin directory. Only `plugins/dev-island` may become the
managed leaf alias. The selected destination must exist on an external disk with
ownership enabled, and the payload/binding/archive use private directories and
files. Descriptor-anchored operations do not create mount-point ancestors or
follow substituted parent components. The remaining Hermes home stays in place.

Relocation and relocation recovery preserve the exact configuration and activation state;
there is no native enable command or restart. The old marker/source generation
is retired even when rollback restores equal bytes. Known Python cache entries
are bounded and archived without loading them or placing them in the active
payload; foreign files make preparation fail without writes. A bounded external
journal binds profile, volume, directory and link identities and retains only a
configuration fingerprint. A single external cleanup receipt preserves the exact
base-directory identity across the final journal-removal/directory-removal window;
an unknown empty directory is not adopted. Crash recovery requires explicitly selecting that
original external destination. Missing or replaced media fail closed. An interrupted uninstall has a distinct
removal journal: recovery completes only removal and never reinstalls the archived
plugin or restores its enabled configuration. If the original config still matches
the recorded removal intent, recovery may finish that already-requested narrow
configuration removal; a matching planned result is kept, and any other change
stops recovery. The intent stores fingerprints/digests and permissions only, not
configuration bytes.

Installer, activation inspection, uninstall and bulk removal resolve the same
location. The generated sender validates source/marker plus external binding,
mount and ownership before later delivery. This is a source-location boundary,
not same-UID process attestation or proof of fresh loading. Settings therefore
keeps storage/reopening guidance independent of ordinary Hook activity. A
TaskStore lease retires in-flight old projections/approvals around commit; native
approval requests additionally keep the original full observer fingerprint.

The actual T7 volume currently uses `noowners`. No ownership setting, actual
Hermes plugin location or vendor process has been changed in this wave. Hermetic
volume fixtures do not establish live migration acceptance. OpenClaw requires a
different scanner/load-path design and is outside this implementation.
