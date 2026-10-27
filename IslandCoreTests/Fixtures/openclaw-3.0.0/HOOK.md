---
name: dev-island
description: "Dev Island managed local hook: observes session resets"
metadata:
  { "openclaw": { "emoji": "🏝", "events": ["command:new", "command:reset"], "os": ["darwin"] } }
---
# Dev Island managed local plugin: openclaw
Managed by Dev Island; do not edit. Shares reset ordering with the native observer at http://127.0.0.1:7824/hooks/openclaw. Only session/run identity, workspace path and categorical lifecycle state are sent; no message content is sent.
