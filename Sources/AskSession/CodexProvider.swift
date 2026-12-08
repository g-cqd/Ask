internal import AskAI
internal import AskAgentCore
internal import Foundation

/// Adapts the Codex backend to the loop, taking the credentials per request so a long run survives a refresh.
struct CodexProvider: ModelProvider {
    let access: CodexAccess
    let transport: any HTTPTransport
    /// One identifier for this run, shared by its requests so the server can cache the prompt between them.
    let session: String
    let versions: CodexVersions?
    /// Remembers for this run that the server refused replayed reasoning, so it is not sent again.
    let replay = ReasoningReplayGate()

    init(access: CodexAccess, transport: any HTTPTransport, session: String, versions: CodexVersions? = nil) {
        self.access = access
        self.transport = transport
        self.session = session
        self.versions = versions
    }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let (access, transport, session, versions, replay) = (access, transport, session, versions, replay)
        return ModelStream.after {
            let now = Date().timeIntervalSince1970
            let credentials = try await access.credentials(now: now)
            let version = await versions?.current(now: now) ?? CodexVersions.known
            let client = ResponsesClient.codex(
                transport: transport,
                credentials: credentials,
                session: session,
                version: version,
                replay: replay
            )
            return client.stream(request)
        }
    }
}
