internal import Foundation

extension HTTPRequest {
    /// A request to an account or sign-in endpoint with explicit headers and no default client name.
    static func account(
        _ method: String,
        _ url: URL,
        contentType: String? = nil,
        body: [UInt8] = [],
        userAgent: String? = nil,
        accept: String? = "application/json",
        acceptEncoding: String? = nil
    ) -> HTTPRequest {
        var headers: [(name: String, value: String)] = []
        if let contentType = contentType ?? (body.isEmpty ? nil : "application/json") {
            headers.append(("content-type", contentType))
        }
        if let accept { headers.append(("accept", accept)) }
        if let acceptEncoding { headers.append(("accept-encoding", acceptEncoding)) }
        if let userAgent { headers.append(("user-agent", userAgent)) }
        return HTTPRequest(url: url, method: method, headers: headers, body: body, allowsRedirects: false)
    }
}
