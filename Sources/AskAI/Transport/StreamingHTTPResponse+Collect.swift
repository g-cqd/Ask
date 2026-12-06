extension StreamingHTTPResponse {
    /// Collects the body up to `limit` bytes, throwing ``HTTPTransportError/bodyTooLarge(limit:)`` on overflow.
    public func collect(limit: Int = 1 << 20) async throws -> [UInt8] {
        var bytes: [UInt8] = []
        for try await chunk in body {
            bytes += chunk
            guard bytes.count <= limit else {
                throw HTTPTransportError.bodyTooLarge(limit: limit)
            }
        }
        return bytes
    }
}
