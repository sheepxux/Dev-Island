import Foundation

/// Privacy-minimal envelope posted by Dev Island's OpenClaw hook handler.
///
/// The Gateway's internal hook event carries message content, sender
/// identity, provider metadata and the complete configuration. The handler
/// allowlists categorical fields before loopback transit, and this struct
/// models only those, so vendor-authored text has no slot to land in.
public struct OpenClawEvent: Decodable, Sendable {
    public static let currentSchemaVersion = 2

    public enum Kind: String, Decodable, Sendable {
        case agentBootstrap = "agent:bootstrap"
        case messageReceived = "message:received"
        case messageSent = "message:sent"
        case commandNew = "command:new"
        case commandReset = "command:reset"
        case commandStop = "command:stop"
        case runStart = "run:start"
        case runEnd = "run:end"
        case runCancelled = "run:cancelled"
        case runUnobserved = "run:unobserved"
        case subagentStart = "subagent:start"
        case subagentEnd = "subagent:end"
        case subagentFailed = "subagent:failed"
        case subagentUnobserved = "subagent:unobserved"
    }

    public let schemaVersion: Int
    public let event: Kind
    /// The Gateway session key (`agent:<agent id>:<conversation>`). It is
    /// stable for the life of a conversation and is Dev Island's session
    /// identity for this source.
    public let sessionKey: String
    /// The Gateway's per-transcript id. It changes on `/new` and `/reset`,
    /// so it is carried only as an attribute and never used as the key.
    public let sessionId: String?
    public let agentId: String?
    public let cwd: String?
    public let channelId: String?
    /// `message:sent` delivery outcome as reported by the channel.
    public let success: Bool?
    /// Native observer instance and synchronous source order, shared by run
    /// observations and resets. The transcript id is never a run id.
    public let observerId: String?
    public let eventSequence: Int64?
    public let runId: String?
    public let parentSessionKey: String?
    public let parentRunId: String?
    let pluginBuild: OpenClawPluginBuildLabel?
    public let loadedStorage: OpenClawLoadedStorageIdentity?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        event: Kind,
        sessionKey: String,
        sessionId: String? = nil,
        agentId: String? = nil,
        cwd: String? = nil,
        channelId: String? = nil,
        success: Bool? = nil,
        observerId: String? = nil,
        eventSequence: Int64? = nil,
        runId: String? = nil,
        parentSessionKey: String? = nil,
        parentRunId: String? = nil,
        pluginBuild: String? = nil,
        loadedStorage: OpenClawLoadedStorageIdentity? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.event = event
        self.sessionKey = sessionKey
        self.sessionId = sessionId
        self.agentId = agentId
        self.cwd = cwd
        self.channelId = channelId
        self.success = success
        self.observerId = observerId
        self.eventSequence = eventSequence
        self.runId = runId
        self.parentSessionKey = parentSessionKey
        self.parentRunId = parentRunId
        self.pluginBuild = pluginBuild.map(OpenClawPluginBuildLabel.init)
        self.loadedStorage = loadedStorage
    }
}
