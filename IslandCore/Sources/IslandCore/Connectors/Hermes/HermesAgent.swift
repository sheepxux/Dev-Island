import Foundation

extension LocalAgentDescriptor {
    /// Hermes Agent 0.21.5, reviewed at upstream 8fe53200c7fcb65ef0650d6ede59b28d5cd761e9.
    /// Only the default profile is prepared. Hermes owns explicit plugin activation;
    /// config presence alone must never claim that the hooks are active.
    public static let hermes = LocalAgentDescriptor(
        source: "hermes",
        displayName: "Hermes Agent",
        settingsSubtitle: "Preview lifecycle and approval attention",
        releaseStage: .preview,
        hookActivationRequirement: .reviewInAgent(command: "hermes --profile default plugins enable dev-island"),
        configPath: "~/.hermes/config.yaml",
        hookEvents: [
            "on_session_start", "pre_llm_call", "pre_approval_request",
            "post_approval_response", "on_session_end", "on_session_finalize",
        ],
        hookEntryStyle: .hermesNativePlugin,
        appCandidates: ["com.nousresearch.hermes"],
        usesTerminalFallback: true,
        capabilities: AgentCapabilities(permissionRequests: .observeOnly),
        hookCommandRenderer: { event, port in
            hermesHookCommand(event: event, port: port)
        },
        decodeEvent: { data in
            (Self.decodePayload(data) as HermesEvent?)?.normalized
        }
    )

    /// Hermes uses POSIX argv splitting and shell=False. A fixed /bin/sh
    /// argv explicitly expands HOME inside quotes, including homes with spaces.
    /// All arguments are descriptor constants; vendor input only uses stdin.
    static func hermesHookCommand(event: String, port: Int) -> String {
        "/bin/sh -c '\"${HOME}/Library/Application Support/island-app/bin/dev-island-hook\" --route /hooks/hermes --event \(event) --port \(port) || true'"
    }
}
