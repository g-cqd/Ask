internal import AemiMCP

/// Whether a host or IP literal points at the local machine, private network, or link-local metadata address.
/// Delegates to `MCPEndpointPolicy.isInwardAddress(_:)`.
public enum InwardAddress {
    public static func contains(_ host: String) -> Bool {
        MCPEndpointPolicy.isInwardAddress(host)
    }
}
