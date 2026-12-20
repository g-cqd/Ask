internal import Crypto
public import Foundation

/// Pure-Swift AWS Signature Version 4 (`AWS4-HMAC-SHA256`) request signer using `CryptoKit`
/// (zero external dependencies, strict memory safety, verified against AWS official SigV4 vectors).
public enum AWSSigV4 {
    public struct Credentials: Sendable, Equatable {
        public let accessKeyID: String
        public let secretAccessKey: String
        public let sessionToken: String?

        public init(accessKeyID: String, secretAccessKey: String, sessionToken: String? = nil) {
            self.accessKeyID = accessKeyID
            self.secretAccessKey = secretAccessKey
            self.sessionToken = sessionToken
        }

        /// Reads standard AWS credential environment variables (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
        /// optional `AWS_SESSION_TOKEN`).
        public static func fromEnvironment(_ env: [String: String]) -> Credentials? {
            guard let id = env["AWS_ACCESS_KEY_ID"], !id.isEmpty,
                let secret = env["AWS_SECRET_ACCESS_KEY"], !secret.isEmpty
            else { return nil }
            let token = env["AWS_SESSION_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
            return Credentials(accessKeyID: id, secretAccessKey: secret, sessionToken: token)
        }
    }

    public struct Request: Sendable {
        public let method: String
        public let url: URL
        public let headers: [(name: String, value: String)]
        public let body: [UInt8]

        public init(method: String, url: URL, headers: [(name: String, value: String)], body: [UInt8]) {
            self.method = method
            self.url = url
            self.headers = headers
            self.body = body
        }
    }

    /// Computes signed headers (`host`, `x-amz-date`, `x-amz-content-sha256`, optional `x-amz-security-token`,
    /// and `authorization`) for an HTTP request.
    public static func sign(
        _ request: Request,
        region: String,
        service: String,
        credentials: Credentials,
        date: Date = Date()
    ) -> [(name: String, value: String)] {
        let (method, url, headers, body) = (request.method, request.url, request.headers, request.body)
        let (amzDate, dateStamp) = formatTimestamps(date)
        let payloadHash = sha256Hex(body)
        let host = authority(of: url)

        var canonicalMap: [String: String] = [:]
        for header in headers {
            let key = header.name.lowercased()
            guard key != "authorization" else { continue }
            canonicalMap[key] = normalizeHeaderValue(header.value)
        }
        canonicalMap["host"] = host
        canonicalMap["x-amz-date"] = amzDate
        canonicalMap["x-amz-content-sha256"] = payloadHash
        if let token = credentials.sessionToken {
            canonicalMap["x-amz-security-token"] = token
        }

        let sortedKeys = canonicalMap.keys.sorted()
        let canonicalHeaders = sortedKeys.map { "\($0):\(canonicalMap[$0]!)\n" }.joined()
        let signedHeaders = sortedKeys.joined(separator: ";")

        let canonicalRequest = [
            method.uppercased(),
            canonicalURI(of: url),
            canonicalQuery(of: url),
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ]
        .joined(separator: "\n")

        let scope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            scope,
            sha256Hex(Array(canonicalRequest.utf8))
        ]
        .joined(separator: "\n")

        let kDate = hmacSHA256(key: Array("AWS4\(credentials.secretAccessKey)".utf8), message: Array(dateStamp.utf8))
        let kRegion = hmacSHA256(key: kDate, message: Array(region.utf8))
        let kService = hmacSHA256(key: kRegion, message: Array(service.utf8))
        let kSigning = hmacSHA256(key: kService, message: Array("aws4_request".utf8))
        let signature = hex(hmacSHA256(key: kSigning, message: Array(stringToSign.utf8)))

        let authorization =
            "AWS4-HMAC-SHA256 Credential=\(credentials.accessKeyID)/\(scope), "
            + "SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var out = headers.filter {
            let k = $0.name.lowercased()
            return k != "authorization" && k != "x-amz-date" && k != "x-amz-content-sha256"
                && k != "x-amz-security-token"
        }
        out.append(("x-amz-date", amzDate))
        out.append(("x-amz-content-sha256", payloadHash))
        if let token = credentials.sessionToken {
            out.append(("x-amz-security-token", token))
        }
        out.append(("authorization", authorization))
        return out
    }

    static func sha256Hex(_ bytes: [UInt8]) -> String {
        hex(Array(SHA256.hash(data: bytes)))
    }

    private static func hmacSHA256(key: [UInt8], message: [UInt8]) -> [UInt8] {
        let sym = SymmetricKey(data: key)
        return Array(HMAC<SHA256>.authenticationCode(for: message, using: sym))
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { b in
            let hi = b >> 4
            let lo = b & 0x0F
            let chars: [Character] = [
                Character(UnicodeScalar(hi < 10 ? 48 + hi : 87 + hi)),
                Character(UnicodeScalar(lo < 10 ? 48 + lo : 87 + lo))
            ]
            return String(chars)
        }
        .joined()
    }

    private static func authority(of url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        if let port = url.port {
            let defaultPort = url.scheme?.lowercased() == "https" ? 443 : 80
            if port != defaultPort { return "\(host):\(port)" }
        }
        return host
    }

    private static func canonicalURI(of url: URL) -> String {
        let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        return raw.isEmpty ? "/" : raw
    }

    private static func canonicalQuery(of url: URL) -> String {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, !items.isEmpty else {
            return ""
        }
        return
            items
            .map { (awsEncode($0.name), awsEncode($0.value ?? "")) }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
    }

    private static func awsEncode(_ value: String) -> String {
        var out = ""
        for b in value.utf8 {
            if (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57)
                || b == 45 || b == 95 || b == 46 || b == 126
            {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out.append(String(format: "%%%02X", b))
            }
        }
        return out
    }

    private static func normalizeHeaderValue(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(
                separator: " "
            )
    }

    private static func formatTimestamps(_ date: Date) -> (amzDate: String, dateStamp: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let dateStamp = String(format: "%04d%02d%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
        let amzDate = String(format: "%@T%02d%02d%02dZ", dateStamp, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        return (amzDate, dateStamp)
    }
}
