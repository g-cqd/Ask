public import AemiMCP
public import AskAI

/// Adapts ask's `HTTPTransport` to `MCPHTTPClient`; `HTTPRequest` and `HTTPStreamingResponse` are already the same
/// underlying `HTTPClientSeam` types, so requests and replies pass through with zero copying.
public struct MCPHTTPBridge: MCPHTTPClient {
    private let transport: any HTTPTransport

    public init(_ transport: any HTTPTransport) {
        self.transport = transport
    }

    public func send(_ request: MCPHTTPRequest) async throws -> MCPHTTPResponse {
        try await transport.send(request)
    }
}
