internal import Contracts
internal import Foundation
public import HTTPClient
internal import HTTPCore
internal import HTTPTransport
internal import Synchronization

/// ``HTTPTransport`` backed by `AemiHTTP`'s `HTTPClient` (HTTP/2 ALPN → HTTP/1.1, Network.framework TLS).
///
/// Unlike ``URLSessionTransport``, this transport transmits only the headers the request names (never injecting default `User-Agent`,
/// `Accept`, or `Accept-Language` fields), honors proxy environment variables or macOS system proxy settings, and incrementally
/// decodes `gzip`/`deflate` response bodies under a strict size ceiling while preserving unbuffered SSE delivery.
public struct AemiHTTPTransport: HTTPTransport {
    /// Process-shared transport reusing one connection pool across providers, startup auth checks, and model discovery.
    public static let shared = AemiHTTPTransport()

    private let provided: HTTPClient?
    private let lazyClient = LazyClient()
    private let maxDecompressedBytes: Int

    /// A transport over `client`, or a lazily created default client configured for long-lived streaming exchanges.
    public init(client: HTTPClient? = nil, maxDecompressedBytes: Int = 64 * 1_024 * 1_024) {
        self.provided = client
        self.maxDecompressedBytes = max(1, maxDecompressedBytes)
    }

    /// Default client policy: no injected `User-Agent`, 600 s stream idle timeout, env or system proxy, Network.framework TLS,
    /// HTTP/2 → HTTP/1.1 (matching every first-party CLI and avoiding Alt-Svc QUIC upgrades).
    public static func configuration(environment: [String: String]? = nil)
        -> HTTPClientConfiguration
    {
        let env = environment ?? ProcessInfo.processInfo.environment
        var config = HTTPClientConfiguration()
        config.userAgent = nil
        config.connectTimeout = .seconds(15)
        config.streamIdleTimeout = .seconds(600)
        config.proxy = hasProxyEnvironment(env) ? .environment : .system
        config.preferredProtocols = [.http2, .http1_1]
        config.tlsStack = .platformDefault
        config.maxRedirects = 0
        return config
    }

    /// Closes pooled connections and background protocol drivers owned by this transport.
    public func shutdown() async {
        if let provided {
            await provided.shutdown()
        } else {
            await lazyClient.shutdown()
        }
    }

    private var client: HTTPClient { provided ?? lazyClient.value }

    public func send(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
        var current = request
        var redirects = 0
        while true {
            let response = try await sendOnce(current)
            guard current.allowsRedirects,
                let next = try Self.redirectTarget(from: current, status: response.status, headers: response.headers)
            else {
                return response
            }
            // Cancel the redirect body stream so the connection can be released before following.
            _ = try? await response.collect(limit: 4_096)
            redirects += 1
            guard redirects <= Self.maxRedirects else {
                throw HTTPTransportError.failed("too many redirects")
            }
            current = next
        }
    }

    private func sendOnce(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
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
                    if coding != nil {
                        cleanHeaders.removeValue(forKey: "content-encoding")
                        cleanHeaders.removeValue(forKey: "content-length")
                    }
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

    private static func hasProxyEnvironment(_ env: [String: String]) -> Bool {
        let keys = ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"]
        return keys.contains { env[$0]?.isEmpty == false }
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

        /// Single-shot resolution gate predicate for `HeadGate` state tags:
        /// `0 = pending`, `1 = waiting`, `2 = ready`, `3 = delivered`.
        /// Only `pending` (0) or `waiting` (1) accepts a resolution, guaranteeing at-most-once settlement.
        @Proof(.realizes, .smt2("headGateAcceptsResolution"))
        @Proof(.realizes, .tla("TransportHeadGate!HeadGateSingleSettlement"))
        @Spec(
            requires: ["stateTag >= 0", "stateTag <= 3"],
            ensures: [
                "implies(stateTag <= 1, result)",
                "implies(stateTag >= 2, !result)"
            ]
        )
        static func headGateAcceptsResolution(stateTag: Int) -> Bool {
            stateTag <= 1
        }

        @Proof(.realizes, .tla("TransportHeadGate!HeadGateSingleSettlement"))
        @discardableResult
        func resolve(_ result: Result<(Int, [String: String]), any Error>) -> Bool {
            let outcome: (accepted: Bool, waiting: CheckedContinuation<(Int, [String: String]), any Error>?) =
                state.withLock { current in
                    switch current {
                        case .pending:
                            guard Self.headGateAcceptsResolution(stateTag: 0) else { return (false, nil) }
                            current = .ready(result)
                            return (true, nil)
                        case .waiting(let continuation):
                            guard Self.headGateAcceptsResolution(stateTag: 1) else { return (false, nil) }
                            current = .delivered
                            return (true, continuation)
                        case .ready:
                            _ = Self.headGateAcceptsResolution(stateTag: 2)
                            return (false, nil)
                        case .delivered:
                            _ = Self.headGateAcceptsResolution(stateTag: 3)
                            return (false, nil)
                    }
                }
            if let waiting = outcome.waiting { waiting.resume(with: result) }
            return outcome.accepted
        }

        @Proof(.realizes, .tla("TransportHeadGate!HeadGateSingleSettlement"))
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

        deinit {
            if let created = client.withLock({ $0 }) {
                Task { await created.shutdown() }
            }
        }

        var value: HTTPClient {
            client.withLock { existing in
                if let existing { return existing }
                let created = HTTPClient(configuration: AemiHTTPTransport.configuration())
                existing = created
                return created
            }
        }

        func shutdown() async {
            let created = client.withLock { existing -> HTTPClient? in
                let value = existing
                existing = nil
                return value
            }
            if let created { await created.shutdown() }
        }
    }
}
