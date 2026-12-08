public import Foundation

/// Source-observable Copilot Chat protocol, not a claim of official client or billing parity.
public enum CopilotProtocol {
    public static let name = "copilot-vscode"
    static let clientID = "01ab8ac9400c4e429b23"
    public static let defaultAPI = "https://api.githubcopilot.com"

    public static func endpoint(_ value: String) throws(SignInError) -> URL {
        guard let url = URL(string: value), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme == "https", let host = parts.host?.lowercased(),
            host == "githubcopilot.com" || host.hasSuffix(".githubcopilot.com"),
            parts.user == nil, parts.password == nil, parts.port == nil,
            parts.path.isEmpty || parts.path == "/", parts.query == nil, parts.fragment == nil,
            let origin = URL(string: "https://\(host)")
        else { throw .invalidResponse("Copilot API origin") }
        return origin
    }

    /// The headers of a chat request, as VS Code 1.149.1 sends them: the shared set, `X-GitHub-Api-Version: 2026-08-01`,
    /// `OpenAI-Intent: conversation-agent`, stable `X-Interaction-Id` and `X-Agent-Task-Id` across a prompt's tool loop,
    /// `X-Interaction-Type: conversation-user` / `conversation-agent`, and `X-Initiator: user` / `agent`.
    private struct RequestScope {
        let intent: String
        let interactionType: String
        let taskID: String?
    }

    static func chatHeaders(
        _ credential: CopilotCredentials,
        session: String,
        interaction: String,
        userInitiated: Bool,
        version: CopilotClientVersion
    ) -> [(name: String, value: String)] {
        requestHeaders(
            credential,
            session: session,
            version: version,
            scope: RequestScope(
                intent: "conversation-agent",
                interactionType: userInitiated ? "conversation-user" : "conversation-agent",
                taskID: interaction
            ),
            extra: [
                ("content-type", "application/json"), ("x-interaction-id", interaction),
                ("x-initiator", userInitiated ? "user" : "agent")
            ]
        )
    }

    /// The headers of a `/models` catalog request, as VS Code 1.149.1's `copilot-chat/0.77.0` sends them: no `Content-Type`
    /// on the bodyless GET, plus `OpenAI-Intent: model-access`, `X-Interaction-Type: model-access`, and `X-Agent-Task-Id`.
    static func modelHeaders(
        _ credential: CopilotCredentials,
        session: String,
        version: CopilotClientVersion
    ) -> [(name: String, value: String)] {
        requestHeaders(
            credential,
            session: session,
            version: version,
            scope: RequestScope(intent: "model-access", interactionType: "model-access", taskID: nil),
            extra: []
        )
    }

    private static func requestHeaders(
        _ credential: CopilotCredentials,
        session: String,
        version: CopilotClientVersion,
        scope: RequestScope,
        extra: [(name: String, value: String)]
    ) -> [(name: String, value: String)] {
        let request = UUID().uuidString
        return [
            ("authorization", "Bearer \(credential.accessToken)"), ("user-agent", version.userAgent),
            ("editor-version", "vscode/\(version.vscode)"), ("editor-plugin-version", "copilot-chat/\(version.chat)"),
            ("copilot-integration-id", "vscode-chat"), ("vscode-machineid", credential.machineID),
            ("editor-device-id", credential.deviceID), ("vscode-sessionid", session),
            ("x-github-api-version", "2026-08-01"), ("x-request-id", request),
            ("accept", "application/json"), ("accept-encoding", "gzip"),
            ("openai-intent", scope.intent), ("x-interaction-type", scope.interactionType),
            ("x-agent-task-id", scope.taskID ?? request)
        ] + extra
    }
}
