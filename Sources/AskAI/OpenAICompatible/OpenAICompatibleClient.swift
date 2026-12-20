public import Foundation

/// Streams responses from any server that speaks OpenAI chat completions: llama.cpp, MLX, Ollama, vLLM, LM Studio,
/// hosted gateways and OpenAI itself.
///
/// The servers agree on the request and differ in the stream, and ``OpenAIStreamDecoder`` absorbs the differences
/// measured on three of them (diary 11). No compatibility switch exists for a difference nobody has observed.
public struct OpenAICompatibleClient: Sendable {
    private let transport: any HTTPTransport
    private let exchange: OpenAIExchange

    /// A client for the server at `baseURL`.
    public init(
        transport: any HTTPTransport,
        baseURL: URL,
        apiKey: String? = nil,
        auth: ProviderAuthScheme = .bearer,
        headers: [String: String] = [:],
        compat: OpenAICompat = .default
    ) {
        self.transport = transport
        exchange = OpenAIExchange(baseURL: baseURL, apiKey: apiKey, auth: auth, headers: headers, compat: compat)
    }

    /// Sends `request` and streams the response's events. The stream throws an ``OpenAICompatibleError``.
    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        ProviderStream.events(request, using: exchange, over: transport)
    }
}
