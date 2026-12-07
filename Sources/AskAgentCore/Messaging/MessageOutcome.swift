/// What became of a message.
public enum MessageOutcome: Sendable, Equatable {
    /// How it reached `recipient`.
    public enum Delivery: String, Sendable {
        /// Into its running turn, at the next step.
        case steered
        /// It was idle: a run started with the message.
        case woke
        /// It was idle and the sender may not wake it: the message goes with its next one.
        case waiting
    }

    case delivered(MessageRecipient, Delivery)
    case refused(String)
}
