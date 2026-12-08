public import Foundation

/// Streams responses from any server that speaks the Responses API: OpenAI, the ChatGPT subscription's backend, and
/// llama.cpp, through ``ResponsesExchange`` and ``ProviderStream``.
public struct ResponsesClient: Sendable {
    private let transport: any HTTPTransport
    private let baseURL: URL
    private let apiKey: String?
    private let headers: [String: String]
    private let dialect: ResponsesDialect
    private let replay: ReasoningReplayGate?

    /// A client for the server at `baseURL`.
    /// - Parameters:
    ///   - transport: what sends the requests.
    ///   - baseURL: the API root; requests go to `responses` beneath it.
    ///   - apiKey: sent as a bearer token; local servers usually need none.
    ///   - headers: extra headers the server asks for.
    ///   - dialect: how this server's requests differ from the plain API's.
    ///   - replay: remembers a refusal of replayed reasoning for the run; nil retries each time it is refused.
    public init(
        transport: any HTTPTransport,
        baseURL: URL,
        apiKey: String? = nil,
        headers: [String: String] = [:],
        dialect: ResponsesDialect = .standard,
        replay: ReasoningReplayGate? = nil
    ) {
        self.transport = transport
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.headers = headers
        self.dialect = dialect
        self.replay = replay
    }

    /// Sends `request` and streams the response's events. The stream throws an ``OpenAICompatibleError``.
    ///
    /// When the request replays reasoning and the server refuses it as unverifiable before any event, the request is sent
    /// once more without that reasoning, the person is told, and later requests of the run skip replay.
    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        if let problem = request.thinking?.responsesProblem { return problem.failedStream }
        let replaying =
            dialect.replaysReasoning && replay?.isOpen != false
            && ResponsesRequestEncoder.carriesReplayableReasoning(request)
        var sent = dialect
        sent.replaysReasoning = replaying
        let firstExchange = ResponsesExchange(baseURL: baseURL, apiKey: apiKey, headers: headers, dialect: sent)
        let first = ProviderStream.events(request, using: firstExchange, over: transport)
        guard replaying else { return first }
        var withoutReplay = dialect
        withoutReplay.replaysReasoning = false
        let retryExchange = ResponsesExchange(
            baseURL: baseURL,
            apiKey: apiKey,
            headers: headers,
            dialect: withoutReplay
        )
        let (transport, gate) = (transport, replay)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var delivered = false
                do {
                    for try await event in first {
                        delivered = true
                        continuation.yield(event)
                    }
                    continuation.finish()
                    return
                } catch let error as OpenAICompatibleError where !delivered && error.rejectsReplayedReasoning {
                    gate?.close()
                    continuation.yield(
                        .notice(
                            "The server could not verify the reasoning ask sent back, so this run continues without it."
                        )
                    )
                } catch {
                    continuation.finish(throwing: error)
                    return
                }
                do {
                    for try await event in ProviderStream.events(request, using: retryExchange, over: transport) {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
