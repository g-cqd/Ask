internal import Foundation

/// Converts a neutral ``ModelRequest`` into Cloud Code's streaming ``HTTPRequest`` and decodes SSE with ``AgyStreamDecoder``.
///
/// Emits the exact header set observed from `agy 1.5.26` (`User-Agent`, `Authorization`, `Content-Type`, `Accept-Encoding: gzip`,
/// with no `Accept` header and redirects disabled).
public struct AgyExchange: WireExchange {
    public typealias Decoder = AgyStreamDecoder

    static let address = URL.constant(
        AgyCloud.baseURL.absoluteString + "/v1internal:streamGenerateContent?alt=sse"
    )

    public let session: AgySession
    public let turn: AgyConversation.Turn
    public let version: String

    /// An exchange bound to `session`, `turn`, and CLI `version`.
    public init(session: AgySession, turn: AgyConversation.Turn, version: String = AgyVersions.known) {
        self.session = session
        self.turn = turn
        self.version = version
    }

    /// Converts `request` into the exact wire ``HTTPRequest`` for Cloud Code streaming.
    public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
        let body = try AgyRequestEncoder.encode(request, project: session.projectID, turn: turn)
        let headers: [(name: String, value: String)] = [
            ("user-agent", AgyCloud.userAgent(version: version)),
            ("authorization", "Bearer " + session.accessToken),
            ("content-type", "application/json"),
            ("accept-encoding", "gzip")
        ]
        return HTTPRequest(url: Self.address, method: "POST", headers: headers, body: body, allowsRedirects: false)
    }
}
