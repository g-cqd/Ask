internal import AskAgentCore
internal import AskTUI

/// Where a question, progress update, hook event or session search inside a run goes when it is not the main run's (roadmap 0195):
/// a thread's run sets its own, so its approvals, questions, progress, hook events and session search stay with its lane and session,
/// and subagents started from it can still report on screen even before main has run a turn. Task-local, so every tool and hook of
/// the run reaches it, however deep in the run's tasks.
struct ApprovalRoute: Sendable {
    @TaskLocal static var current: ApprovalRoute?

    /// Sends what the screen shows for an update inside this thread's lane.
    let send: @Sendable (ConversationUpdate) -> Void
    /// Sends a top-level screen update (e.g. for subagents started by this thread).
    let screen: @Sendable (ConversationUpdate) -> Void
    /// Says a question begins (true) or is settled (false), so the runner shows it is waiting on the person.
    let waiting: @Sendable (Bool) -> Void
    /// The thread's own session recorder, which `search_session` searches when called from this thread.
    let session: SessionRecorder?
}
