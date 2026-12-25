internal import AemiKernel
internal import Foundation
public import HTTPClient
internal import HTTPCore
internal import HTTPTransport

/// ``HTTPTransport`` backed by `AemiHTTP`'s `HTTPClient` (HTTP/2 ALPN → HTTP/1.1, Network.framework TLS).
///
/// Unlike ``URLSessionTransport``, this transport transmits only the headers the request names (never injecting default `User-Agent`,
/// `Accept`, or `Accept-Language` fields), honors proxy environment variables or macOS system proxy settings, incrementally decodes
/// `gzip`/`deflate` response bodies under a strict size ceiling, recycles stale connection pools on failures or macOS network path
/// changes, and enforces layered head vs. mid-stream idle timeouts so blackholed sockets recover in seconds rather than hanging.
public struct AemiHTTPTransport: HTTPTransport {
    /// Process-shared transport reusing one connection pool across providers, startup auth checks, and model discovery.
    public static let shared = AemiHTTPTransport()

    /// Default head / first-byte idle timeout (180 s) before any stream chunks arrive.
    public static let defaultHeadTimeout: Duration = .seconds(180)
    /// Default mid-stream idle timeout (90 s) once response bytes have begun flowing.
    public static let defaultStreamIdleTimeout: Duration = .seconds(90)

    private let provided: HTTPClient?
    private let pool: ClientPool
    private let maxDecompressedBytes: Int
    private let streamIdleTimeout: Duration

    /// A transport over `client`, or a lazily created pool configured for long-lived streaming exchanges.
    public init(
        client: HTTPClient? = nil,
        maxDecompressedBytes: Int = 64 * 1_024 * 1_024,
        headTimeout: Duration = AemiHTTPTransport.defaultHeadTimeout,
        streamIdleTimeout: Duration = AemiHTTPTransport.defaultStreamIdleTimeout
    ) {
        self.provided = client
        self.maxDecompressedBytes = max(1, maxDecompressedBytes)
        self.streamIdleTimeout = streamIdleTimeout
        self.pool = ClientPool(monitorsNetwork: client == nil) {
            HTTPClient(configuration: AemiHTTPTransport.configuration(headTimeout: headTimeout))
        }
    }

    /// Test-injectable initializer allowing custom client factories, fast timeouts, and deterministic path simulation.
    init(
        maxDecompressedBytes: Int = 64 * 1_024 * 1_024,
        streamIdleTimeout: Duration = AemiHTTPTransport.defaultStreamIdleTimeout,
        monitorsNetwork: Bool = false,
        makeClient: @escaping @Sendable () -> HTTPClient
    ) {
        self.provided = nil
        self.maxDecompressedBytes = max(1, maxDecompressedBytes)
        self.streamIdleTimeout = streamIdleTimeout
        self.pool = ClientPool(monitorsNetwork: monitorsNetwork, makeClient: makeClient)
    }

    /// Default client policy: no injected `User-Agent`, 15 s connect timeout, 180 s head/first-byte timeout,
    /// env or system proxy, Network.framework TLS, HTTP/2 → HTTP/1.1 (avoiding Alt-Svc QUIC upgrades).
    public static func configuration(
        environment: [String: String]? = nil,
        headTimeout: Duration = AemiHTTPTransport.defaultHeadTimeout
    ) -> HTTPClientConfiguration {
        let env = environment ?? ProcessInfo.processInfo.environment
        var config = HTTPClientConfiguration()
        config.userAgent = nil
        config.connectTimeout = .seconds(15)
        config.streamIdleTimeout = headTimeout
        config.proxy = hasProxyEnvironment(env) ? .environment : .system
        config.preferredProtocols = [.http2, .http1_1]
        config.tlsStack = .platformDefault
        config.maxRedirects = 0
        return config
    }

    /// Drops pooled connections so subsequent requests dial fresh sockets; if `reason` is given, aborts in-flight requests immediately.
    public func resetConnections(reason: String?) {
        guard provided == nil else { return }
        pool.recycle(abortReason: reason)
    }

    public func resetConnections() { resetConnections(reason: nil) }

    /// Closes pooled connections, stops network path monitoring, and shuts down background protocol drivers.
    public func shutdown() async {
        if let provided {
            await provided.shutdown()
        } else {
            await pool.shutdown()
        }
    }

    /// Current generation of the internal connection pool (exposed for tests).
    var poolGeneration: UInt64 { pool.currentGeneration }

    /// Feeds a synthetic network path snapshot into the pool (exposed for deterministic tests).
    func simulatePathUpdate(_ snapshot: NetworkPathSnapshot) { pool.handlePathUpdate(snapshot) }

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
            _ = try? await response.collect(limit: 4_096)
            redirects += 1
            guard redirects <= Self.maxRedirects else {
                throw HTTPTransportError.failed("too many redirects")
            }
            current = next
        }
    }

    private struct StreamAttempt: Sendable {
        let httpClient: HTTPClient
        let generation: UInt64
        let usesPool: Bool
        let pool: ClientPool
        let registrationID: UInt64?
        let gate: HeadGate
        let abortReason: AbortReasonBox
        let abortRequest: @Sendable (String) -> Void
        let continuation: AsyncThrowingStream<[UInt8], any Error>.Continuation
    }

    private func sendOnce(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
        let wire = try Self.makeWireRequest(request)
        let body: HTTPClientBody = request.body.isEmpty ? .empty : .bytes(request.body)
        let (httpClient, generation): (HTTPClient, UInt64) = provided.map { ($0, 0) } ?? pool.acquire()
        let (stream, continuation) = AsyncThrowingStream<[UInt8], any Error>.makeStream()
        let gate = HeadGate()
        let abortReason = AbortReasonBox()
        let taskHolder = Lock<Task<Void, Never>?>(nil)
        let abortRequest: @Sendable (String) -> Void = { reason in
            abortReason.setIfUnset(reason)
            gate.resolve(.failure(HTTPTransportError.failed(reason)))
            taskHolder.withLock { $0 }?.cancel()
        }
        let registrationID = provided == nil ? pool.register(generation: generation, abort: abortRequest) : nil
        let attempt = StreamAttempt(
            httpClient: httpClient,
            generation: generation,
            usesPool: provided == nil,
            pool: pool,
            registrationID: registrationID,
            gate: gate,
            abortReason: abortReason,
            abortRequest: abortRequest,
            continuation: continuation
        )
        let task = launchStreamTask(wire: wire, body: body, attempt: attempt)
        taskHolder.withLock { $0 = task }
        if let reason = abortReason.value {
            gate.resolve(.failure(HTTPTransportError.failed(reason)))
            task.cancel()
        }
        continuation.onTermination = { _ in task.cancel() }
        let (status, headers) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (waiting: CheckedContinuation<(Int, [String: String]), any Error>) in
                gate.wait(waiting)
            }
        } onCancel: {
            gate.resolve(.failure(CancellationError()))
            task.cancel()
        }
        return HTTPStreamingResponse(status: status, headers: headers, body: stream)
    }

    private func launchStreamTask(
        wire: HTTPCore.HTTPRequest,
        body: HTTPClientBody,
        attempt: StreamAttempt
    ) -> Task<Void, Never> {
        let (limit, idleLimit) = (maxDecompressedBytes, streamIdleTimeout)
        return Task {
            defer {
                if let registrationID = attempt.registrationID { attempt.pool.unregister(registrationID) }
                let fallback: any Error =
                    attempt.abortReason.value.map(HTTPTransportError.failed)
                    ?? HTTPTransportError.failed("connection closed")
                if attempt.gate.resolve(.failure(fallback)) { attempt.continuation.finish() }
            }
            do {
                try await attempt.httpClient.withResponse(wire, body: body) { response in
                    let headers = Self.lowercasedHeaders(response.headerFields)
                    let coding = try GzipStreamDecoder.coding(for: headers["content-encoding"])
                    var cleanHeaders = headers
                    if coding != nil {
                        cleanHeaders.removeValue(forKey: "content-encoding")
                        cleanHeaders.removeValue(forKey: "content-length")
                    }
                    attempt.gate.resolve(.success((Int(response.status.code), cleanHeaders)))
                    try await Self.pump(
                        response,
                        coding: coding,
                        limit: limit,
                        idleTimeout: idleLimit,
                        onStall: attempt.abortRequest,
                        into: attempt.continuation
                    )
                }
            } catch {
                Self.settleFailure(error, for: attempt)
            }
        }
    }

    private static func settleFailure(_ error: any Error, for attempt: StreamAttempt) {
        if let reason = attempt.abortReason.value {
            if attempt.usesPool { attempt.pool.recycle(ifOnGeneration: attempt.generation) }
            if attempt.gate.resolve(.failure(HTTPTransportError.failed(reason))) {
                attempt.continuation.finish()
            } else {
                attempt.continuation.finish(throwing: HTTPTransportError.interrupted(reason))
            }
            return
        }
        if attempt.usesPool, shouldRecyclePool(on: error) {
            attempt.pool.recycle(ifOnGeneration: attempt.generation)
        }
        if attempt.gate.resolve(.failure(mapError(error))) {
            attempt.continuation.finish()
        } else {
            attempt.continuation.finish(throwing: mapStreamError(error))
        }
    }

    private static func hasProxyEnvironment(_ env: [String: String]) -> Bool {
        let keys = ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"]
        return keys.contains { env[$0]?.isEmpty == false }
    }
}
