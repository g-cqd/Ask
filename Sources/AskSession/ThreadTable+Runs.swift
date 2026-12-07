internal import AskAgentCore
internal import AskTUI
internal import Synchronization

/// A thread's runs: one starts, its task is kept, it ends.
extension ThreadTable {
    /// Thread `name` starts a run, its lane's messages going to `queue`: before the run's task exists, so a run that ends at once is
    /// not marked running after its end.
    func starting(_ name: String, queue: PromptQueue) {
        state.withLock { state in
            state.threads[name]?.queue = queue
            state.threads[name]?.state = .running
            state.threads[name]?.outcome = nil
        }
    }

    /// The run `queue` belongs to is `task`, kept while that run has not ended. Recording the task with the queue after it was created
    /// left a run that ended first marked running, its queue taking what was sent to it and never read.
    func attach(_ task: Task<Void, Never>, to name: String, queue: PromptQueue) {
        state.withLock { state in
            guard state.threads[name]?.queue === queue else { return }
            state.threads[name]?.task = task
        }
    }

    /// Thread `name`'s run ended as `outcome`, returning any steering messages that arrived between the loop's last check and here so
    /// the caller can start a follow-up run instead of silently dropping them.
    @discardableResult
    func ended(_ name: String, as outcome: RunnerInfo.State) -> [QueuedPrompt] {
        state.withLock { state in
            let remaining = state.threads[name]?.queue?.remaining ?? []
            state.threads[name]?.state = outcome
            state.threads[name]?.outcome = outcome
            state.threads[name]?.queue = nil
            state.threads[name]?.task = nil
            return remaining
        }
    }
}
