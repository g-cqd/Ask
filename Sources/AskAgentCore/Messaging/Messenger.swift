/// Who a model writes to the other runs of its conversation or to peer `ask` sessions on this Mac through (ADR-0172); nil in a
/// run with no others, and dynamically elided from `ModelRequest.tools` whenever `hasReachablePeers()` is false so solo sessions
/// pay zero schema tokens.
public struct Messenger: Sendable {
    /// The runs and peer sessions the calling one can write to.
    public let recipients: @Sendable () -> [MessageRecipient]
    /// Fast check (~0.7 us `stat()`) whether any other run or live peer session currently exists; defaults to `!recipients().isEmpty`.
    public let hasReachablePeers: @Sendable () -> Bool
    /// Delivers a text to `main`, a thread's id or title, or `@<peer>[/<thread>]`.
    public let send: @Sendable (_ to: String, _ text: String) async -> MessageOutcome

    public init(
        recipients: @escaping @Sendable () -> [MessageRecipient],
        hasReachablePeers: (@Sendable () -> Bool)? = nil,
        send: @escaping @Sendable (_ to: String, _ text: String) async -> MessageOutcome
    ) {
        self.recipients = recipients
        self.hasReachablePeers = hasReachablePeers ?? { !recipients().isEmpty }
        self.send = send
    }
}
