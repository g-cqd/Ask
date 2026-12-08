import AemiJSON
import Foundation
import Synchronization

@testable import AskAI

/// An isolated, zero-network HTTP transport that replays scripted provider exchanges by route and records every outgoing request.
///
/// Unlike ``SequencedTransport`` (which answers in blind FIFO order and repeats its last entry), ``ReplayTransport`` matches
/// requests by `(method, host, path, query)` and throws on any unscripted or extra call so unexpected traffic fails loudly.
final class ReplayTransport: HTTPTransport {
    /// A route key matching an outgoing HTTP request.
    struct Route: Hashable, Sendable, CustomStringConvertible {
        let method: String
        let scheme: String
        let host: String
        let port: Int?
        let path: String
        let query: String?

        init(
            _ method: String,
            scheme: String = "https",
            host: String,
            port: Int? = nil,
            path: String,
            query: String? = nil
        ) {
            self.method = method.uppercased()
            self.scheme = scheme.lowercased()
            self.host = host.lowercased()
            self.port = port
            self.path = path
            self.query = query
        }

        init(request: HTTPRequest) {
            let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
            self.method = request.method.uppercased()
            self.scheme = (components?.scheme ?? "https").lowercased()
            self.host = (components?.host ?? "").lowercased()
            self.port = components?.port
            self.path = components?.path ?? request.url.path
            self.query = components?.percentEncodedQuery
        }

        var description: String {
            let portSuffix = port.map { ":\($0)" } ?? ""
            let suffix = query.map { "?\($0)" } ?? ""
            return "\(method) \(scheme)://\(host)\(portSuffix)\(path)\(suffix)"
        }
    }

    /// One scripted HTTP response to replay on a matching route.
    enum Reply: Sendable {
        case body(status: Int = 200, headers: [String: String] = [:], chunks: [[UInt8]])
        case failure(any Error)

        static func json(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> Reply {
            var all = ["content-type": "application/json; charset=UTF-8"]
            for (name, value) in headers { all[name.lowercased()] = value }
            return .body(status: status, headers: all, chunks: [Array(text.utf8)])
        }

        static func sse(_ text: String, status: Int = 200, chunkSize: Int? = nil) -> Reply {
            let bytes = Array(text.utf8)
            let chunks: [[UInt8]]
            if let chunkSize, chunkSize > 0, bytes.count > chunkSize {
                chunks = stride(from: 0, to: bytes.count, by: chunkSize)
                    .map {
                        Array(bytes[$0 ..< Swift.min($0 + chunkSize, bytes.count)])
                    }
            } else {
                chunks = [bytes]
            }
            return .body(status: status, headers: ["content-type": "text/event-stream"], chunks: chunks)
        }
    }

    /// One captured outgoing request, with helpers for wire-contract assertions.
    struct Recorded: Sendable {
        let route: Route
        let request: HTTPRequest

        var bodyText: String { String(decoding: request.body, as: UTF8.self) }

        func headers(_ name: String) -> [String] {
            let target = name.lowercased()
            return request.headers.filter { $0.name.lowercased() == target }.map(\.value)
        }

        func header(_ name: String) -> String? { headers(name).first }

        func jsonBody() throws -> JSON { try AemiJSON.parse(request.body).root }
    }

    /// Why a replay call was rejected before any network could be touched.
    enum Failure: Error, Equatable, CustomStringConvertible {
        case unexpectedRoute(String)
        case exhaustedRoute(String)

        var description: String {
            switch self {
                case .unexpectedRoute(let route): "ReplayTransport received unscripted request: \(route)"
                case .exhaustedRoute(let route): "ReplayTransport ran out of scripted replies for: \(route)"
            }
        }
    }

    private struct State: Sendable {
        var scripts: [Route: [Reply]]
        var recorded: [Recorded] = []
    }

    private let state: Mutex<State>

    init(_ routes: [(Route, [Reply])]) {
        var map: [Route: [Reply]] = [:]
        for (route, replies) in routes { map[route, default: []].append(contentsOf: replies) }
        state = Mutex(State(scripts: map))
    }

    /// Every captured outgoing request, in send order.
    var recorded: [Recorded] { state.withLock { $0.recorded } }

    /// Every captured request whose path matches `path`.
    func recorded(path: String) -> [Recorded] { recorded.filter { $0.route.path == path } }

    /// Whether every scripted reply across all routes has been consumed.
    var isFullyConsumed: Bool { state.withLock { $0.scripts.values.allSatisfy(\.isEmpty) } }

    func send(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
        let route = Route(request: request)
        let reply: Reply = try state.withLock { state in
            state.recorded.append(Recorded(route: route, request: request))
            guard var queue = state.scripts[route] else { throw Failure.unexpectedRoute(route.description) }
            guard !queue.isEmpty else { throw Failure.exhaustedRoute(route.description) }
            let next = queue.removeFirst()
            state.scripts[route] = queue
            return next
        }
        switch reply {
            case .failure(let error): throw error
            case .body(let status, let headers, let chunks):
                var lowered: [String: String] = [:]
                for (name, value) in headers { lowered[name.lowercased()] = value }
                let (body, continuation) = AsyncThrowingStream<[UInt8], any Error>.makeStream()
                for chunk in chunks { continuation.yield(chunk) }
                continuation.finish()
                return HTTPStreamingResponse(status: status, headers: lowered, body: body)
        }
    }
}
