// Dev Island managed local plugin: openclaw v3
// OpenClaw 2026.6.6 (8c802aa). Managed by Dev Island; do not edit.
// The host requires hooks.allowConversationAccess=true for before_agent_run.
// Its payload is never inspected, retained, forwarded or modified.
import { observer } from "./observer.mjs"
import { installApprovalBridge } from "./approvals.mjs"
import { createOperatorApprovalsGatewayClient, startGatewayClientWhenEventLoopReady } from "openclaw/plugin-sdk/gateway-runtime"

export default {
  id: "dev-island",
  register(api) {
    if (typeof api.on !== "function" || typeof api.agent?.events?.registerAgentEventSubscription !== "function") {
      throw new Error("Dev Island requires the OpenClaw 2026.6.6 observer API")
    }
    api.on("before_agent_run", (_payload, context) => {
      try { observer.start(context) } catch {}
    })
    api.agent.events.registerAgentEventSubscription({
      id: "dev-island-lifecycle",
      streams: ["lifecycle"],
      handle(event) { try { observer.lifecycle(event) } catch {} },
    })
    installApprovalBridge(api, { loadSDK: async () => ({ createOperatorApprovalsGatewayClient, startGatewayClientWhenEventLoopReady }) })
  },
}
