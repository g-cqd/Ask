/// How a configured or gateway provider sends its API key / token on outbound HTTP requests.
///
/// Defaults to `.bearer` (`Authorization: Bearer <key>`). Custom gateways such as Azure (`api-key`),
/// Anthropic proxies (`x-api-key`), Cloudflare AI Gateway (`cf-aig-authorization`), or Gemini Developer
/// API (`x-goog-api-key`) declare `.header("...")` so credentials stay in the exact header the gateway
/// expects and are stripped on any cross-origin redirect.
public enum ProviderAuthScheme: Sendable, Equatable {
    /// Standard `Authorization: Bearer <key>` (default).
    case bearer
    /// Sends the raw credential in a named HTTP header (e.g. `x-api-key`, `api-key`, `x-goog-api-key`).
    case header(String)
    /// Sends the credential as a URL query parameter (opt-in only; disables catalog disk caching).
    case query(String)
    /// Explicitly sends no authentication header (e.g. local loopback inference servers).
    case none

    /// Parses the `auth` object from `providers.json`, returning `nil` if malformed.
    public static func parse(type: String?, header: String?, query: String?) -> ProviderAuthScheme? {
        guard let rawType = type?.lowercased() else { return .bearer }
        switch rawType {
            case "bearer": return .bearer
            case "none": return ProviderAuthScheme.none
            case "header":
                guard let name = header, AemiHTTPTransport.isSafeHeader(name: name, value: "x") else { return nil }
                return .header(name.lowercased())
            case "query":
                guard let param = query, !param.isEmpty,
                    param.utf8.allSatisfy({ b in
                        (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
                            || b == 45 || b == 95
                    })
                else { return nil }
                return .query(param)
            default: return nil
        }
    }
}
