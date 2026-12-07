internal import AskTUI
internal import AskTools

/// The model is told when a job it left running ends (owner, 2026-11-27), so it can go on with something else instead of waiting,
/// and picks the end up even after its turn is over.
extension AgentConversation {
    /// Gives `ending` to the conversation the job was started for: a thread still open, else main.
    func deliver(_ ending: JobEnding, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        deliver(ending.report, to: ending.owner, update: update)
    }

    /// Gives `text` to `owner`, a thread still open, else main, as its next message: it starts a run when none runs, or goes in at
    /// the running turn's next step. A job's end, and a background subagent's report (ADR-0172).
    func deliver(_ text: String, to owner: String?, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        if let owner, let thread = threads.thread(owner), thread.state != .merged, thread.state != .merging {
            sendToThread(owner, text: text, update: update)
            return
        }
        update(.submitPrompt(text))
    }
}
