/// Pairs a provider's outbound request conversion (`ModelRequest` → `HTTPRequest`) with its inbound SSE decoder.
///
/// Pure request conversion and pure event decoding live behind one neutral seam so every provider's wire contract can be tested
/// synchronously against recorded exchanges and streamed through ``ProviderStream``.
public protocol WireExchange: Sendable {
    /// Decodes the provider's server-sent events into neutral ``ModelEvent``s.
    associatedtype Decoder: ModelEventDecoding

    /// Converts a neutral ``ModelRequest`` into the exact ``HTTPRequest`` to transmit on the wire.
    func makeRequest(_ request: ModelRequest) throws -> HTTPRequest

    /// Whether an HTTP status code begins a valid event stream.
    func succeeds(_ status: Int) -> Bool
}

extension WireExchange {
    public func succeeds(_ status: Int) -> Bool { (200 ... 299).contains(status) }
}
