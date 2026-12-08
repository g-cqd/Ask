internal import Foundation
internal import HTTPClient
internal import HTTPCore

extension AemiHTTPTransport {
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
        let authority = components.port.map { "\(host):\($0)" } ?? host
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

    static func mapError(_ error: any Error) -> any Error {
        if error is CancellationError { return CancellationError() }
        if let transport = error as? HTTPTransportError { return transport }
        if let client = error as? HTTPClientError {
            if case .cancelled = client { return CancellationError() }
            return HTTPTransportError.failed(describe(client))
        }
        return HTTPTransportError.failed(error.localizedDescription)
    }

    static func mapStreamError(_ error: any Error) -> any Error {
        if error is CancellationError { return CancellationError() }
        if let transport = error as? HTTPTransportError { return transport }
        if let client = error as? HTTPClientError {
            if case .cancelled = client { return CancellationError() }
            return HTTPTransportError.interrupted(describe(client))
        }
        return HTTPTransportError.interrupted(error.localizedDescription)
    }

    private static func describe(_ error: HTTPClientError) -> String {
        switch error {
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
