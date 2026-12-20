// Dev Island managed local plugin: openclaw v2
// OpenClaw 2026.6.6 (8c802aa). Managed by Dev Island; do not edit.
import { observer } from "./observer.mjs"

export default async function handler(event) {
  try { observer.reset(event) } catch {}
}
