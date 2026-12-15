/// What became of a message.
public enum MessageOutcome: Sendable, Equatable {
    /// How it reached `recipient`.
    public enum Delivery: String, Sendable, Codable {
        /// Into its running turn, at the next step.
        case steered
        /// It was idle: a run started with the message.
        case woke
        /// It was idle and the sender may not wake it: the message goes with its next one.
        case waiting
        /// Cross-workspace or cross-sandbox boundary: held for the person at that terminal to review or include.
        case heldForPerson
    }

    case delivered(MessageRecipient, Delivery)
    case refused(String)
}
