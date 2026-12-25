internal import AemiKernel
internal import AskAgentCore
internal import AskTUI

extension ThreadTable {
    /// Whether ask is quitting: a thread stopped by it is left unmerged, and asks nothing.
    var isQuitting: Bool { state.withLock { $0.quitting } }

    /// Whether thread `name` is settled with others it was stopped with, not on its own.
    func isHeldTogether(_ name: String) -> Bool { state.withLock { $0.holding.contains(name) } }

    /// Stops `names` together and waits for their runs to end; while `holding`, none of them is settled on its own.
    func stop(_ names: [String], holding: Bool) async {
        let tasks = state.withLock { state in
            if holding { state.holding.formUnion(names) }
            return names.compactMap { state.threads[$0]?.task }
        }
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }

    /// Lets `names` be settled on their own again.
    func release(_ names: [String]) { state.withLock { $0.holding.subtract(names) } }

    /// Stops every thread at work for a session switch, leaving them unmerged: they are the old session's.
    func stopForSwitch() async {
        let names = state.withLock { Array($0.threads.keys) }
        await stop(names, holding: true)
    }

    /// Stops every running thread and waits for each to end, as ask does with jobs when it quits.
    func stopAll() async {
        let tasks = state.withLock { state in
            state.quitting = true
            return state.threads.values.compactMap(\.task)
        }
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }
}
