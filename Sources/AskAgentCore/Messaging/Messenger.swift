/// Who a model writes to the other runs of its conversation through (ADR-0172); nil in a run with no others, and then the
/// `message` tool is not offered.
public struct Messenger: Sendable {
    /// The runs the calling one can write to.
    public let recipients: @Sendable () -> [MessageRecipient]
    /// Delivers a text to `main` or a thread's id or title.
    public let send: @Sendable (_ to: String, _ text: String) async -> MessageOutcome

    public init(
        recipients: @escaping @Sendable () -> [MessageRecipient],
        send: @escaping @Sendable (_ to: String, _ text: String) async -> MessageOutcome
    ) {
        self.recipients = recipients
        self.send = send
    }
}
