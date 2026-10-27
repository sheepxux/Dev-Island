# Core daily experience alignment

The user confirmed on 2026-09-29 that this work covers **Codex, Claude Code, Hermes and OpenClaw**: first connection, multiple sessions and pending requests, recovery, and consistent interactions. The official behavior baseline is [vibe-experience-baseline.md](vibe-experience-baseline.md). SSH, mobile notifications, commercial features, and adding more vendors are outside this delivery.

## Current checkpoint — October 25, 2026

Codex Desktop **26.1021.31345 / 21828** is now admitted after signed frontend and
backend review. The native question parser accepts the reviewed bounded,
context-prefixed plain-text response form. All **155** affected tests passed,
and the ordinary installed app showed “桌面问答已就绪”. A genuine preference
question appeared, the user's reply arrived, and the native snapshot confirmed
one answered question with no pending card. The sending surface was not
independently captured, so full island-to-native send acceptance is still open.
Evidence: `build/codex-21828-compatibility/verification.md`.

The user selected **usage and quota alerts** as the next priority. The resulting
implementation adds a shared optional Codex usage summary to the expanded island,
a direct Usage & Limits Settings route, and independent 50/80/90% threshold,
exhaustion and provider-confirmed new-cycle notifications. Both opt-ins default
off. Activity-driven local reads reuse Codex monitoring and coalesce at 60 seconds;
manual refresh remains available. Old/future snapshots, timer-only resets,
startup/wake catch-up and late disabled generations cannot produce quota alerts.
The reader now uses real event timestamps across bounded candidates, including
fractional seconds, rather than using file modification time as freshness.

The universal local candidate was installed on T7 at **11:32:09 UTC**. Ordinary
Settings and the expanded island both showed the real weekly window at **21%**,
with the existing local-insights opt-in preserved and new alerts OFF. The first
summary-click attempt hit stale automation references; a subsequent stable-island
check on the same binary did click the real summary and reach the selected Usage
pane. No real quota banner was generated.

All **90** focused tests passed. Independent reviews closed the notification-ID
replacement and threshold-change races, and the Settings fallback matches the
normalized threshold. Candidate, launch and installation evidence for this
increment lives in `build/usage-alerts-20261025/verification.md` and its receipts.
These scoped checks do not certify full four-tool parity, real macOS quota-banner
delivery, 48-hour stability, or public release readiness. The three genuine
historical Codex approval/decision/system-accessibility receipts still describe
0.3.0 and need fresh evidence for 0.4.0; they were not relabeled.

The subsequent **notification self-check** increment adds a clearly labeled
manual test in Usage & Limits, independent of automatic quota alerts. It
distinguishes missing/disabled permission, macOS acceptance, actual click and
failure; permission completion requires a separate Send action. **81** focused
tests and two scoped reviews passed. The final universal local App was installed
on T7 at **12:03:21 UTC**, with 374 unchanged production inputs, 168 matching
files/links and strict deep signature verification. The ordinary App preserved
Local Usage Insights ON and Usage Alerts OFF, displayed the real 33% weekly
snapshot and Codex desktop questions ready. Clicking the test button correctly
reported notifications disabled and showed Open System Settings. After explicit
user approval, the Dev Island system-notification switch was enabled and one
manual test was accepted by macOS. Real notification visibility/click acceptance
was not obtained: the user later opened Notification Center and reported no test
notification found, while the automation tool could access only its desktop widget.
The temporary previous App was removed after ordinary UI acceptance. Evidence:
`build/notification-self-check-20261025/verification.md`. The eight-second isolated
launch check is not long-duration stability evidence.

That live-test follow-up exposed a separate foreground presentation omission:
manual-test and genuine usage notifications requested a banner without `.list`.
Both now request Notification Center presentation as well, with all existing gates
preserved. This is not proof of the sole cause of the earlier visibility gap and
does not bypass macOS notification policies. The fix passed **58** focused tests,
independent review and a universal build, and was installed at **16:16:30 UTC**
with 374 matching source inputs and 168 App files/links. Ordinary UI confirmed
desktop questions ready, Local Usage Insights ON, Usage Alerts OFF and macOS
acceptance of one new test. The user confirmed finding and clicking the new
notification, but subsequent inspection of the same App process still showed
`accepted`; the current-test click receipt was initially unverified. Evidence:
`build/notification-list-fallback-20261025/verification.md`.

The subsequent click investigation found OS delivery of the new test to
Notification Center, with sound suppressed for display sharing. Within the
inspected interval, the only recorded default notification click belonged to a
Codex completion reminder; the system forwarded it to the same App and received
its reply. No test-notification click event was found. Several subsequent test
requests replaced earlier ones, without evidence attributing those send actions.
A short runtime sample did not show a main-thread deadlock. Test click acceptance
was still open at that checkpoint; these findings did not justify another production-code change.
Evidence: `build/notification-click-diagnosis-20261025/verification.md`.

At **16:39:19 UTC**, after the user reported success, the primary agent confirmed
the ordinary App's current-test receipt **“已收到测试通知的点击。”** with Usage &
Limits selected. The installed binary and PID 31341 still matched the 16:16:30
candidate. Local Usage Insights remained ON and automatic Usage Alerts OFF.
The manual notification test now passes through actual user interaction and the
App's `opened` receipt. Earlier bounded-log findings remain historical; this does
not assert real quota-threshold delivery, audible sound or long-duration stability.

The next **Codex / Claude recovery reliability** increment is installed at
**17:12:55 UTC**. Codex now uses at most three 2/4/8-second owner-discovery retries;
unchanged monitor publications cannot bypass them. The existing fallback socket
is attempted only after a safe preferred path fails during connection, with
peer/signature/version failures still closed. The Hook queue preserves parent,
child, session-end, observer and receipt ordering. Internal admission tickets
reject already-admitted approvals that arrive after sleep/wake or listener
replacement, without changing request identity or retrying decisions.

The final **292** affected tests passed, including real loopback body/barrier
fixtures across simulated sleep/wake and repeated unchanged-publication recovery.
Independent review closed both direct and indirect retry bypasses. The universal
candidate matched 375 inputs and 168 bundle entries, passed strict signing and an
eight-sample isolated startup check, and was installed on T7. Ordinary restart
changed Dev Island from PID 31341 to **64764**, with one loopback listener, while
native Codex stayed PID **57876**. The island restored **DevLand / 1 个运行中**;
Settings showed **“桌面问答已就绪”**, Claude idle, Local Usage Insights ON,
Usage Alerts OFF and the current weekly snapshot at 54%. Codex/Claude managed
configs and the launcher retained their baseline hashes. The temporary old App
was removed after UI verification. Evidence:
`build/recovery-reliability-20261025/verification.md`.

This acceptance covers an ordinary Dev Island restart plus scoped fixtures, not
physical macOS sleep, a live vendor upgrade or active Claude question recovery.
The complete security script passed this increment's source gates and stopped at
the historical 0.3.0 live approval receipt versus current 0.4.0; no receipt was
relabeled. A separately identified Manus polling-result race is recorded for a
later increment and does not expand this Codex/Claude delivery.

The **pending-request validity** increment was installed at **17:59:33 UTC**.
Local Hook responses now recheck expiry synchronously where the queued response
is consumed. An expired approval, denial, question answer or plan decision clears
once with neutral native fallback and returns false; it cannot count as approval,
restore running or display a success receipt. Explicit nil cleanup keeps its
first-true/repeated-false behavior, and other queued requests remain independent.

The seven new deterministic regressions reproduce the gap before asynchronous
timeout cleanup; six failed against the previous source. The fixed run passed
**138** affected tests. The universal candidate matched 375 production inputs and
168 bundle entries, passed strict signing and an eight-sample isolated startup
check. Ordinary restart changed Dev Island to PID **88950**, with one loopback
listener and native Codex still PID **57876**. Settings showed Codex ready, Claude
waiting for activity, Local Usage Insights ON, Usage Alerts OFF and weekly usage
61%; managed config/launcher hashes and native app versions remained unchanged.
The verified temporary old App was removed after acceptance. Evidence:
`build/pending-request-validity-20261025/verification.md`.

Expiry rejection is fixture evidence; this restart did not create a real vendor
request or decision. The complete security gate still stops at the historical
0.3.0 live receipt versus current 0.4.0. The updated comparison to official Vibe
Island 1.0.55 is [vibe-gap-audit-20261025.md](vibe-gap-audit-20261025.md). Next,
improve Claude MCP tool-name readability and capture the smallest real
Codex/Claude request loop when the user naturally produces one.

The **Claude MCP tool-name readability** increment was installed at **18:12:55
UTC**. Recognized `mcp__server__tool` names now display as `server: tool` in Claude
permission titles, default explanations and passive waiting messages. Unknown or
ambiguous names retain their original text. Supplier descriptions, complete
command/JSON details, raw tool identity and responses are unchanged; Codex and
Qwen retain the shared codec's original-text default. Existing display bounds
still apply, with no new protocol validation, setting or data destination.

All **33** affected tests passed, including seven new integration regressions.
Independent static review, localization, log-privacy, legal/data-flow, performance
source and diff checks passed. The universal candidate matched 376 production
inputs and 168 bundle entries, passed strict signing and an eight-sample isolated
startup check. Ordinary App PID **97400** shows Codex ready, Claude waiting for
activity and the current DevLand session; Local Usage Insights remains ON and
Usage Alerts OFF. Native Codex PID **57876**, supplier versions and managed config
hashes remained unchanged. The temporary previous App was removed after ordinary
acceptance. No real MCP request or decision was generated; text/wire behavior is
fixture evidence. See `build/claude-mcp-names-20261025/verification.md` for the full
record, including the repeated listener check and existing release-gate boundary.

## October 7 checkpoint — historical

Codex Desktop updated to **26.1002.52244 / 13536**. Its signed frontend and backend
contracts have been reviewed, and only that exact pair was added to the existing
question/action gates. All 150 affected tests and a production connect/initialize/close
probe passed. The latest universal App was installed on T7 at **15:54:58 UTC**;
strict deep signing, 168 files/links and 347 production inputs matched. Binary SHA-256:
`fbc7b8ade835e00204c902ae02e3804771d99f99fc47001da21fccf2e872ad66`.
Ordinary Settings now shows **“桌面问答已就绪”** and the current Codex project remains
running after App relaunch. The previous App was removed after this UI check.
No real answer, approval or vendor task was generated. Blocking/approval receipt
and cross-client limitations remain unchanged. Evidence:
`build/codex-13536-compatibility/verification.md`.

Subsequent live inspection confirmed that a genuine clarification question from
this conversation appears on the island with one pending item, two options,
custom reply, a disabled Send before selection, and a native fallback. Its parent
retains five collapsed child tasks. AX and visual inspection passed; no option was
selected or answer sent by the agent. The user's earlier reply reached this chat,
but its sending surface is awaiting clarification, so island delivery acceptance
is not claimed. Evidence: `build/codex-13536-compatibility/live-question-display.json`.
The user selected Codex and Claude Code for the next real-use acceptance stage;
the overall four-tool scope is unchanged.

Claude Desktop also updated to **2.19675.1**. Independent backend and frontend
reviews of its signed resources re-established the cold-recovery limitation:
the inspected LocalSessions route remains renderer-bound, disk records lack live
turn state, and internal running fields can include process startup or deferred
input. They do not prove an already-admitted active turn. No production adaptation
or rebuild was justified. Claude CLI 2.1.284 and the reviewed Hermes source/package
hashes remain unchanged. At 15:59 UTC there was no live Claude/Hermes owner or new
eligible scenario; at 16:00 UTC the read-only OpenClaw question list was empty and
both services retained their original PIDs. These checks do not create decision
or observer acceptance. Evidence: `build/claude-desktop-recovery-contract/patch-2.19675.1-*.json`
and `build/codex-13536-compatibility/passive-*-audit.json`.

Live OpenClaw is now **2026.9.8 / fc23bc8**, running on **Node 24.21.0**, with
the normally reconnected Dev Island **3.3.0** pack. The six official cohort
plugins (Codex, DeepSeek, Perplexity, ZAI, Brave and Feishu) are pinned to 2026.9.8
and loaded. The complete profile is on T7 at
`/Volumes/T7 Shield/MacMini/CodexFiles/OpenClaw`; `~/.openclaw` is its parent
directory symlink. Native npm directories remain real directories within it.
The existing conversation-access grant is preserved; approval opt-in stays OFF.
The withdrawn local-source capability consent remains withdrawn.

Gateway health/readiness return HTTP 200 and authenticated health passes; the
paired local Node reports 2026.9.8 and is connected. The final runtime check
confirmed both services kept their first-start PIDs without a restart. The exact
production `question.list` helper passed against the
live Gateway with zero pending questions. This proves question transport, not
answer acceptance or current-plugin task activity. No real vendor prompt,
answer, approval or manual cron execution was used for verification.

The final data audit passed all 11 databases. Of the 2,415 converted baseline
history rows, 360 remain unchanged; three new native tasks yield 363 current rows.
Native retention explains all 2,055 deletions: 2,053 expired before startup and
two crossed the time boundary later. There are no unexplained changes; the
original history, 549 session files and 156 session windows are preserved in place
or in verified T7 archives. Two original cron jobs repeated their prior errors
and were disabled by native failure protection; the third remains enabled.
No job was manually run or re-enabled. Ten Workshop declarations are disabled
with no executions; dreaming is explicitly off with zero declarations.

At **11:39:41 UTC**, native configuration set `agents.defaults.heartbeat.target`
to `none`, restoring the old scheduled-heartbeat no-delivery default after 9.8's
new `owner` default produced an unconfigured-destination error. Explicit `none`
also suppresses contextual delivery for old `turnSource` heartbeats, so this is
not exact semantic equivalence. Configuration validation and authenticated health
passed afterward, with both services retaining their original PIDs and run count 1.
The retired global 64K context cap has no automatic per-model replacement; no
model limit was guessed.

The services use reviewed direct LaunchAgent definitions with the original
effective arguments/environment. No macOS privacy grant was changed. Node's
standard system logs use `~/Library/Logs/openclaw`; code, plugins and state stay
on T7. Native `gateway/node install --force` would recreate the external shell
wrapper that macOS refused, so routine maintenance must preserve this layout.

The installed App includes the bounded **512 KiB** package-metadata fix (38
affected tests passed). The connection-check fix validates all nine 9.8 activity
counts; busy work can confirm reachability without a restart. Its 25 tests and
independent review passed. The preceding universal App was installed at **11:49:58 UTC**,
with 344 unchanged production inputs, 168 matching files/links and strict deep
signing verified. Binary SHA-256:
`949d192570cd292e71702d7b05c5618305ef3f145c4b9fa591ff1a19e708fecc`.
The ordinary App's Settings connection check showed **“Gateway 可达，更新后的插件活动需要另行确认。”**
Approval opt-in remained OFF. Reachability does not create a current-plugin
activity receipt; that still requires an eligible native callback.
That increment also includes ordinary OpenClaw questions in the existing
once-only reminder, using native expiry and separate request identity. Its 113
affected tests, localization checks and independent reviews passed. Ordinary
Settings visibly confirmed the profile is already on the external disk, hid the
duplicate move action and retained recovery. It now describes unconfirmed activity
without claiming the plugin is unloaded. The existing reminder preference stays
OFF; macOS notifications are disabled, so real banner delivery is not claimed.
The superseded App was deleted after UI acceptance.
Evidence: `build/openclaw-live-migration-20261007/`,
`build/openclaw-package-metadata/`, `build/openclaw-preflight-compatibility/` and
`build/openclaw-question-reminders/`.

Remaining limits are explicit: Codex blocking replies and command/file decisions
have no authoritative downstream acceptance receipt; Claude Desktop lacks reliable cold recovery of an already-admitted
active turn; Hermes lacks an exact early-failure terminal contract. Real
four-vendor user decision acceptance remains open. The full security gate still
rejects the authentic historical Codex 0.3.0 receipt for product 0.4.0; it was not
relabeled. These are not grounds to claim complete parity.

All dated checkpoints below are historical evidence. Their versions, locked-screen
conditions, installation hashes and pending migration statements describe their
recorded time and are superseded by this checkpoint.

## Local installation and artifact retention

Use the fixed T7 installation at `/Volumes/T7 Shield/MacMini/Applications/Dev Island.app`.
Keep one latest build candidate. After replacement and ordinary-App UI verification
succeed, delete the temporary previous App, QA Apps and superseded installers;
retain source, input hashes, logs and installation receipts. A failed replacement
keeps its temporary rollback until the installed App is restored. No background
cleanup service is needed; normal packaging already removes its temporary stage
and backup.

On October 6, the user requested removal of all old Dev Island versions. The
verified cleanup removed **264 superseded/QA App bundles and eight old App ZIPs**
from known project, build and evidence locations. The latest candidate and installed
App, their Applications/Desktop symlinks, source repositories, settings, logs and
third-party reference software were preserved. Historical backup paths below are
records of earlier installations; those old App bundles/archives are now removed.
Exact paths and deletion receipts are in `build/old-version-cleanup/`.
The final one-bundle cleanup after the copy adjustment below is recorded in
`build/codex-ready-status/final-verification.json`.

After the October 7 installation and ordinary-App verification, both temporary
previous App bundles were deleted. The installed App and latest candidate retain
SHA-256 `2501254d266b3152879b608ac45e37c722665cc458c1189f1508eed45c1e9986`;
no user data was removed. Receipt:
`build/openclaw-preflight-compatibility/old-app-cleanup.json`.

The inactive internal OpenClaw profile copy (1,866,153,984 allocated bytes) and two
incomplete backup attempts were also removed. The full fresh T7 backup was checked
again against all 90,062 manifest entries and retained; live state was untouched.
Receipt: `build/openclaw-live-migration-20261007/temporary-profile-cleanup.json`.

## October 6 native actions, questions and Hermes navigation — historical increment

This section supersedes the older protocol-gap statements below for Codex
blocking/ordinary native actions, OpenClaw ordinary questions and Hermes exact
local/default navigation. Earlier entries remain dated evidence, not the status
of the latest implementation. Native feature evidence is recorded in
`build/native-completion/verification.md`; final installation and compatibility
protection are recorded in `build/openclaw-runtime-guard/verification.md`.

That universal App was installed on T7 at **20:08:38 UTC**. Its SHA-256 is
`908aff2c2c4c080cd95daa97bab068a324d2982cfd343c1c00ec872113be4447`.
All 168 files/links matched the candidate, all 344 build-input hashes stayed
unchanged, and strict deep signing passed. The ordinary Settings repair action
showed the version requirement while preserving all 14 native connection files.
The previous App was removed after UI verification.

Codex Desktop 26.930.61225 / 13232 supports ordinary blocking answers and complete
command/file-change review with Allow once or Deny. Fresh exact request, details,
owner and epoch are checked before one send. The native wrapper has no authoritative
downstream acceptance receipt, so these sends stay unconfirmed. Disappearance is
withdrawal, not successful acceptance. Unsupported requests retain native fallback.

OpenClaw ordinary questions use the official 2026.9.8 question RPC and existing
managed local connection. Own resolution ID and exact answers must match the
waitAnswer receipt before confirmation. Secret/external or unknown forms remain
native. No new credential, service or approval preference is introduced. Existing
OpenClaw approval opt-in stayed off. At that checkpoint the Gateway was 2026.6.6 with
plugin 3.2.0: native 2026.9.8 migration refused unresolved channel/account and
plugin prerequisites. After proving no new task/cron work, the original runtime
and state were restored and health checked. Ordinary questions are implemented
but not yet activated. Default-profile repair checks the exact runtime before
writing and preserves the existing connection on an incompatible version.

The subsequent full isolated 2026.9.8 rehearsal passed native Doctor,
configuration validation, HTTP health/readiness and the exact production
`question.list` helper. Six official cohort plugins are pinned; temporary historical
account migration context was removed. This was shadow evidence, not a live
upgrade or answer-delivery receipt. New Skill Workshop autonomous maintenance is
explicitly off. Native startup changes history retention: 2,053 legacy cron logs
plus two expired task rows leave the active database under the seven-day policy;
all originals remain in the external snapshot. Formal migration requires a fresh
complete readable history backup. See
`build/openclaw-full-rehearsal-private-20261006/verification.md`.

The T7-only runtime storage requirement exposed one further prerequisite before
formal switching: native npm ownership checks require a real npm directory;
external local-source links also lose trusted state access used by Codex and
Feishu. That alternative was rejected without granting capabilities. The planned
layout keeps the full profile on T7 with its original entry as an alias; Dev Island
parent-profile alias and default-selector checks now pass 82 affected tests.
The isolated native installer also revealed that atomic config writes reject an
alias parent: the supported profile `.env` now preserves logical STATE and
canonical CONFIG paths. Official npm install succeeds from unrelated cwd;
managed-path checks, official trust and the 2026.9.8 peer all pass. Normal CLI and
Gateway dotenv bootstraps were verified in the native source. Dev Island accepts
only those same-default-profile selectors; navigation recognizes only the exact
two-line format, with unknown dotenv configuration retaining native fallback.
The native bridge binds the fixed real socket path; overly long real paths fall
back to OpenClaw. The planned T7 profile root gives an 87-byte socket path. Physical
profile moves require stopped native services with process exit confirmed. The
external plugin binding needed rebuilding with the normal connection flow.
The universal candidate is packaged and strict/deep signature verified (arm64/x86_64,
168 files/links, 344 unchanged production inputs); binary SHA-256
`f9eeb7fa8e5e6dd322d5b60ae1f2ac8abac6fe8eb128e110c73f700dc60a9d27`. Final independent review passed
after the affected 19 bridge/navigation tests were rerun. At that checkpoint the installed
App had not changed and the locked Mac prevented native UI acceptance. Live OpenClaw
was unchanged; the isolated question-list pass was shadow evidence. See
`build/openclaw-profile-alias/verification.md` and
`build/openclaw-profile-selectors/verification.md`.

Hermes navigation uses one small Dev Island frontend plugin built with the official
Desktop SDK, explicit local/default routing and a bounded session-lineage-only
preflight. The official plugin page visibly listed it as loaded and enabled after
rescan, without restarting Hermes. One existing completed session opened from the
ordinary App history and hydrated in the expected native conversation tab. Accepted
handoff still remains distinct from a general destination-arrival receipt.

Two native-contract gaps remain: Claude Desktop cannot reliably identify an
already-admitted active turn after an island restart from the available hooks or
resident PID; Hermes early failures still lack a terminal event tied to the exact
Hook turn. Existing witnessed-active/two-idle neutral removal remains in place.
Neither limitation is hidden by guessing running state or declaring success.

536 distinct affected tests passed across the increment, including 61 tests rerun
for the runtime-installation guard. The full security script stops at the historical
0.3.0 Codex live-approval receipt versus VERSION 0.4.0; that receipt is unchanged.
This increment does not claim full security verification or real four-vendor
decision acceptance.

## October 6 Codex connection feedback — earlier installed build

When the Desktop question connection and configured Hook connection are ready,
but no Hook activity has arrived during this App launch, the Codex row now says
**Desktop questions are ready** instead of the generic Waiting for activity.
This is a five-line presentation change with English/Chinese copy. Active
operations, access confirmation, updates and actual received activity retain
their existing priority; it changes no readiness, permissions or send behavior.

The 60 existing affected Settings/presentation tests, localization checks and
independent exact-diff review passed. The universal App was installed at the fixed
T7 path on **October 6 at 17:23 BST**, with all 168 files/links matching and all
335 production input hashes unchanged. Strict deep signing passed. Binary SHA-256:
`d8886be0b1e4862e42060fb429b217c746f3f3d89013f1f917049bd93d11b077`.

Ordinary native Settings visibly showed both the existing Activity received
priority and, after one normal restart, the new **桌面问答已就绪** subtitle.
The previous App was removed after this verification; both launch-entry symlinks
point to the current T7 installation. Build/test/install evidence is under
`build/codex-ready-status/`. No vendor decisions or additional settings were
introduced, and four-tool real decision acceptance remains open.

## October 6 Codex version compatibility — historically installed and UI verified

The current Desktop updated to **26.930.61225 / 13232**. The ordinary App visibly
reported native questions unsupported, and the unchanged production transport
reproduced `unsupportedDesktopVersion`. The exact-pair regression failed before
the fix. After signed-resource review, the only production change adds this one
reviewed pair; mixed and adjacent versions remain rejected.

Four backend modules are byte-identical to the prior reviewed build. Relevant
frontend question/answer semantics remain compatible. A production connect →
initialize → close probe passed with verified signature/peer identity; it did not
discover owners, read conversations, follow sessions or submit answers. Blocking
writes remain disabled. **113 affected tests pass**, plus independent exact-diff
review and performance/legal source-policy checks.

The ordinary universal build passed all packaging/signature checks, with 335
recorded source-input hashes and the signed Desktop ASAR unchanged. Candidate
SHA-256: `2c2c4a0e56f66000d309a9b58976c4f2ab61367c0a9a53deea7ce7dabc48ec00`.
Native UI control recovered after the desktop host restarted. The old App quit
normally, and the verified replacement was installed on October 6 at **17:10 BST**.
All 168 files/links matched; the installed universal binary and strict deep
signature passed. The ordinary App reopened (PID 45423), and Settings visibly
reported **Desktop questions ready**. The panel also showed two existing Codex
root sessions with their grouped child rows. This is startup/connection evidence,
not proof that every displayed task completed a real decision flow.

Build/test/install records are under `build/codex-version-13232/`; signed-resource
and probe evidence is under the T7 artifact root
`qa/codex-version-compatibility-20261006/`. No commit, push, release or vendor
decision was made. Real answer-delivery and full four-tool parity remain open.

## October 6 protected drafts and clear decision receipts — installed

Codex can release off-scope full snapshots without dropping protected drafts or
uncertain outcomes. Existing entries retain the owner and revision boundary;
re-entry waits for a fresh snapshot, rejects stale scopes/owners/revisions and
preserves the current dirty state. Conversations left before any baseline arrives
also release their dirty slot. Received confirmations settle before synchronous
callbacks can unfollow a scope, and a complete snapshot check prevents an older
outer callback from overwriting a newer projection. The existing 128-entry,
32-snapshot and 16-subscription limits remain unchanged.

The capacity and callback defects first produced 13 real assertion failures;
a further no-baseline dirty regression reproduced two false-ready assertions.
After correction, **581 Codex-related tests pass**. Native CUA checks using the
inert store and production IslandWindow showed all 40 retained drafts, opened the
41st question, returned to the first original two-line draft and reopened the
41st question. The initial standalone-panel QA host failed to link optimized
internal initializers; switching the fixture to the proven IslandWindow required
no production change. This is local coordinator/UI evidence, not vendor transport
acceptance.

Hermes confirmed receipts now explicitly distinguish permission allowed once
from denied, reusing existing localized strings. The confirmed state carries only
the acknowledged choice; refreshes and repeated clicks cannot change it. Unknown
and handled-elsewhere results remain neutral and do not claim command completion.
**104 Hermes-related tests pass**; after overlap removal, the two affected runs
cover **653 distinct passing tests**. Independent reviews, localization,
performance source policy and legal/data-flow source checks pass.

No service, timer, setting, dependency, cache expansion or persisted answer history
was added. The universal ad-hoc signed App was installed at the existing T7 path
on 2026-10-06 at 14:00 UTC. All 168 files/links match the candidate;
335 recorded production input hashes stayed unchanged throughout the build.
Binary SHA-256: `85e5c3929269ba2e4c7cc1a3d938692b2cec58a8d1d614d7becb0fd573d30eb0`.
It reopened normally, showed one running DevLand root, and expanded its three
completed child replies. The previous bundle is retained at
`build/codex-draft-capacity/previous-installed.app`.
Build/installation receipt and evidence are in `build/codex-draft-capacity/`;
Hermes-specific evidence is in
`build/hermes-choice-receipt/`. Real native decisions and four-tool acceptance
remain open; blocking Codex writes remain disabled. The full release/security
gate was not rerun and its existing receipt/version blocker remains. No commit,
push or release was made.

## October 6 resolved-request and connection recovery — installed

A Claude session already handled on the island no longer returns to Waiting when
another session publishes the connector's older copy. The existing timestamp
reconciler now selects the Claude rows for both the display and SQLite history;
newer Waiting/Stop events and ended-session removal still apply. Hermes rechecks
its current identity and permit after `session.active_list` returns, so a lease
replacement or cancellation cannot look like an empty successful check or a
request handled elsewhere. A correlated successful decision receipt may still
confirm after the command legitimately ends its lease.

Both defects were reproduced before the fixes: two Claude assertions failed in
memory/history, and four Hermes assertions failed across two local RPC cases.
After the minimal changes, **121 affected Core tests pass**. Performance and
legal/data-flow source policies pass. No new service, cache, setting or dependency
was added, and no real vendor request or approval decision was created.

The universal ad-hoc signed App was installed at the existing T7 path on
2026-10-06 at 13:37 UTC; all 168 files/links match the candidate. Binary SHA-256:
`8446ceb365ad07054a2380cd842384cae8cedd4edf49161184c0ca57be47293b`.
It reopened normally and showed one running DevLand root with three grouped
children. The prior bundle remains at `build/decision-recovery/previous-installed.app`;
receipt, test/build logs and evidence are under `build/decision-recovery/`.

Real vendor acceptance and full parity remain open. The full security/release
gate was not rerun and its existing Codex receipt/version blocker remains.
A separate audit at this point recorded a capacity edge with 32 protected
off-scope Codex conversations; the later protected-drafts increment above fixes
that edge while retaining version/owner boundaries and the existing limits.
No commit, push or release was made.

## October 6 daily question continuity and recovery — installed

Codex now retires superseded question history before admitting the next turn, so
old answered questions do not exhaust the existing 128-entry limit. Visible rows,
receipts, drafts and unresolved submissions retain their data. Conversation
subscriptions release unused snapshot caches; stale callbacks cannot revive a
removed/re-added scope. An immediate scope exit/re-entry also requests a fresh
snapshot through the existing scheduler. Limits and send permissions are unchanged.

Claude's documented `quota_auto_resume_fired` notification now restores running
status and clears the old waiting message. Stale/disabled resumption stays waiting;
child notifications do not resume the parent. Native QA found that moving from the
attention section into project rows retained the old rendered card. Giving those
two containers distinct row anchors fixes the card and keeps scroll targeting in
sync, without rebuilding rows for ordinary phase/time updates.

Codex “自行回复” now reuses the existing one-use input focus/reveal request. Immediate
typing works after the click; returning and reopening keeps the draft without
replaying focus. No dependency, timer, preference or service was added.

The final affected run passed **447 Core + 159 AppLib tests (606 total)**. Performance
and legal/data-flow source checks pass. Review caught and reproduced the missing
scope re-entry refresh before it was fixed. Two attempted hidden-host UI fixtures
could not exercise their intended actions and were removed; they are not counted
as product coverage. The actual native QA reproduced both the stale Claude row and
the Codex missing focus, then passed the same actions after the fixes. It also
showed question 130 with only one retained entry, its full answered receipt and
question 131 afterward. All synthetic QA used the inert store with no vendor sender.

The universal ad-hoc signed App was installed on 2026-10-06 at 13:22 UTC at the
existing T7 path; all 168 files/links match the candidate. Binary SHA-256:
`a6c5d7f638c533e1dead0ec3b1fe9de08a8d753a24dc7780295242fa68ddc2c2`.
The ordinary App reopened and displayed one running DevLand root with three
children grouped beneath it. Backup: `build/daily-recovery/previous-installed.app`.
Receipt and detailed evidence: `build/daily-recovery/installation.json` and
`build/daily-recovery/verification.md`; logs and the local QA host are under
`build/daily-recovery*`.

Actual vendor answers/quota recovery and four-tool parity remain unverified.
A read-only plugin metadata review could not establish fresh post-migration
Hermes/OpenClaw activity; this does not prove no activity occurred. The Claude
event contract uses the October 5 official archive (online re-fetch returned 403).
The full security/release gate was not rerun; the existing Codex native approval
receipt/product-version blocker remains. No commit, push or release was made.

## October 6 Claude custom-answer entry focus — installed

Clicking “自行回复” now reveals the complete input and focuses it for immediate
typing. This increment changes only the existing action surface and native editor:
a transient, one-use focus request reuses the ancestor-scroll reveal logic. Stale,
disabled, detached or non-key requests are consumed without activating the App or
retrying later. The request is cleared on navigation and is never cached in drafts.
No new dependency, timer, setting or manager was added.

All 40 affected tests pass. The first run exposed a real nested-scroll defect in
one new test; reusing the existing ancestor-clip loop fixed it, and the targeted
rerun passed. Performance source invariants also pass. Isolated native UI using
the production components verified that the first click in a key window reveals
and focuses the input, followed by typing without an extra input click or scroll.
Ordinary Return inserts a newline, and Escape/reopen preserves the draft. The QA
host used an inert TaskStore and explicit window activation; no real vendor answer
was sent. No-repeat focus behavior is covered by tests, not inferred from reopening
the QA window.

The universal signed build was installed at the existing T7 application path on
2026-10-06 at 12:30 UTC, with all 168 files/links matching the candidate. Binary
SHA-256: `ac945e20b6c544a84b7bafdc57c84e6088d29899915213bf6910cfc67846fbee`.
The ordinary App reopened successfully. The previous bundle is retained at
`build/claude-answer-focus/previous-installed.app`; the installation receipt is
`build/claude-answer-focus/installation.json`, with scoped logs and the native QA
host under `build/claude-answer-focus*`. This is scoped local verification; real
Claude acceptance and full four-tool parity remain open. Full security/release
validation was not rerun, and the earlier Codex receipt/product-version blocker
remains unresolved. No commit, push or release was made.

## October 6 Claude custom answers — installed

Claude Code questions now offer the existing choices or a multiline custom reply.
Each question keeps both drafts when switching modes; Back and closing/reopening
the island preserve the active answer. Submission uses the documented original
`questions` plus `updatedInput.answers` contract. Free text remains separate from
selected labels, preserves its exact content, and rejects blank or oversized
answers (4,096 characters / 16,384 UTF-8 bytes). The existing native editor is
reused; there is no new dependency, setting or transport.

86 affected tests pass across the targeted runs, including Hook serialization,
request lifetime, drafts, marked-text protection, editor focus, layout and
navigation. Two layout cases initially failed because the test helper mistook
clipped option rows for footer buttons; excluding scroll descendants fixed that
measurement, and the affected cases passed. Localization and performance source
checks pass. The full security script still stops at the pre-existing Codex
receipt/product-version mismatch, so full release validation is not claimed.

Isolated native UI verified a two-line Chinese draft, Command Return, Back,
Escape/reopen retention, multi-selection and the exact mixed response received by
the local TaskStore callback. No real vendor request or answer was sent. Chinese
text was supplied through native accessibility after the automation's text/paste
delivery did not preserve it in the minimal QA app; real OS IME operation remains
unverified. A QA-only collapse hold stabilized automation, and a blocked QA disk
log was replaced with an on-screen callback result. Production code was unchanged
by those test-entry corrections.

The universal signed build is installed at the existing T7 application path,
with all 168 files/links compared to the candidate. Binary SHA-256:
`8a09c532ee70a084f6b34fa186b8dec866949d023460ec584c312bd32a35e03b`.
The ordinary App reopened and showed the running DevLand session. The previous
bundle is `build/claude-free-text/previous-installed.app`; the installation receipt
and scoped logs are under `build/claude-free-text*`. No commit, push or release was
made. Actual Claude acceptance and complete four-tool parity remain open.

## October 6 answer editing focus — installed

This iteration targets uninterrupted question editing: keep the island open while
its visible, editable text view owns keyboard focus, release that protection on
focus loss/removal, and retain explicit Escape/outside-click closing. The only
production change is 47 lines in `IslandWindow.swift`, reusing existing per-owner
collapse holds and mouse tracking. No new timer, dependency or preference.

The affected run covered 33 tests. One existing navigation-host test failed its
scroll-visibility assertion, then passed its isolated rerun; the other 32 passed
initially. The performance source policy and universal signed build pass.
An isolated native question using the actual window verified continued typing,
Escape, draft retention after reopening, and the production collapse scheduler:
the QA menu's explicit hover-out trigger kept the focused editor open beyond
1.5 seconds; after returning to the list, it collapsed normally. Physical
pointer-exit timing was inconclusive with the automation tool, and no vendor
answer was sent. QA startup/focus setup corrections did not alter production code.

Installed binary: `074a5d9657968bc12dbd1d591f857aa5a08c0ce267618ebebced2e105d2a08ee`.
The previous bundle is retained in `build/editor-focus/previous-installed.app`.
The ordinary App reopened and showed Codex Desktop questions ready. Build/test
logs are under `build/editor-focus*`; installation identity is in
`build/editor-focus/installation.json`. Complete four-tool parity remains open.

## October 6 real external plugin migration — completed; fresh activity pending

The user explicitly approved enabling T7 ownership and migrating both managed
plugins with rollback copies. After system administrator authentication, Finder
enabled ownership; diskutil confirms it. Existing project, CodexFiles and App
directories remain user-owned and writable. Only the volume ownership setting
changed; no recursive permission rewrite was performed.

Both moves ran through the installed App into private directories under
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-PluginStorage/`. Hermes retains
its exact configuration and uses the verified managed link to its external
payload. OpenClaw changes only the owned plugin-load path and extra hook scan
directory; original permission values and absent fields remain unchanged.
Independent checks pass for bindings, completed transactions, current payloads,
old-source archives and byte-complete private backups. Runtime sockets remain
at their short internal paths; OpenClaw's socket instance changed during native
loading, so unchanged runtime identity is not claimed.

Hermes was normally quit from a failed-service/quitting screen and reopened to
its working main interface. A read-only connection check then restored native
approval readiness, with the existing opt-in still on. OpenClaw's official
preflight reported all active counts zero; one App safe-restart request was
accepted, and the following read-only check reports Gateway reachable. OpenClaw
approvals remain off. Both observers still await fresh current-generation activity;
no real approval decision or vendor chat message was sent. Storage, service
readiness and real decision acceptance remain distinct.

The follow-up display repair is installed as production binary
`eb60d7d7849d4a6e1c976b5c9f6f7835c996307deb581931a0874c956e3ebfc0`.
The 79 affected tests, four source policies, static review, universal signing and
exact-candidate isolated startup smoke pass. The previous `3cb351e3…` installation
is retained as a verified backup. The pinned installation receipt is timestamped
2026-10-06T10:01:30.620609Z.

Root reopened the exact installed path and verified the real Chinese Settings
page using the existing accepted restart receipt: OpenClaw still says it awaits
updated plugin activity, while the storage line only identifies the external disk
and asks to keep it connected. No restart button or repeated restart instruction
appears. OpenClaw approvals remain off; Hermes approvals remain on and show
“已启用 · 等待 Hermes 审批请求”. No restart, repair, check or send was invoked and no
preference changed during this post-install observation. This passes the scoped
accepted-receipt display case; it does not confirm fresh plugin activity or a real
decision. Unknown outcomes, current scoped activity and configuration-reset
behavior are separately covered by the state-transition regression. Root's CUA
observation and installation evidence are in `restart-guidance/verification.md`
and `restart-guidance/installed-observation.json` under the evidence directory.

Evidence and private rollback manifests:
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-plugin-migration-20261006/`.
The successful-move recovery UI completes interrupted transactions; it is not
a reverse-migration action. Retained original config/plugin copies preserve a
controlled manual rollback option without overwriting later user edits.

## October 6 native question reading — installed and scoped native acceptance passed

Paging and semantic question changes reset the reading position to the prompt.
Same-question refresh, language, text-size and height changes preserve the native
editor, draft and selection. Recovery reasons sit beside the fixed footer so long
questions cannot scroll them away. Submission rules and provider capabilities are
unchanged.

The initial removable-volume startup wait cleared, and real
native baseline interactions then ran on the extended-v2 and window-menu-v3 QA
hosts. Saved checkpoints verify Next/Previous resetting the reader to top while
retaining drafts, one asynchronous answer per send, both blocking answers in one
payload, suppression of repeated held sends, Check status without resending, and
reset cleanup of a held fake transport. Product open/back callbacks each fired
once. Eight nonauthoritative revisions retained the waiting identity; staging an
authoritative snapshot alone did not apply it, while the actual Check status
control refreshed it and restored ready state.

That baseline exposed a real defect: after refresh plus language, text-size and
height changes, the focused editor kept its identity and selected text but moved
completely outside the reader. The baseline is **not all-pass**. The repair keeps
a focused editor visible with a minimal outer-reader adjustment after reflow,
respects manual scrolling and focus loss, and cancels obsolete callbacks. Its
production editor SHA-256 is
`801b96377f9b4c01dd90145493d3654e570ffc8acd832349ee3a55ea9d5e3d65`.
Ten new regressions cover viewport retention, minimal movement, user scrolling,
focus loss, stale callbacks and marked-text preservation. The latest targeted run
passes **21 tests**, the full AppLib run passes **661 tests**, and all four source
policies pass. These results do not constitute a new full Core run or real OS IME
acceptance. The earlier navigation-host assertion repair and its passing 42-test
run remain recorded in the evidence.

Timer evidence is limited to two actual visual samples reported by the operator:
the notice was absent at **725 ms** and visible at **11.68 s**. No exact 800 ms
appearance or continuous visibility between samples is claimed. An unknown fake
send retained unknown state and the editor. A later authoritative confirmation
fixture switched the actual Surface to its answered branch and removed the
scrolled reader/editor without another send; this is **fixture confirmation, not
live vendor confirmation**. The JSON review records 12 scoped behavioral passes,
one editor-visibility failure and one inconclusive wheel attempt. The successful
scroll checkpoints followed later native scrollbar/AX operations.

The expanded offscreen matrix still covers **72 status layouts plus four receipt
images** across nine states, EN/ZH, both reading sizes and 400×300/310. These are
synthetic component pixels, not interaction evidence. Genuine OS IME composition,
VoiceOver, outer receipt duration/navigation and live vendor delivery remain
unverified. Open/back counters do not establish actual vendor launch or outer
navigation. Normal quit records unheld cleanup state; held-send reset is separate,
and neither a cleared task registry nor cancellation proves task join completion.

The repaired window-menu-v3 `candidate-v1` QA host compiles and signs; its binary
SHA-256 is `ed8d6ae83a0062c85f714092bd913050b30beaf494ffa732578b7e09333a5470`.
The second removable-volume startup wait also cleared. Scoped actual-window
acceptance passes: the focused input remains fully visible after the size,
language, height and fresh-snapshot sequence, with the same editor, draft and
selection. The size transition moves the outer reader only 153pt; after the later
height change it remains 21pt short of the bottom. Active user scrolling retains
545pt during size reflow; non-key reflow and reentry retain 934pt without focus
theft or a late reveal. Actual Next and semantic replacement reset to zero.
Native keyboard input and CmdReturn send the current answer once; another
CmdReturn and real Check status increase only the refresh count. Literal n/i did
not create marked text, so OS IME acceptance remains unverified. Independent
acceptance copies separate the original session from the post-quit AX query
that re-opened the fixture; both processes were normally quit and confirmed absent.

The new production binary is
`3cb351e3ab970b7c478120019a4b1faeee8f49bf1ca5ca1907cfed6f796a52e5`.
Universal build, strict/deep signature and unlocked isolated startup pass
(READY 961ms, eight samples, normal exit 0). This is startup evidence, not a
performance verdict. All 433 production inputs and 232 test inputs match the
frozen manifests. The ordinary app was normally quit, backed up with complete
file/symlink verification and replaced using the pinned staged installer. The new
installed binary was reverified and reopened as PID 34328. Native Chinese Settings
shows Codex questions ready and preserved checklist/preview/approval/reminder
preferences. The real queue shows two unanswered requests in one session, and an
actual native question opens with no choice selected and Send disabled. No real
answer was sent. Hermes/OpenClaw still need connection updates; Hermes approvals
remain on but temporarily unavailable, OpenClaw approvals remain off. No disk
ownership or vendor configuration was changed. The historical security-receipt
version mismatch remains unresolved; full four-tool parity is not claimed.

Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-native-question-reading-20261005/`.
The raw-checkpoint review and input hashes are in
`focused-editor-reflow/native-baseline-acceptance-review.md` and its JSON companion;
latest test and policy logs are in the same directory. Earlier pre-repair build,
startup and rendering results remain historical evidence.

## October 6 Codex long-running continuity — installed

A previously fresh, complete root rollout may now stay visible beyond its ordinary
30-minute running retention while an existing Desktop subscription confirms the
same exact running turn and source watching remains available. Original activity
timestamps remain unchanged. Incomplete, replaced or conflicting sources and loss
of current native evidence withdraw the extension neutrally. Older Hook or rollout
outcomes cannot appear as a false new completion. The existing 16-root limit,
content expiry and no-periodic-polling behavior remain intact.

The final authoritative run passed **2,216 tests** (1,569 Core + 647 AppLib),
all five stability wrappers and four source policies. One unchanged hidden-window
viewport assertion failed in the preceding run; six independent host-suite reruns
and the final full suite pass, but its intermittent cause remains undiagnosed.
All **433** build inputs and **230** test inputs match the frozen run. Universal
build, strict/deep signing and isolated launch passed. Installed binary:
`0cefd331a74998777f9ee856d2585c4bdae38e09241bc5923083c2bacbe83a4f`.
The security gate still rejects the historical 0.3.0 human receipt for 0.4.0;
later gates and complete security acceptance are not inferred.

The ordinary app displays current running activity and the real pending-question
queue. Chinese Settings confirms Codex questions ready and the preserved monitoring,
checklist, final-preview and approval preferences. A real 31-minute quiet-turn
boundary and stale cold-start recovery are **not verified** by these checks. T7
ownership was still disabled and the user's migration choice was pending at that checkpoint.
Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-codex-running-continuity-20261005/verification.md`.

## October 5 OpenClaw external plugin storage — installed

OpenClaw now has explicit external move/recovery with one verified location for
updates, individual uninstall and cross-Agent removal. It uses a real seven-file
plugin directory and preserves consent; migration installs the current renderer,
archives reviewed old source and leaves the short internal socket path intact.
Loaded build/profile/generation and live storage validation gate activity and
approval authority. No Gateway restart or new permission is implied by a move.

**2,162 full-suite tests** passed (1,515 Core + 647 AppLib), with all five
stability wrappers and four source policies. Universal build, strict/deep local
signing and isolated launch passed. All 432 build inputs match; only the reviewed
security assertion script differs from test inputs. Installed binary:
`75b54fc749ccee4b06eed5233053093d9acaa4981773c3cf94c1f459b98a1ead`.
The security gate still rejects the historical 0.3.0 human approval receipt for
0.4.0; complete security acceptance and later gates are not claimed.

Native Chinese Settings verified repeated open/cancel, correct parent-window
focus, distinct move/recovery actions and T7's noowners refusal. Hermes chooser
cancellation also returns directly to Settings. Hermes approvals remain ON and
OpenClaw OFF. Exact live config/plugin and volume state remain unchanged; no
external target was created. Actual migration awaits the user's ownership choice;
real Gateway loading and decision acceptance remain unverified. Evidence:
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-openclaw-external-storage-20261005/verification.md`.

## October 5 Hermes external plugin storage — installed

Hermes now has explicit external plugin file migration and recovery, with the
same verified location used by updates and removal. Read-only preparation comes
before runtime isolation. Moves preserve enabled state; interrupted removal
finishes its original removal. Source/location drift revokes old authority.

The complete suite passed **2,105 tests** (1,467 Core + 638 AppLib), all five
stability wrappers and the four source-policy checks. Universal build, strict/deep
local signing and isolated launch passed with all 416 build inputs unchanged.
The installed binary is
`8c572327f8d42569778e000f7eb4e668892d613eb01ee904df06dcb0b0b200e7`.
The security gate still rejects the historical 0.3.0 approval receipt for 0.4.0;
it has not passed and no current human receipt was fabricated.

Native Chinese Settings verified repeat open/cancel, separate move/recovery
controls and the preserved Hermes approval preference. The actual T7 has file
ownership ignored; selecting it correctly rejects migration. Config and plugin
bytes, identities and volume settings are unchanged. Stale automation AX/menu
state was cleared with a normal App restart; no App deadlock was established.
Settings foreground focus after chooser completion remains a recorded observation.
No real migration or fresh Hermes load is claimed. Evidence:
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-hermes-external-storage-20261005/verification.md`.

## October 5 Agent action accessibility — installed

Repeated connection actions now identify their target Agent to accessibility
clients while preserving short visible labels. Codex's two connection entrances
and reporting versus connection checks also have distinct context. Eleven control
sites and nine matched bilingual format keys changed; no operation, permission or
disabled condition changed.

Independent review, **631 AppLib tests** and all four source-policy checks passed.
This UI regression run is not an additive test total or a new full Core run.
All **409** inputs matched from tests through the universal build, with only four
inputs changed from the preceding installed increment. Signing and isolated
launch passed. The ordinary App is installed and reopened. Binary SHA-256:
`680d377ece233fc9e42f7469d54af6dbe8d10665dd31997dfc2c9d8275bfda44`.

The actual Chinese AX tree distinguishes Hermes and OpenClaw repair actions.
An Agent-qualified read-only OpenClaw check was selected by AX index successfully;
the noncurrent plugin correctly retained its configuration warning. Short visible
labels remain unchanged. No vendor update/restart or preference changed. Spoken
VoiceOver and every conditional layout remain untested; the prior current-version
human-receipt and provider-acceptance limits still apply. Evidence:
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-agent-accessibility-20261005/verification.md`.

## October 5 current OpenClaw plugin activity receipt — installed

OpenClaw connection confirmation now requires activity from the current managed
plugin implementation, separately from ordinary authenticated lifecycle activity.
Old, retained or mixed modules cannot inherit the new implementation's label;
listener replacement and configuration changes revoke the memory-only receipt.
Delayed old callbacks cannot restore it. Settings and onboarding distinguish
files prepared, Gateway reachable and current-plugin activity received without
claiming an ongoing connection or a completed restart.

The complete suite passed **2,044 tests** (1,413 Core + 631 AppLib), all five
stability wrappers and 20 repetitions of the new real loopback HTTP fixture.
Independent review and four source-policy checks passed. All **409** build
inputs matched from the final full-test snapshot through the universal build.
Strict/deep signing and isolated launch passed; the ordinary App is installed
and reopened at the stable T7 path. Binary SHA-256:
`a91511c90df9d5e6c7e106a03448b882557224a9e0cc424fb42fe3bcc54396d8`.

Native Settings confirmed Codex questions ready, checklists ON, final preview
OFF, Hermes native approvals ON and OpenClaw native approvals OFF. The actual
OpenClaw managed pack still requires updating; installing the App does not
establish a new provider receipt. The security gate still stops at the historical
0.3.0 Allow receipt versus the current 0.4.0 product. Later gates were not reached.
Earlier failed test attempts and the HTTP fixture repair are preserved; neither
real slow-body timing nor a forced same-epoch automatic-retry race was exercised.
Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-openclaw-loaded-build-20261005/verification.md`.

The ordinary Settings Repair action also updated the existing Claude configuration:
only the two direct-child Hooks were added. All ten owned definitions match the
renderer; the previous eight, permission policy and nonowned settings/Hooks stayed
unchanged. The existing canonical launcher kept its bytes, inode and modification
time, so no new internal-disk script was written. Fourteen sanitized integrity
checks passed. Claude now shows **Waiting for activity**; no new live Claude task,
decision or restart is claimed. Hermes/OpenClaw updates remain separate because
their managed-code storage and runtime path contracts need a complete migration
design before code can move to T7.

## October 5 checklist preference isolation — installed

Checklist display changes now preserve the existing Codex reader, turn witness,
once-only final transfer and recap eligibility. Disabling clears steps/pending
bodies; re-enabling accepts subsequent confirmed plan calls. A content revision
strips stale steps at publication without dropping an eligible final preview,
including a partial final JSONL record spanning the setting change.

The complete suite passed **2,020 tests** (1,391 Core + 629 AppLib), plus all
five repeated lifecycle/process checks. Independent review and four source-policy
checks passed. All **407** inputs matched across the universal build; compared
with the test snapshot only the reviewed security assertion script changed.
Runtime/bundle inputs stayed identical. Universal signing and isolated launch
passed; the ordinary App is installed and reopened. Binary SHA-256:
`1cd67355ded2411004d87f8adbcd5d5ddadf78d9489290e22a1e25c851315de3`.

Native Settings confirmed Codex questions ready, checklists ON, final preview OFF
and the complete Chinese explanation. No preferences or vendor setup changed.
Real live-turn toggling was not exercised. The corrected security script still
stops at the historical product-version receipt gate; later gates are not passed
by inference. No new sleep/recap guarantee is claimed. Evidence:
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-checklist-preferences-20261005/verification.md`.

The subsequent increment above adds a separate OpenClaw receipt for activity
from the current managed plugin build, distinct from generic authenticated activity.

## October 5 navigation increment — installed

Task navigation now waits for tmux selection and the actual host activation result.
New navigation, explicit notification reveal, leaving the current presentation,
sleep and shutdown cancel obsolete work before subsequent commands or fallback
actions. History and island navigation share this ownership. Explicit notification
navigation leaves an unrelated question editor and reveals a real list anchor,
preserving its draft; background attention leaves the editor in place.

The complete authoritative suite passed **2,010 tests** (1,381 Core + 629 AppLib),
plus all five repeated lifecycle/process checks. Three synthetic native SwiftUI
hosts verified editor/keyboard removal, stale submission rejection, retained
drafts and actual scroll-viewport visibility. Independent review and all four
source-policy checks passed. All **406** production inputs matched from tests
through the universal build. Strict/deep signing and isolated launch passed.
The ordinary App was installed and reopened at the stable T7 path. Binary SHA-256:
`81ad5564cf5b569d3ccc1e7418fde1c0940e0de700068a1846e41b9f07513dab`.

Native Settings confirmed Codex questions ready; the ordinary island expanded
and collapsed normally. Real notification clicks and user tmux sessions were
not exercised. Already submitted vendor/macOS actions cannot be retracted.
The historical approval receipt gate and four-tool real acceptance limits remain.
Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-navigation-20261005/verification.md`.

The subsequent checklist increment above preserves an eligible in-flight Codex
final reply preview without restarting its reader.

## October 5 Hermes running reconciliation increment — installed

A newly loaded Hermes observer can now supply bounded Desktop process provenance.
After a same-owner active witness and two separated idle reads, Dev Island can
silently withdraw a stale Hook-owned Running row without inventing a terminal
result or rewriting history. One bounded sampler is shared with recovery; old
reviewed observers retain their existing read compatibility without entering the
new check. Fast failures before the first active witness remain unsupported.

The complete suite passed **1,970 tests** (1,366 Core + 604 AppLib). A final
phase-budget correction then passed **53 affected Core tests**; those results
overlap and are not an additive total. Independent review and four source-policy
checks passed. All **405** production inputs matched across the universal build;
strict signing and the isolated launch check passed. The ordinary App was
installed and reopened at the stable T7 path. Binary SHA-256:
`fff07bdc56989b5ad614f05761df71fed68fa3f2792515bb7c96bbd3d42cb931`.

Native Settings confirmed Codex questions ready and the existing Hermes approval
opt-in preserved. Hermes still requires its observer update; its approval
connection was unavailable, with no running Hermes Desktop executable observed.
No vendor configuration or runtime was changed. New observer loading and real
Hermes activity acceptance remain outstanding, as does the historical approval
receipt gate. Evidence:
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-hermes-running-20261005/verification.md`.

The subsequent navigation increment above implements awaited/cancellable tmux
handoff and explicit notification navigation while preserving question drafts.

## October 5 unread completion increment — installed

Codex now has a separate, default-off unread reply reminder with a 1/2/3/5-minute
delay. It requires a future witnessed running-to-completed turn, native unread
evidence and a fresh qualifying owner observation before one generic notification.
New work, reading, lost ownership, sleep and disabling retire old candidates;
late native or notification-daemon callbacks cannot restore consumed reminders.
No native read state is written, and notification contents include no session,
title, reply or path. Same-revision read changes and independent read-client hints
are handled within the existing sixteen-root subscription limit.

The complete suite passed **1,922 tests** (1,318 Core + 604 AppLib), including
44 additions. Independent review and all four localization/privacy/data-flow/
performance source checks passed. All **401** production inputs matched across
the universal build; strict signing and the isolated launch smoke passed. The
ordinary App was installed and normally reopened at the stable T7 path. Binary
SHA-256: `5ae85d1ed6ed4eb48e98595b9c610c1fb9bdcb8e0dd943cffc8f47daf49f897f`.
Native Settings confirmed Codex questions ready, the new reminder OFF and its
complete Chinese explanation. Existing preferences were preserved. macOS currently
disables system notifications; actual unread notification delivery was not tested.

Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-reminders-20261005/verification.md`.
Follow snapshots lack request correlation, and delivery can race a native read.
The historical approval receipt gate and remaining four-tool acceptance still
apply. The subsequent Hermes increment above addresses neutral retirement of
qualified Hook-owned Running rows after positively bound native activity becomes idle.

## October 5 recovery increment — installed

Hermes recovered activity now refreshes only its original candidate identities,
withdraws unobservable or idle rows without inventing completion, and stops on
Hook takeover, bounded retry exhaustion, sleep or shutdown. Navigation failures
preserve the current panel and draft with recovery guidance; a late old handoff
cannot affect a new presentation. Native question option descriptions are also
available to VoiceOver.

The full suite passed **1,878 tests** (1,288 Core + 590 AppLib), and the existing
sleep/wake stability check passed 20 rounds. Independent review and localization,
privacy, legal/data-flow and performance source checks passed. All **399**
production inputs matched across the universal build; signing and isolated launch
passed. The ordinary App was installed and reopened at the stable T7 path, with
Codex questions ready. Binary SHA-256:
`77cb6115c3e350e70cd8e56307c072f7b4f1c31c8c347ce3b2759645616725e1`.
Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-recovery-20261005/verification.md`.

This is controlled lifecycle/navigation evidence, not a new real vendor decision
or failure acceptance. The historical receipt gate and four-tool protocol/live
acceptance limits remain. Work continues on a separate default-off Codex unread
completion reminder using the existing root-session snapshot boundary; it is not
included in the installed package above.

## October 5 continuous increment — checklists and child activity installed

The ordinary universal 0.4.0 App now includes Codex confirmed current-turn task
checklists, Claude direct child activity, OpenClaw explicitly joined direct child
activity, denser child disclosures and clearer long session titles. A measured
height race in the existing final-reply view is also fixed. These additions retain
source-specific lifecycle semantics and do not turn a child response or runtime
idle into parent success.

The full authoritative suite passed **1,845 tests** (1,261 Core + 584 AppLib).
Thirty synthetic family/checklist layouts were generated, with representative
bilingual, larger-reading and long-tail states inspected. Localization, log
privacy, legal/data-flow and performance source checks passed. The security gate
still rejects the historical 0.3.0 live approval receipt for the current 0.4.0
product; it was not relabeled or bypassed.

All **396** production inputs matched across the universal build. Strict/deep
signing, both architectures and the hermetic launch smoke passed. Executable
SHA-256 is `93d05998538758c71d69e4eb35b6f4fd84f62f8a32199862a7873eb6d798bb44`.
The App was normally restarted at the stable T7 Applications path. Actual UI
confirmed this chat's three child rows expand, Codex questions are ready and the
checklist setting and complete Chinese description are visible. Checklist is ON;
recap remains OFF. Claude/OpenClaw correctly show that their managed connections
need updating; those real configurations and the Gateway were not changed here.

Evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-continuous-20261005/verification.md`.
The remaining four-tool real acceptance and native-protocol gaps still apply.
Development continues with recovered Hermes activity and navigation feedback;
this package is an intermediate delivery, not a claim of full parity.

## October 5 earlier increment — packaged; real question display verified

- The fresh official baseline remains Vibe Island v1.0.51 (September 26); its
  dated release notes explicitly include native Codex modalities and result recaps.
  No full-parity claim follows from the existing fixture counts.
- Added the exact reviewed Codex Desktop 26.930.51102 / 13100 pair after static
  contract/signature review and a production-transport initialize-only probe.
  Unreviewed pairs remain a native fallback. The old installed App visibly stopped
  native questions after Codex updated; packaging this correction is required.
- Hermes now carries a valid official turn ID through its existing observer.
  Previously observed superseded callbacks cannot overwrite a newer pending turn.
  Missing IDs, unknown turns and bounded-cache eviction remain best-effort;
  missing upstream terminal callbacks are not converted to success.
- Optional Codex completion recaps add a default-off, successful root-turn final
  reply view (8 KiB, five minutes, memory only). Only starts observed after enabling
  are eligible. Historical and child replies are excluded; next turn, failure,
  disable and shutdown clear content. The island offers compact text and explicit
  expansion, readable Markdown, inert links and existing task-bound return.
- Real native UI access recovered: two main sessions were visible, and the current
  session's three child activities expanded without increasing root count. The real
  OpenClaw read-only check reported a reachable Gateway while leaving current-plugin
  activation unconfirmed. Native approval opt-in remains OFF.

The ordinary universal 0.4.0 App is installed at the stable T7 path; 216 unique
affected tests passed (181 Core + 35 AppLib), seven synthetic layout images were
reviewed, and 388 production input hashes matched before/after build. The real
Codex question and full form appeared after restart, with no choice preselected.
Recap opt-in and actual reply/receipt remain pending the user's answer. Hermes
managed source update succeeded and its existing native approval connection
recovered to waiting after the closed App was normally opened and checked.
OpenClaw accepted the safe restart and passed a read-only Gateway check, while
remaining explicitly waiting for fresh activity with native approvals OFF.
Detailed evidence is in `qa/vibe-experience-20261005` on the task's T7 artifact root.

At this historical checkpoint, the remaining native-protocol differences were implementation constraints as well
as acceptance work. Current Codex blocking response handlers can return `ok` and
an optimistic answered projection even when the lower send path did not deliver;
there is no separately exposed request-bound send/resolve acknowledgement in the
reviewed follower interface. This differs from the async-steer expected-turn
limitation and is not fixed by toggling blocking support on. OpenClaw's inspected
exported API provides approvals, outbound polls and model side questions, but no
verified generic pending human-question reply contract. Hermes exact owner-session
navigation remained unverified. The October 6–7 work above subsequently implemented
OpenClaw's official ordinary-question contract and verified Hermes owner-bound
navigation; Codex still lacks authoritative downstream send acceptance.

## Acceptance and implementation

| Area | Acceptance | Implementation and verification |
| --- | --- | --- |
| First connection | One ordinary App. Detected tools are discoverable without expanding an unrelated catalog. A primary action prepares the connection, with required vendor access reviewed at that action. Only new authenticated activity confirms activity. | Read-only local discovery; prepared/configured/activity states remain distinct; Hermes connect-and-enable plus a separate default-off native approval option; OpenClaw explicit safe restart request; Codex Desktop question state independent of CLI Hook setup. Enabled Hermes and accepted OpenClaw restart requests awaiting activity move to Your Agents without claiming activity or repeating setup actions. |
| Multiple requests | Questions and approvals share a stable pending list and count. No source permanently outranks another. One keyboard submission target. Switching views preserves drafts; answered items acknowledge before leaving. | One memory-only observed-order projection for Hook, Codex native questions and optional Hermes/OpenClaw native approvals. Initial simultaneous discovery preserves source order with Hook requests first because native timestamps are not comparable. Full pending count shared by capsule/panel; Hook drafts lifted to panel, exact payload checked on restoration. Native approvals count each request without duplicating an associated waiting task; OpenClaw requests without a session key remain visible without inventing a task. Background sessions grouped by full working-directory path. |
| Recovery | A connection error is understandable. Reconnection preserves drafts. Restart requests cannot silently force-stop work or claim a plugin was loaded. Unknown versions have a native fallback. | Codex desktop connection state is independent from Hook health, generation-bound and automatically retried. OpenClaw uses the reviewed official default-local safe restart, bounded process, request-only results and no automatic retry. Its separate read-only connection check reports Gateway availability without resolving a restart or proving observer activity. Unknown outcomes remain pending confirmation across Settings navigation. |
| Consistent interaction | Receipts stay visible, including when the pointer leaves. Other pending work stays accessible. No unwanted default answer. Auto-expansion is optional and independent of system banners. | Native receipt fixed above scrolling or replaces editor; Hook receipts pinned; explicit close remains possible; cleanup waits for fade-out. Mixed-list keyboard ownership follows the first displayed pending item. Native question editor owns submission only after explicit navigation. |

Global Allow/Deny shortcuts retain their documented scope: the oldest Hook permission request. They never pretend a native question can be answered by Allow/Deny. Panel Command-Return follows the visible Hook request or explicitly opened Codex question. Hermes and OpenClaw native decisions require an explicit button click and have no default keyboard decision.

## Evidence rules

- Unit tests establish state/identity/queue/process boundaries; they do not establish real vendor acceptance.
- Offscreen SwiftUI fixtures establish layout only. Current App AX/screenshot checks establish visible runtime behavior and control presence.
- Real question acceptance requires native answered evidence and a known sending surface. A received answer alone does not establish which UI sent it.
- Existing Hermes/OpenClaw activity evidence remains valid only for its documented transport/version/scenario. This work does not silently promote Preview integrations to fully supported.
- Agent-only capabilities remain honestly labeled. Hermes has a separate default-off native Desktop approval option: reviewed local identity, pending-command display, exact once/deny replies, explicit acknowledgment and neutral unknown/withdrawn states. OpenClaw execution and plugin approval support is now implemented behind its own default-off opt-in, using the existing managed Gateway plugin and a private local socket. Final affected regression passed (160 Core + 65 AppLib checks); the ordinary universal App is packaged; live acceptance of the new OpenClaw path remains outstanding. Neither path establishes real user-made decision acceptance yet. OpenClaw ordinary questions and Hermes default-local owner-bound navigation were subsequently implemented; their current evidence and limits are recorded in the October 6–7 checkpoints.

Run evidence and outstanding runtime acceptance are recorded under `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-experience-20260929/`.

## Codex subagent activity increment on 2026-10-03

**Integrated verification passed: 164 Core + 46 AppLib affected tests, including
six visually reviewed synthetic layout screenshots. The ordinary universal App
is installed and restarted; real UI confirms 1 main session with a collapsed
3-child disclosure. Further interaction/readiness checks are incomplete because
the UI automation server disconnected.** This increment addresses the visible gap where
delegated Codex work either disappeared or could be mistaken for additional
user-owned sessions. It does not establish complete four-tool parity.

- Explicit direct-parent metadata groups Codex child activity under its known
  parent. The expandable list shows fixed role labels and lifecycle status;
  capsule counts, primary selection and the overall session status use root
  sessions. A child completing does not complete its parent. Missing parents,
  cycles and over-depth chains do not become extra roots; grouping follows at
  most 16 levels and does not guess from a folder, title or shared tree ID.
- Real child requests retain their identity and place in the attention queue;
  an independently displayed request is not repeated as an activity row. The
  child activity disclosure is read-only. Child requests use the existing
  host-App activation/folder fallback, with child-thread deep links rejected.
  Native App activation and exact-session landing remain distinct acceptance
  points; exact child-session navigation has not been established.
- The existing bounded local reader is reused. Delegation/user-message content
  is not extracted into child titles or activity, and arbitrary roles/nicknames
  are not displayed. A memory-only cache of up to 4,096 relationships protects
  known children from late Hook promotion after observation pruning. Once
  identified, children do not produce independent history, history-based activity totals or lifecycle
  notifications; exact derived Hook history is removed in a source snapshot
  transaction. Writes and history clearing are serialized by publication order,
  so a final root update cannot be lost merely because a newer snapshot no
  longer contains that root. The 16-root Desktop question subscription boundary
  is unchanged.
- This uses the official Codex direct-parent contract, distinct from session-tree
  and fork identities. Claude, Hermes and OpenClaw parent grouping require their
  own source contracts and implementation; they are not included in this slice.
  Result-body previews are also not part of this implementation.
- Codex completion records with terminal `error` now show failed, using only
  its presence; no error or result body is retained. Missing/null error remains
  a normal completion, with duplicate/next-turn behavior covered by regression.

The source and data boundaries are recorded in [INTERFACE_CONTRACT.md](INTERFACE_CONTRACT.md)
and [DATA_FLOW_INVENTORY.md](DATA_FLOW_INVENTORY.md). The 210 unique affected checks and six hidden-host fixtures are recorded in
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-experience-20261003/verification.md`;
the final universal binary is `9dbd2f0ef9815468e25d612176c3cee576318af63960b86a38126df9162c8fc0`,
installed at the stable T7 App path. Strict/deep signing and all 385 source-input
hashes passed. The real island showed one main session and three existing
children; expanding them and checking Settings after restart were blocked by
a CUA server disconnect. Earlier build evidence below describes its own build. The remaining
real-world acceptance table remains the completion gate.

## Historical verification on 2026-10-02

The official Vibe Island release was checked again: **v1.0.51 remains the latest public App release**. The earlier locked-screen/UI-tool blocker has been resolved; ordinary-App verification has resumed. Full evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-experience-20261002/verification.md`.

- Codex Desktop `26.930.21537 / 12776` passed exact signed-build and read-only protocol review. The affected 50 Core + 28 AppLib tests passed; unknown-build and unknown-outcome protections remain intact. The ordinary App visibly reports Desktop questions ready and displays this thread's real questions, with explicit selection required before Send.
- The ordinary App now lives at `/Volumes/T7 Shield/MacMini/Applications/Dev Island.app`. Both the Applications entry and the older Desktop build entry point there. Previous 0.2.1 and 0.3.0 bundles are verified ZIP backups on T7 rather than extra launchers. BTM has one enabled Dev Island login entry and it points to this stable path; actual logout/login was not performed.
- Actual Settings checks confirmed core-first groups, optional other integrations, standard/larger reading controls and the default-off follow-up reminder. Welcome's Hermes action opened its exact Settings row. OpenClaw's read-only Check connection succeeded without inferring activity or restarting the Gateway.
- The ordinary Hermes Desktop was opened through its existing app. A read-only production-service probe returned idle/zero requests, and the ordinary App subsequently displayed native approvals enabled/waiting. The managed Hermes 3/3 and OpenClaw 7/7 files match production; no plugin reinstall was required.
- Real navigation exposed shared scroll offsets and a brief full-catalog loading flash on returning to Agent. The repair gives each pane its own scroll container and preserves presentation-only connection groups during fresh validation. Cached labels cannot authorize mutations or native-approval enablement; late results cannot steal a new route. Sixty affected tests and independent review passed. Welcome's preview label and OpenClaw's setup copy were also corrected. The installed replacement App passed the actual bottom-of-page → General → Notifications → Agent check, and the repeated Welcome → OpenClaw route. Final executable SHA-256: `4e7913d6b785657a1b4df244b1f3d797eb1fb0bd3dd99388a7d059fa4bef0ed6`; strict/deep signature and universal slices passed.

The separate OpenClaw native-approval opt-in is still pending. Hermes and OpenClaw idle/reachable status does not establish real pending decisions. The four-tool submission, acknowledgment, second-turn and recovery acceptance table below remains the completion gate; complete parity is not claimed.

## Implementation and package on 2026-09-30

The latest official public App baseline remains **Vibe Island v1.0.51, published 2026-09-26**. The [gap audit](vibe-gap-audit-20260930.md) and archived official evidence distinguish remaining work from earlier implementation.

- Codex Desktop `26.928.21956 / 12404` is now reviewed, including a real read-only peer/snapshot check. Native question readiness is independent of optional Hook approvals. Unknown Desktop versions have an actionable native fallback while task monitoring remains independent.
- The four core tools appear before other inactive configured integrations; active or explicitly selected tools remain visible. Discovered/configured Hermes and OpenClaw appear in Welcome and open their exact Settings row. Repeated destinations work, diagnostics finish before scrolling, and user navigation cancels a queued reveal.
- Each source's receipt needs **1.2 seconds continuously and fully visible** before automatic dismissal. Scrolling away or opening another editor cancels that clock; independent Hook IDs preserve consecutive results. Explicit panel closing dismisses receipts, including exceptionally tall ones.
- Standard/larger expanded reading options preserve compact-island and button sizing. Full Hook commands and long questions scroll while the action row remains visible. Paging returns to the question's top and preserves answers. Native text-size changes preserve the editor, draft, selection and IME composition.
- Once-only follow-up reminders default off, initially one minute, with 1/2/3/5-minute choices. Fresh pending state is checked again at emission; answered/expired/unknown/disconnected requests do not remind. OpenClaw deduplication survives bridge changes. Sleep cancels and wake restarts the interval. Bounded startup cleanup removes only old tagged reminders, with an explicit retry and late-callback protection. Welcome's Island-only choice also disables these reminders.
- An installation-bound OpenClaw safe-restart receipt saves only hashes and request metadata. Matching accepted records restore waiting for activity, unknown outcomes remain unconfirmed, and configuration changes invalidate it. Activity clears the current wait but preserves the installation receipt. Older builds' unrecorded requests cannot be reconstructed.

**Verification:** 104 Core + 197 AppLib tests passed with zero failures; the final targeted rerun passed 64 overlapping tests. Localization, runtime log privacy, performance source invariants, legal/data-flow and diff checks passed. Hidden native-host larger-text command/description layouts were also visually checked. These fixtures do not constitute real vendor decisions.

The final ordinary universal 0.4.0 App was built with unchanged production sources across both slices and passed strict deep signing verification. Executable SHA-256: `b8db52c0ac41db47ff44346b8665ac643a85346b02a05431bf4b24539a7fd751`. Full evidence: `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-experience-20260930/verification.md`.

**Historical 9/30 checkpoint: live verification was blocked by the locked Mac.** CUA's automatic unlock failed when attempting the restart; the old PID 38984 was still running, and manual unlock was requested. The final package has not yet been restarted or visually accepted. After unlock: graceful restart, verify Codex ready, core-tool Settings and Welcome routing, then actual user-selected answers/receipts. Hermes' prior opt-in and idle-backend check do not establish real pending/decision acceptance; OpenClaw approvals remain independently off pending explicit opt-in. Complete core parity is not claimed.

## Verification completed on 2026-09-29

- The combined focused run passed 127 Core and 153 AppLib tests. Subsequent receipt, attention and final polish changes passed their affected suites (42, 21 and 26 tests respectively; these overlap and are not an additional unique-test total).
- Localization, performance source invariants and whitespace checks passed. The performance check is a source-policy check, not a latency benchmark.
- Actual SwiftUI views were mounted in hidden native hosts with in-memory fixtures. Mixed queue order/count, bilingual layout, project grouping and restored Hook selections were checked. Two mixed receipt timelines close exactly once after the last receipt's duration; a quick close/reopen leaves no old callback or receipt hold. See the QA visual report for measured times and boundaries.
- Removing an existing Hook request no longer automatically reopens the island for old remaining requests. Hidden Hook cards no longer own panel keyboard shortcuts. The first displayed mixed-queue item owns the Hook shortcuts only while the panel is live.
- Task-card accessibility hints now say “Open [agent]”. Opening an application, handing off a deep link, or scheduling tmux navigation does not establish that the intended session was reached.
- The post-unlock live check exposed retained questions from completed turns in the sessions list. `NativeQuestionListPresentation` now removes known ended-turn cards and restores their ordinary task rows, while retaining current unsupported questions as neutral native fallbacks. An already-open detail retains its draft and fallback. Four additional regressions and the affected 69-test run passed.
- The user answered the new display-verification question with “显示完整清楚”. The production read-only probe confirmed its authoritative answered state, and the packaged App subsequently showed only the ordinary running session without old question cards or a pending count. The sending surface and live receipt duration were not independently captured; mounted-view timing evidence remains separate.
- The new OpenClaw restart wrapper now supplies the matching existing inline credential through its isolated child environment. Official CLI destination overrides intentionally ignore config credentials, so the previous wrapper failed before connecting. The affected 57 tests and localization checks passed. One bounded read-only `gateway.restart.preflight` using the production credential helper succeeded against the installed 2026.6.6 Gateway, with no active work at that sample. This did not request or prove a restart.
- Claude Desktop is now a display-only discovery source even when no separate `claude` CLI is installed. A desktop-only fixture reaches the detected connection group while keeping its explicit Connect action; terminal routing and access/configuration behavior are unchanged. The discovery and onboarding suites passed 13 tests.
- A real App safe-restart action exposed the official 2026.6.6 lifecycle CLI's JSON-to-stderr behavior. Native handoff metadata and replacement-process health confirm the safe restart near the user's screenshot; the App had discarded its receipt. The repaired path invokes the same coordinator through the official RPC CLI, which emits strict stdout JSON. Eight isolated native-CLI comparisons and 50 affected tests passed; the real repaired-path UI check is recorded separately in the QA log.
- The subsequent `hermes-native-approval-final-tests.log` run passed 83 Core and 43 AppLib tests, including the 128-entry receipt-capacity regression and two native layout tests. These affected suites overlap earlier runs and are not an additional unique-test total. Localization, data-flow, runtime log-privacy and performance source invariants all passed. The performance script's previous exact count of four off-main configuration operations was stale after adding the fifth, read-only OpenClaw connection check; updating that expected count retained the off-main requirements and passed.
- Hermes native approvals are independently opt-in and default off. Reviewed Desktop identity, request revision, session and send lease are checked before a single exact `once` or `deny` response. A confirmed acknowledgment shows a 1.2-second receipt; a removed request uses neutral copy; an unknown outcome retains the native fallback and is not retried. Receipts expire only while actually displayed, stale callbacks are rejected, and old terminal receipts cannot prevent a new request from entering the bounded queue. This is automated protocol/state evidence, not real Hermes decision acceptance.
- Offscreen Hermes fixtures verified complete selectable multi-line detail and command, scrolling through the final command argument, stationary visible decision buttons, and a single native fallback control for an unconfirmed result. The host does not expose SwiftUI's virtual button accessibility tree, so the layout tests do not claim a button-click or AX-activation check. Three inspected images are under `qa/hermes-native-approval-20260929/layout-v4/`.
- OpenClaw Check connection now performs one bounded read-only `gateway.restart.preflight` through the same reviewed local authentication path. It cannot restart, repair configuration, or promote reachability to task activity; a concurrent configuration refresh preserves actionable failure feedback and rejects stale results. Exact-session navigation hands the native session key to the default-local Control UI `/chat?session=` route without creating work. URL policy tests establish construction and fallback boundaries, not that the destination actually loaded.
- Connection grouping now treats already-enabled Hermes and an accepted OpenClaw restart awaiting activity as set up. Their status remains Waiting for activity; Preview labeling stays visible. Activation, update, unknown-result and recovery cases remain in Needs action, and an accepted restart no longer repeats the restart guidance.

The earlier ordinary universal 0.4.0 App was built and reopened from the same T7 bundle (PID 21207; strict/deep signature verification passed). Package identity is recorded in `hermes-native-approval-package.json`. Native menu automation then returned invalid elements and screenshots were unavailable, so that check did not verify the new Settings controls or live approval acceptance. The user subsequently explicitly opted into Hermes native approvals. A compatibility fix now recognizes the reviewed official installed Python bootstrap as well as the previously reviewed venv launcher; it verifies the exact bootstrap, source hashes and installed Python identity rather than accepting arbitrary `python -c` commands. That fix is now in the new universal package. A read-only probe linked to the same Release production service returned idle with zero pending entries against the real existing backend; this verifies bootstrap compatibility, not pending-request or decision acceptance. No real approval decision was made during these checks. Earlier package hashes and live checks describe their own builds, not the latest source changes.

The OpenClaw implementation supports execution and plugin approvals through the public typed Gateway handler context. The 9.8 adapter checks the exact native record ID, full source revision, offered choice and expiry, then awaits the manager's asynchronous resolution. Its public native-compatibility commit guard rechecks the same record, connection authority and expiry at persistence; a Promise is not acceptance. It does not use prefix lookup or replay a decision. A confirmed result means the native decision was recorded, not that a command or tool completed. The App requires both current connection readiness and an authoritative snapshot before enabling a decision. Complete local Gateway command/host/working-directory details or plugin title/description/severity are displayed; remote-node execution requests are unsupported; incomplete required execution details fall back to OpenClaw. Terminal receipts last 1.2 seconds while the approval list is visible, and the shared completion policy waits for other sources' receipts before collapse. Unsupported versions, non-default or remote/TLS destinations, and enabled native approval forwarding retain the native fallback. This implementation uses the existing App and plugin, with no new Launcher. The historical affected regression passed 160 Core and 65 AppLib checks, including mounted expiry, exact-response, lifecycle and installer boundaries. Current 9.8 packaging and runtime evidence are recorded above; live approval verification remains pending.

## Remaining real-world acceptance

This delivery does not establish complete Vibe Island feature parity. Hermes and OpenClaw remain Preview with separately optional native approval paths. OpenClaw's request-bound bridge and UI passed affected regression and are included in the installed App; real user-made decision acceptance remains outstanding. Hermes' packaged official-bootstrap compatibility fix passed the real idle-backend check; pending-request and decision acceptance remain outstanding. An observer connection alone does not enable either native approval option, and the user's Hermes opt-in does not opt them into OpenClaw approvals.

| Tool | Evidence still needed beyond the automated and layout checks |
| --- | --- |
| Codex | Independent sending-surface evidence, cross-client races and reconnect scenarios on the reviewed exact build. Blocking answers and reviewed command/file decisions are implemented, but downstream acceptance has no authoritative receipt and remains unconfirmed. Native answered-state display and post-answer/ended-turn list cleanup are confirmed. |
| Claude Code | Current real approval/question/plan-review, interruption and configuration-reload acceptance; fixture checks do not replace vendor acceptance. |
| Hermes | User opt-in is recorded; live pending-request discovery and user-made native once/deny decisions, exact cross-client removal and live receipt capture remain open. Exact early-failure terminal outcomes, repeated turns, reconnect and update/reload acceptance remain separately scoped. Owner-bound default-local navigation through the official frontend plugin was verified with an existing session; a general destination-arrival receipt is still unavailable. |
| OpenClaw | Separate user opt-in and real execution/plugin decision acceptance; real ordinary-question answer acceptance, cross-client removal, reconnect and receipt capture. Real heartbeat exclusion, fresh current-plugin observer activity and authenticated Control UI session landing remain open. The installed 9.8 runtime passed the exact production question-list probe and the ordinary App's read-only connection check; neither proves answer delivery or observer activity. Existing schema-2 complete/cancel/reset evidence stays scoped to its recorded version and scenario. |

Codex can hand off a thread URL. Claude Desktop deep-link selection depends on a captured Desktop host hint; without it the default route targets a terminal. OpenClaw can hand off the reviewed default-local Control UI `/chat?session=` URL, preserving port/basePath and strictly encoding the native key. Hermes supports verified owner-bound default-local navigation through its official frontend plugin; an existing completed session opened and hydrated in its expected native tab. Unsupported Hermes routes and ordinary-terminal fallbacks may only activate an application or open the working folder. A valid handoff does not establish a general destination-arrival receipt.

On October 6, clicking an existing OpenClaw history row in the ordinary App
opened Safari at the expected default-local `/chat?session=` route with its
encoded native session key. The reachable Control UI displayed its authentication
page; authenticated conversation landing therefore remains unverified. No token
was read, entered or saved and no connection/message/decision was submitted.
The 14:05 UTC metadata audit also reconfirmed both external plugin generations
and their managed-file identities, but found no current Hermes lease or OpenClaw
runtime entry from which to establish fresh activity. See
`build/current-experience-audit/verification.md`.

## Current implementation priorities

1. Validate a real user-owned Hermes pending approval under the user's existing opt-in; the packaged bootstrap fix has passed the real idle-backend check; keep real decision evidence separate from fixtures.
2. Verify fresh current-generation OpenClaw activity after the completed managed-plugin migration. After the user separately opts into the default-off approval capability, verify native acceptance and receipts. The earlier QA bridge plan and UDS review are historical design evidence; the implemented public typed manager path replaces the initial prefix-resolution approach. Enabled native approval forwarding remains unsupported, and its requests stay in OpenClaw. No new Launcher is needed.
3. Finish four-tool repeated-turn, simultaneous-request and recovery acceptance. Hermes exact early-failure termination and Claude already-admitted active-turn cold recovery still lack authoritative contracts. Hermes owner-bound default-local navigation is implemented and verified; do not mark idle as success or send chat text as a substitute for an ID-bound question answer.


## 2026-10-05 evening: native Codex approval visibility

Command, file-change, permissions and connector requests now join the mixed island
attention queue from the existing sixteen-root Desktop subscription. Each notice
names its source session and opens that exact local Codex conversation. There is
no new approval sender: users review the complete request and respond in Codex.
Connector auth, verification and arbitrary forms are deliberately categorical,
with no copied auth links or credentials. Request removal retires the notice; it
never fabricates a successful-decision receipt.

Snapshot refresh keeps position and attention count steady, marks the card as
refreshing and suspends follow-up reminders. Disconnect/unfollow removes notices;
old revisions, owners and epochs cannot restore them. Content-free request
fingerprints suppress repeated reminders and automatic expansion across reconnects.
Existing preferences, reading sizes and bilingual copy apply. An approval-only
snapshot still renders a list and an owner-session fallback label.

Initial 157 affected tests passed, including parser, coordinator, native connection,
question wire, mixed queue, receipt visibility, reminders and localization. Nine
hidden synthetic layouts cover both languages/sizes, refresh and approval-only
presentation. Full regression discovered one pre-existing stale expectation in
OpenClaw removal rollback: its managed pack already has seven files, but that test
still expected five. The count now includes both approval bridge files; byte-exact
restoration and successful-removal assertions remain unchanged and passed the
focused rerun. Final full-suite/build/installation evidence is recorded separately
in `qa/vibe-native-attention-20261005/verification.md` under the existing T7 evidence
root. These fixtures do not establish real native approval acceptance or four-tool
Vibe parity; native decision acknowledgement and the other documented owner/protocol
limitations remain open.


Final status for this increment: 1,768 full-suite tests passed after correcting the
old pack-count fixture; the final visibility-only shortcut guard then passed 30
focused UI/keyboard/receipt tests. Universal build, isolated launch, backup,
installation and ordinary-App panel/Settings verification completed. Full security
verification remains blocked by the checked-in native Codex approval receipt's
product-version mismatch with 0.4.0. The historical receipt was not edited. Two stale
Settings source-pattern checks were brought up to date without removing their
state/registry binding requirements. See the final evidence report above.
