/// Explicit lifecycle phase of an active model connection, reported so front ends can show the person
/// whether ask is dialing, actively streaming, waiting offline for a route, or reconnecting after recovery.
public enum ConnectionActivity: Sendable, Equatable {
    /// Dialing / sending a request (attempt 1 is the initial request; attempt > 1 is a reconnect).
    case connecting(attempt: Int, of: Int, reason: String?)
    /// First event arrived on this attempt; the stream is actively delivering data.
    case active
    /// Offline; waiting for a usable network route, with the failure reason that triggered the wait.
    case offline(reason: String)
    /// A usable network route returned after being offline; opening a fresh connection now.
    case networkRestored(attempt: Int, of: Int)
}
