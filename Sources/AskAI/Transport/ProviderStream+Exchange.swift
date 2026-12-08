extension ProviderStream {
    /// Converts `request` via `exchange`, transmits it over `transport`, and streams decoded ``ModelEvent``s.
    ///
    /// A request-conversion failure (such as an unsupported ``ThinkingControl``) is delivered through the returned stream before
    /// anything touches `transport`.
    static func events<Exchange: WireExchange>(
        _ request: ModelRequest,
        using exchange: Exchange,
        over transport: any HTTPTransport
    ) -> AsyncThrowingStream<ModelEvent, any Error> {
        let http: HTTPRequest
        do { http = try exchange.makeRequest(request) } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return events(http, over: transport, decoder: Exchange.Decoder.self, succeeds: exchange.succeeds)
    }
}
