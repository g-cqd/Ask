internal import AemiJSON
internal import AemiJSONRPC
internal import AemiKernel

/// What each of the client's requests means (ACP v1): the methods ask answers, and the two refusals around them. Nothing but
/// `initialize` is answered before `initialize` has been (Errors, "Requests before initialization"); after it, a method ask does
/// not have is not found.
final class ACPRouter: Sendable {
    private let agent: ACPImplementation
    private let initialized = Lock(false)
    /// What the client said it can show, in the `initialize` that was answered.
    private let capabilities = Lock(ACPClientCapabilities())
    /// The sessions, when this server can make them; without, the session methods are not ask's.
    private let sessions: ACPSessions?
    /// Where updates are sent: the connection, which is made after this and so given once it exists.
    private let client = Lock<JSONRPCConnection?>(nil)
    /// What is written, which says when a request has been answered.
    private let output: ACPOutput

    init(agent: ACPImplementation, sessions: ACPSessions?, output: ACPOutput) {
        self.agent = agent
        self.sessions = sessions
        self.output = output
    }

    /// Gives the connection updates are sent on.
    func attach(_ connection: JSONRPCConnection) { client.withLock { $0 = connection } }

    /// Admits `request` where the connection reads it, in the order the client wrote its requests, and returns the work that
    /// answers it. What must follow that order is decided here: whether `initialize` has been answered, and a prompt's place
    /// among its session's prompts and cancellations.
    func admit(_ request: JSONRPCRequest) -> JSONRPCConnection.RequestWork {
        if request.method == "initialize" {
            let answer = initialize(request.params)
            return { answer }
        }
        guard initialized.withLock({ $0 }) else { return { .failure(.notInitialized(request.method)) } }
        let params = request.params
        switch (request.method, sessions) {
            case ("session/new", let sessions?):
                let client = capabilities.withLock { $0 }
                return { await self.new(params, in: sessions, client: client, answering: request.id) }
            case ("session/prompt", let sessions?): return prompt(params, in: sessions)
            case ("session/load", let sessions?) where sessions.canLoad:
                let client = asClient
                return { await sessions.load(params, client: client) }
            default: return { .failure(.methodNotFound(request.method)) }
        }
    }

    /// The client's input has ended: every turn that runs for it is stopped.
    func clientLeft() { sessions?.cancelAll() }

    /// What the client says without asking: `session/cancel`. Any other notification is ignored, as one nobody knows must be.
    func notified(_ notification: JSONRPCNotification) {
        guard notification.method == "session/cancel", let sessions,
            case .success(let turns) = sessions.turns(of: notification.params)
        else { return }
        turns.cancel()
    }

    /// `session/new`: the session's id, and after that answer what the client is told of it (its commands), since the client
    /// learns of the session from the answer and would not know whose they were before it (Slash Commands, "Advertising
    /// commands").
    private func new(
        _ params: JSON?,
        in sessions: ACPSessions,
        client: ACPClientCapabilities,
        answering id: JSONRPCID
    ) async -> Result<JSONValue, JSONRPCError> {
        await sessions.new(params, client: client)
            .map { opened in
                let session = opened.session.id
                output.after(id) { [send] in
                    for update in opened.told { await send(["sessionId": .string(session), "update": update]) }
                }
                return ["sessionId": .string(session)]
            }
    }

    /// `session/prompt`: the turn's updates go to the client as `session/update`, and the answer follows the last of them.
    private func prompt(_ params: JSON?, in sessions: ACPSessions) -> JSONRPCConnection.RequestWork {
        let turns: ACPTurns
        switch sessions.turns(of: params) {
            case .success(let found): turns = found
            case .failure(let error): return { .failure(error) }
        }
        switch ACPPrompt.text(of: params) {
            case .failure(let error): return { .failure(error) }
            case .success(let text):
                let (admitted, client) = (turns.admit(), asClient)
                return { await turns.prompt(text, admitted: admitted, client: client) }
        }
    }

    /// The client, as a turn or a replay reaches it.
    private var asClient: ACPClient {
        ACPClient(
            capabilities: capabilities.withLock { $0 },
            notify: send,
            requestPermission: requestPermission,
            elicit: elicit
        )
    }

    /// Sends one `session/update` to the client.
    @Sendable private func send(_ update: JSONValue) async {
        // try?: a client that has gone is not told; the turn goes on to its end and its session keeps what was said
        try? await client.withLock { $0 }?.notify("session/update", update)
    }

    /// Asks the client for a permission, for as long as its person takes to answer; nil when it gives no answer.
    @Sendable private func requestPermission(_ params: JSONValue) async -> JSON? {
        try? await client.withLock { $0 }?.request("session/request_permission", params, timeout: Self.patience)
    }

    /// Asks the client to show a form, for as long as its person takes to fill it; nil when it gives no answer.
    @Sendable private func elicit(_ params: JSONValue) async -> JSON? {
        try? await client.withLock { $0 }?.request("elicitation/create", params, timeout: Self.patience)
    }

    /// A person may leave a question open overnight; the connection's own two minutes would refuse the call for them.
    private static let patience: Duration = .seconds(365 * 24 * 3600)

    /// Only what is built: a saved session can be loaded when this server was given the means, and a session's MCP servers
    /// may be spoken to over HTTP (not over SSE) when it makes sessions at all.
    private func capabilities(of sessions: ACPSessions?) -> OrderedDictionary<String, JSONValue> {
        guard let sessions else { return [:] }
        var offered: OrderedDictionary<String, JSONValue> = [:]
        if sessions.canLoad { offered["loadSession"] = true }
        offered["mcpCapabilities"] = ["http": true]
        return offered
    }

    /// `initialize`: the version is ask's whatever the client named, since a client that speaks another is to be told the latest
    /// ask supports and decides for itself. The capabilities say only what is built.
    private func initialize(_ params: JSON?) -> Result<JSONValue, JSONRPCError> {
        guard let params, (try? AemiJSON.JSONDecoder().decode(ACPInitializeParams.self, from: params)) != nil else {
            return .failure(.invalidParams("initialize needs protocolVersion, an integer"))
        }
        initialized.withLock { $0 = true }
        capabilities.withLock { $0 = ACPClientCapabilities(initialize: params) }
        var info: OrderedDictionary<String, JSONValue> = ["name": .string(agent.name)]
        if let title = agent.title { info["title"] = .string(title) }
        info["version"] = .string(agent.version)
        return .success(
            [
                "protocolVersion": .int(Int64(ACPServer.protocolVersion)),
                "agentCapabilities": .object(capabilities(of: sessions)),
                "agentInfo": .object(info), "authMethods": []
            ]
        )
    }
}
