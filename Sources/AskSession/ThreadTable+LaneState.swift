internal import AskAI
internal import Synchronization

/// Per-thread thinking effort and `!` shell outputs kept isolated to a thread's lane.
extension ThreadTable {
    /// Thread `name` works with `thinking` from its next run; nil goes back to the conversation's.
    func setThinking(_ name: String, to thinking: ThinkingLevel?) {
        state.withLock { $0.threads[name]?.thinking = thinking }
    }

    func addShellReport(_ report: String, to name: String) {
        state.withLock { $0.threads[name]?.shellReports.append(report) }
    }

    func attachingShellReports(_ text: String, for name: String) -> String {
        let reports = state.withLock { state -> [String] in
            guard var thread = state.threads[name] else { return [] }
            let taken = thread.shellReports
            thread.shellReports = []
            state.threads[name] = thread
            return taken
        }
        return reports.isEmpty ? text : reports.joined(separator: "\n") + "\n" + text
    }
}
