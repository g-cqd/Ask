/// What a thread forked from a conversation is told about its place in it (owner, 2026-12-07). A thread starts with a copy of
/// that conversation and its task last, and its model took the requests before its task for its own: it is told, with its
/// first message, that the history is background and its task is only what it was started with; and its summary, when it
/// merges, covers only what it did from there on.
public enum ThreadScope {
    /// What the note follows the task under, in the thread's first message: the screen and a replay show the task alone,
    /// and the merge points the summary at it.
    public static let marker = "\n\n--- this thread ---\n"

    /// The note a thread named `name` receives after its task; `parent` is the thread it was forked from, nil for main.
    public static func note(name: String, parent: String?) -> String {
        let from = parent.map { "the thread \($0)" } ?? "the main conversation"
        return marker
            + "[ask] You are \(name), a thread started from \(from) at this point. Everything before the message this note "
            + "follows is that conversation, given to you as background: it goes on without you, and what it was asked "
            + "there is not yours to do. Your task is that message, and what is sent to you in this thread from now on. "
            + "When the person merges you, a summary of what you did goes back to \(from)."
    }

    /// What the merge request adds for a thread started with `task`: summarize from it on, and nothing before it.
    public static func summaryBoundary(task: String) -> String {
        let shown = task.count > 160 ? String(task.prefix(160)) + "…" : task
        return "Summarize only this thread's own work: from its task on, the message that begins «\(shown)» (the one "
            + "followed by \"--- this thread ---\" when there is one), to now; or, when there is a line that begins "
            + "«\(ThreadSync.reportedPrefix)», from the last such line on, since what came before it was reported already. "
            + "What came before that message is the conversation this thread was forked from, which already knows it: leave "
            + "it out, and do not report its requests as yours."
    }
}
