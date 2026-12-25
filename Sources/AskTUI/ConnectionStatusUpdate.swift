/// Explicit status update sent from the conversation loop to the interactive screen describing
/// what the model connection is currently doing.
public enum ConnectionStatusUpdate: Sendable, Equatable {
    /// Dialing / sending a request (attempt 1 is initial send; attempt > 1 is a reconnect).
    case connecting(attempt: Int, of: Int, reason: String?)
    /// First model event arrived on this attempt; normal streaming is active.
    case active
    /// Transient failure; waiting `delay` before retry `attempt` of `total` because of `reason`.
    case retrying(attempt: Int, of: Int, delay: Duration, reason: String)
    /// Offline; waiting for a usable network route (`reason` says why the request failed).
    case offline(reason: String)
    /// Network route returned after being offline; opening a fresh connection now.
    case networkRestored(attempt: Int, of: Int)
}
