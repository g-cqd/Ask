internal import Contracts
internal import Foundation
internal import HTTPClient
internal import HTTPCore

extension AemiHTTPTransport {
    static let maxRedirects = 5

    static func makeWireRequest(_ request: HTTPRequest) throws(HTTPTransportError) -> HTTPCore.HTTPRequest {
        guard let method = HTTPMethod(rawValue: request.method.uppercased()) else {
            throw .failed("invalid HTTP method")
        }
        guard let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = components.host, !host.isEmpty
        else {
            throw .failed("invalid request URL")
        }
        let authorityHost = (host.contains(":") && !host.hasPrefix("[")) ? "[\(host)]" : host
        let authority = components.port.map { "\(authorityHost):\($0)" } ?? authorityHost
        let rawPath = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let path = components.percentEncodedQuery.map { "\(rawPath)?\($0)" } ?? rawPath
        var fields = HTTPFields()
        fields.reserveCapacity(request.headers.count)
        for header in request.headers {
            guard let name = HTTPFieldName(header.name), fields.append(header.value, for: name) else {
                throw .failed("invalid header field")
            }
        }
        return HTTPCore.HTTPRequest(
            method: method,
            scheme: scheme,
            authority: authority,
            path: path,
            headerFields: fields
        )
    }

    static func redirectTarget(
        from request: HTTPRequest,
        status: Int,
        headers: [String: String]
    ) throws(HTTPTransportError) -> HTTPRequest? {
        guard [301, 302, 303, 307, 308].contains(status),
            let location = headers["location"], !location.isEmpty,
            let target = URL(string: location, relativeTo: request.url)?.absoluteURL,
            let targetScheme = target.scheme?.lowercased(), targetScheme == "http" || targetScheme == "https"
        else {
            return nil
        }
        let sourceScheme = request.url.scheme?.lowercased()
        if sourceScheme == "https", targetScheme == "http" {
            throw .failed("redirect refused: HTTPS to HTTP downgrade")
        }
        let sameOrigin =
            sourceScheme == targetScheme
            && request.url.host?.lowercased() == target.host?.lowercased()
            && effectivePort(request.url) == effectivePort(target)
        let dropBody = status == 303 || ((status == 301 || status == 302) && request.method.uppercased() == "POST")
        let nextMethod = dropBody ? "GET" : request.method
        let nextHeaders = request.headers.filter { header in
            let lower = header.name.lowercased()
            if !sameOrigin, lower == "authorization" || lower == "cookie" { return false }
            if dropBody, lower == "content-type" || lower == "content-length" { return false }
            return true
        }
        return HTTPRequest(
            url: target,
            method: nextMethod,
            headers: nextHeaders,
            body: dropBody ? [] : request.body,
            allowsRedirects: request.allowsRedirects
        )
    }

    static func lowercasedHeaders(_ fields: HTTPFields) -> [String: String] {
        var map: [String: String] = [:]
        for field in fields {
            let key = field.name.rawName.lowercased()
            if let existing = map[key] {
                map[key] = existing + ", " + field.value
            } else {
                map[key] = field.value
            }
        }
        return map
    }

    static func mapError(_ error: any Error) -> any Error { map(error, stream: false) }

    static func mapStreamError(_ error: any Error) -> any Error { map(error, stream: true) }

    @Proof(.realizes, .tla("TransportHeadGate!ConnectionClosedIsRetryable"))
    private static func map(_ error: any Error, stream: Bool) -> any Error {
        if error is CancellationError { return CancellationError() }
        if let transport = error as? HTTPTransportError { return transport }
        if let client = error as? HTTPClientError {
            switch client {
                case .cancelled: return CancellationError()
                case .responseTooLarge(let limit): return HTTPTransportError.bodyTooLarge(limit: limit)
                default:
                    let text = describe(client)
                    return stream ? HTTPTransportError.interrupted(text) : HTTPTransportError.failed(text)
            }
        }
        let text = error.localizedDescription
        return stream ? HTTPTransportError.interrupted(text) : HTTPTransportError.failed(text)
    }

    private static func effectivePort(_ url: URL) -> Int {
        if let port = url.port { return port }
        return url.scheme?.lowercased() == "https" ? 443 : 80
    }

    private static func describe(_ error: HTTPClientError) -> String {
        switch error {
            // @dl:accept -- exhaustive switch describing each HTTPClientError case for transport diagnostics
            case .timedOut: "request timed out"
            case .connectionClosed: "connection closed"
            case .connectFailed(let detail): detail
            case .tlsFailed(let detail): "TLS error: \(detail)"
            case .malformedResponse(let detail): "malformed response: \(detail)"
            case .invalidRequest(let detail): "invalid request: \(detail)"
            case .responseTooLarge(let limit): "response exceeded \(limit) bytes"
            case .undecodableBody(let detail): "undecodable body: \(detail)"
            case .redirectRefused(let detail): "redirect refused: \(detail)"
            case .cancelled: "cancelled"
        }
    }
}
