public import Foundation
internal import Synchronization

/// ``HTTPTransport`` over URLSession, delivering the body in the chunks the system receives.
///
/// The default session is created on the first request, not with the transport: creating a URLSession loads
/// the networking stack, which a screen that has not sent anything yet should not pay for at launch.
public struct URLSessionTransport: HTTPTransport {
    private let provided: URLSession?
    private let lazySession = LazySession()

    /// A transport on `session`, by default an ephemeral one, created on first use: no cookies, cache or
    /// credentials on disk.
    public init(session: URLSession? = nil) { self.provided = session }

    /// An ephemeral transport whose HTTPS requests dial through an authenticated loopback `CONNECT` proxy on `127.0.0.1:port`
    /// (`PinnedPublicTransport`, CRIT-05).
    public init(loopbackHTTPSProxyPort port: Int, proxyToken token: String) {
        let config = Self.configuration()
        config.connectionProxyDictionary = [
            "HTTPSEnable": 1,
            "HTTPSProxy": "127.0.0.1",
            "HTTPSPort": port
        ]
        provided = URLSession(
            configuration: config,
            delegate: LoopbackProxyDelegate(port: port, token: token),
            delegateQueue: nil
        )
    }

    private var session: URLSession { provided ?? lazySession.value }

    /// Ephemeral (no cookies, cache or credentials on disk), and patient: URLSession's default gives up after 60 s without data, and a
    /// provider reading a very long prompt can be silent longer than that before its first event. 600 s is what the providers' own
    /// clients wait (anthropic-sdk-python and openai-python, `DEFAULT_TIMEOUT`). Stopping the turn ends a wait sooner.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        return configuration
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        for header in request.headers { urlRequest.addValue(header.value, forHTTPHeaderField: header.name) }
        urlRequest.httpBody = request.body.isEmpty ? nil : Data(request.body)

        let (body, continuation) = AsyncThrowingStream<[UInt8], any Error>.makeStream()
        let task = session.dataTask(with: urlRequest)
        let delegate = StreamingDelegate(body: continuation, allowsRedirects: request.allowsRedirects)
        task.delegate = delegate
        continuation.onTermination = { termination in
            if case .cancelled = termination { task.cancel() }
        }
        let (status, headers) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (head: CheckedContinuation<(Int, [String: String]), any Error>) in
                delegate.awaitHead(head)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
        return HTTPStreamingResponse(status: status, headers: headers, body: body)
    }

    /// An ephemeral session made once, on first use, by whichever request needs it first.
    private final class LazySession: Sendable {
        private let session = Mutex<URLSession?>(nil)

        var value: URLSession {
            session.withLock { existing in
                if let existing { return existing }
                let created = URLSession(configuration: URLSessionTransport.configuration())
                existing = created
                return created
            }
        }
    }

    /// Bridges one data task's delegate callbacks to a status continuation and a body stream.
    private final class StreamingDelegate: NSObject, URLSessionDataDelegate, Sendable {
        private let body: AsyncThrowingStream<[UInt8], any Error>.Continuation
        /// Resumed exactly once: by the response, or by completion when no response came.
        private let head = Mutex<CheckedContinuation<(Int, [String: String]), any Error>?>(nil)

        private let allowsRedirects: Bool

        init(body: AsyncThrowingStream<[UInt8], any Error>.Continuation, allowsRedirects: Bool) {
            self.body = body
            self.allowsRedirects = allowsRedirects
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard allowsRedirects, let target = request.url, let source = task.currentRequest?.url else {
                completionHandler(nil)
                return
            }
            let srcScheme = source.scheme?.lowercased()
            let dstScheme = target.scheme?.lowercased()
            if srcScheme == "https", dstScheme != "https" {
                completionHandler(nil)
                return
            }
            let sameOrigin =
                srcScheme == dstScheme
                && source.host?.lowercased() == target.host?.lowercased()
                && (source.port ?? (srcScheme == "https" ? 443 : 80))
                    == (target.port ?? (dstScheme == "https" ? 443 : 80))
            if sameOrigin {
                completionHandler(request)
                return
            }
            var stripped = request
            for name in request.allHTTPHeaderFields?.keys ?? [:].keys
            where AemiHTTPTransport.sensitiveRedirectHeaders.contains(name.lowercased()) {
                stripped.setValue(nil, forHTTPHeaderField: name)
            }
            completionHandler(stripped)
        }

        func awaitHead(_ continuation: CheckedContinuation<(Int, [String: String]), any Error>) {
            head.withLock { $0 = continuation }
        }

        /// The completion-handler form runs on the session's serial delegate queue with the data and completion
        /// callbacks, so their order is the delivery order. The `async` form's ordering relative to them is not
        /// documented. It passes the same tests; no race was observed, so this is a choice for a stated
        /// guarantee, not a fix.
        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            let http = response as? HTTPURLResponse
            // Header names are case-insensitive; lowercased keys make lookups exact.
            var headers: [String: String] = [:]
            for (name, value) in http?.allHeaderFields ?? [:] {
                if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
            }
            head.withLock { $0.take() }?.resume(returning: (http?.statusCode ?? 0, headers))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            body.yield([UInt8](data))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let cancelled = (error as? URLError)?.code == .cancelled
            let reason = error.map { Self.reason($0, idle: session.configuration.timeoutIntervalForRequest) }
            if let pending = head.withLock({ $0.take() }) {
                pending.resume(
                    throwing: cancelled ? CancellationError() : HTTPTransportError.failed(reason ?? "no response")
                )
            }
            // Only the system's own description reaches a person: an NSError described whole is its user-info dump.
            if cancelled {
                body.finish(throwing: CancellationError())
            } else if let reason {
                body.finish(throwing: HTTPTransportError.interrupted(reason))
            } else {
                body.finish()
            }
        }

        /// The system's sentence for `error`, or how long the connection was quiet when that is why it ended.
        private static func reason(_ error: any Error, idle: TimeInterval) -> String {
            if (error as? URLError)?.code == .timedOut { return "no data arrived for \(Int(idle)) seconds" }
            return error.localizedDescription
        }
    }

    private final class LoopbackProxyDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        private let port: Int
        private let token: String

        init(port: Int, token: String) {
            self.port = port
            self.token = token
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let space = challenge.protectionSpace
            if space.isProxy(), space.host == "127.0.0.1", space.port == port {
                completionHandler(
                    .useCredential,
                    URLCredential(user: "ask", password: token, persistence: .none)
                )
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }
    }
}
