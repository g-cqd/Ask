internal import AemiMCP
public import Foundation

/// Transport policy governing where credentials may travel (delegates to `MCPEndpointPolicy` / `HTTPCore.HTTPEndpointPolicy`).
public enum EndpointPolicy {
    /// Returns a human-readable refusal reason (never repeating `url`), or `nil` when allowed.
    public static func refusal(for url: URL, carriesCredential: Bool) -> String? {
        MCPEndpointPolicy.refusal(for: url, carriesCredential: carriesCredential)
    }
}
