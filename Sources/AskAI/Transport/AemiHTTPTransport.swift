internal import Foundation
public import HTTPClient
internal import HTTPCore
internal import HTTPTransport
internal import Synchronization

/// ``HTTPTransport`` backed by `AemiHTTP`'s `HTTPClient` (HTTP/1.1, HTTP/2 ALPN, HTTP/3/QUIC, Network.framework TLS).
///
/// Unlike ``URLSessionTransport``, this transport transmits only the headers the request names (never injecting default `Accept` or
/// `Accept-Language` fields), supports explicit or system HTTP CONNECT/SOCKS5 proxies, and incrementally decodes `gzip`/`deflate`
/// response bodies under a strict size ceiling while preserving unbuffered SSE delivery.
public struct AemiHTTPTransport: HTTPTransport {
    private let provided: HTTPClient?
    private let lazyClient = LazyClient()
    private let maxDecompressedBytes: Int

    /// A transport over `client`, or a lazily created default client configured for long-lived streaming exchanges.
    public init(client: HTTPClient? = nil, maxDecompressedBytes: Int = 64 * 1_024 * 1_024) {
        self.provided = client
        self.maxDecompressedBytes = max(1, maxDecompressedBytes)
    }

    /// A transport whose connections dial through an authenticated loopback HTTP `CONNECT` proxy on `127.0.0.1:port`.
    public init(loopbackHTTPSProxyPort port: Int, proxyToken token: String) {
        precondition((1 ... 65_535).contains(port), "loopback HTTPS proxy port must be in 1...65535")
        var config = Self.configuration()
        config.proxy = .server(
            ProxyHop(kind: .http, host: "127.0.0.1", port: UInt16(port), username: "ask", password: token)
        )
        config.preferredProtocols = [.http2, .http1_1]
        self.provided = HTTPClient(configuration: config)
        self.maxDecompressedBytes = config.maxResponseBodyBytes
    }

    /// Default client policy: 600 s stream idle timeout, system proxy settings, Network.framework TLS, HTTP/3 → HTTP/2 → HTTP/1.1.
    public static func configuration() -> HTTPClientConfiguration {
        var config = HTTPClientConfiguration()
        config.connectTimeout = .seconds(15)
        config.requestTimeout = .seconds(600)
        config.streamIdleTimeout = .seconds(600)
        config.proxy = .system
        config.preferredProtocols = [.http3, .http2, .http1_1]
        config.tlsStack = .platformDefault
        config.maxRedirects = 0
        return config
    }

    private var client: HTTPClient { provided ?? lazyClient.value }

    public func send(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
        let wire = try Self.makeWireRequest(request)
        let body: HTTPClientBody = request.body.isEmpty ? .empty : .bytes(request.body)
        let httpClient = client
        let limit = maxDecompressedBytes
        let (stream, continuation) = AsyncThrowingStream<[UInt8], any Error>.makeStream()
        let gate = HeadGate()

        let task = Task {
            do {
                try await httpClient.withResponse(wire, body: body) { response in
                    let headers = Self.lowercasedHeaders(response.headerFields)
                    let coding = try GzipStreamDecoder.coding(for: headers["content-encoding"])
                    var cleanHeaders = headers
                    if coding != nil { cleanHeaders.removeValue(forKey: "content-encoding") }
                    gate.resolve(.success((Int(response.status.code), cleanHeaders)))
                    try await Self.pump(response, coding: coding, limit: limit, into: continuation)
                }
            } catch {
                if gate.resolve(.failure(Self.mapError(error))) {
                    continuation.finish()
                } else {
                    continuation.finish(throwing: Self.mapStreamError(error))
                }
            }
        }
        continuation.onTermination = { _ in task.cancel() }

        let (status, headers) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (waiting: CheckedContinuation<(Int, [String: String]), any Error>) in
                gate.wait(waiting)
            }
        } onCancel: {
            task.cancel()
        }
        return HTTPStreamingResponse(status: status, headers: headers, body: stream)
    }

    private static func pump(
        _ response: HTTPClientStreamingResponse,
        coding: GzipStreamDecoder.Coding?,
        limit: Int,
        into continuation: AsyncThrowingStream<[UInt8], any Error>.Continuation
    ) async throws {
        if let coding {
            var decoder = GzipStreamDecoder(coding: coding, limit: limit)
            while let chunk = try await response.next() {
                try Task.checkCancellation()
                let decoded = try decoder.feed(chunk)
                if !decoded.isEmpty { continuation.yield(decoded) }
            }
            try decoder.finish()
        } else {
            while let chunk = try await response.next() {
                try Task.checkCancellation()
                if !chunk.isEmpty { continuation.yield(chunk) }
            }
        }
        continuation.finish()
    }

    /// Race-free single-shot handoff between the streaming task and `send(_:)` awaiting the response head.
    private final class HeadGate: Sendable {
        private enum State {
            case pending
            case waiting(CheckedContinuation<(Int, [String: String]), any Error>)
            case ready(Result<(Int, [String: String]), any Error>)
            case delivered
        }

        private let state = Mutex<State>(.pending)

        @discardableResult
        func resolve(_ result: Result<(Int, [String: String]), any Error>) -> Bool {
            let outcome: (accepted: Bool, waiting: CheckedContinuation<(Int, [String: String]), any Error>?) =
                state.withLock { current in
                    switch current {
                        case .pending:
                            current = .ready(result)
                            return (true, nil)
                        case .waiting(let continuation):
                            current = .delivered
                            return (true, continuation)
                        case .ready, .delivered:
                            return (false, nil)
                    }
                }
            if let waiting = outcome.waiting { waiting.resume(with: result) }
            return outcome.accepted
        }

        func wait(_ continuation: CheckedContinuation<(Int, [String: String]), any Error>) {
            let ready: Result<(Int, [String: String]), any Error>? = state.withLock { current in
                switch current {
                    case .pending:
                        current = .waiting(continuation)
                        return nil
                    case .ready(let result):
                        current = .delivered
                        return result
                    case .waiting, .delivered:
                        return nil
                }
            }
            if let ready { continuation.resume(with: ready) }
        }
    }

    private final class LazyClient: Sendable {
        private let client = Mutex<HTTPClient?>(nil)

        var value: HTTPClient {
            client.withLock { existing in
                if let existing { return existing }
                let created = HTTPClient(configuration: AemiHTTPTransport.configuration())
                existing = created
                return created
            }
        }
    }
}
