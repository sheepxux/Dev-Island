# Claude Code subagent activity

Reviewed against the official [Claude Code Hooks reference](https://code.claude.com/docs/en/hooks#subagentstart) on 2026-10-05. The fetched `https://code.claude.com/docs/en/hooks.md` had SHA-256 `7f01636360dfc85f626a1127b4de362f64f76079cc2306764ea8f03c61b2305e`. This is a documentation snapshot, not an assertion of acceptance against an installed Claude Code version.

## Contract used

- `session_id` is the owner session identifier. `SubagentStart` and `SubagentStop` also supply `agent_id` and `agent_type`. The documented Stop example distinguishes the main `transcript_path` from the child's `agent_transcript_path`; Dev Island reads neither file.
- SubagentStart runs on a spawn, a resume, and each new message to an in-process team member. A new Start may therefore resume an existing child identity.
- SubagentStop means the subagent has finished responding. The same event can be emitted for internal helpers such as prompt suggestions or `/btw`, and another user Hook can keep the child running. It is a response-boundary observation, not proof of task success, final cessation, or a decision acknowledgement.
- Common Hook `agent_id` distinguishes calls from inside a child. `agent_type` alone does not: a root session launched with `--agent` can carry it too.
- The optional common `prompt_id` is documented for Claude Code v2.1.196 and later. It identifies a user prompt, not a monotonic event sequence or child invocation lease.

## Behavior

The managed Claude Hook pack now includes passive, empty-matcher `SubagentStart` and `SubagentStop` handlers. Existing installations missing those handlers show that an update is available through the existing installation flow. Developing or launching this build does not silently rewrite an installed Claude configuration.

Only an observed owner and an observed Start create child activity. A Stop with no matching Start is discarded; this suppresses unsupported internal-helper and app-restart fragments. Child identity includes the source, owner session, and agent ID, so equal agent IDs in two sessions never share a row. The displayed relationship is to the owning main session; the Hook contract does not establish a deeper nested tree.

Child events leave the root's status, timestamps, approval queue, and reply identity unchanged. In particular, finishing a child cannot complete a waiting parent or cancel its approval. Inner-agent lifecycle Hooks cannot complete or remove the main session. Permission and input requests retain the existing documented owner `session_id` used by the reply codecs.

Only a matching observed Stop changes a running child's response state. If a prompt identifier was supplied, the Start and Stop must carry the same identifier. Duplicate Stops do not extend the row's lifetime. Parent SessionEnd, parent removal, expiry, or connector restart drops child rows without reporting completion. A root Stop does not complete a still-running background child.

Children use a separate memory budget of 128 globally and 32 per owner and cannot evict foreground sessions or requests. Full budgets drop new child activity until entries retire. Running child expiry is 24 hours, finished-response expiry is two hours, both using the existing session TTLs. Agent titles are limited to 64 characters and 256 UTF-8 bytes with control characters removed. No child transcript, final response, tool input, or exact child-launch URL is read or retained. Children carry no jump target, are excluded by the existing SQLite child filter, and remain outside history and notification transitions.

## Verification and limits

`ClaudeSubagentActivityTests` exercises explicit ownership, decode boundaries, root-state isolation, malformed IDs, orphan/internal-helper suppression, cross-owner identity, prompt mismatch, duplicate Stops, resumption, end/expiry, and bounded capacity. `ClaudeHooksInstallerTests` checks passive handler installation and update detection for older managed packs. These are synthetic contract tests, not real-agent acceptance evidence.

The Hook payload has no monotonic child sequence or unique invocation ID. A delayed Stop and a newer resume of the same `agent_id` within the same `prompt_id` (or on older versions with neither prompt ID) cannot be distinguished. Another Hook may block a SubagentStop after this observer sees it. Dev Island therefore presents this as response activity and cannot claim permanent completion or exactly-once lifecycle delivery. Missed Starts are not reconstructed from transcripts, matching folders, titles, or elapsed time. Live acceptance still needs an updated managed Hook pack and a real user-run Claude delegation/resume flow.
