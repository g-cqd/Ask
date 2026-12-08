internal import AemiRuntime
internal import Foundation

/// Reads a plain release version from a public endpoint under a strict byte ceiling and timeout, caching hourly via
/// ``KeptVersion`` with a 5-minute retry on failure and a build-time fallback.
struct RemoteVersion: Sendable {
    let cache: URL
    let service: URL
    let transport: any HTTPTransport
    let limit: Int
    let timeout: Double
    let headers: [(name: String, value: String)]
    let extract: @Sendable ([UInt8]) -> String?

    init(
        cache: URL,
        service: URL,
        transport: any HTTPTransport,
        limit: Int = 65_536,
        timeout: Double = 2,
        headers: [(name: String, value: String)] = [("accept-encoding", "gzip")],
        extract: @escaping @Sendable ([UInt8]) -> String?
    ) {
        self.cache = cache
        self.service = service
        self.transport = transport
        self.limit = limit
        self.timeout = timeout
        self.headers = headers
        self.extract = extract
    }

    /// The version to send at `now`: the kept one while fresh, else newly read, else last kept or `fallback`.
    func current(now: Double, fallback: String) async -> String {
        await KeptVersion(url: cache, isUsable: { $0.isPlainVersion })
            .current(now: now, fallback: fallback) { await latest() }
    }

    /// Reads and validates the remote version within `timeout`, returning nil on any failure or non-plain value.
    func latest() async -> String? {
        let (service, transport, limit, timeout, headers, extract) = (
            service, transport, limit, timeout, headers, extract
        )
        return try? await withTimeLimit(.seconds(timeout)) {
            let request = HTTPRequest(
                url: service,
                method: "GET",
                headers: headers,
                body: [],
                allowsRedirects: false
            )
            guard let reply = try? await transport.collecting(request, limit: limit), reply.status == 200 else {
                return String?.none
            }
            guard let version = extract(reply.body), version.isPlainVersion else { return String?.none }
            return version
        }
    }
}
