internal import AskAgentCore
internal import AskTUI
internal import Synchronization

/// What the threads know of the messages their runs send each other (ADR-0172).
extension ThreadTable {
    /// One run's messages: how many it sent, and whether a message started it, so it wakes no one.
    struct MessageRun {
        var sent = 0
        var woken = false
    }

    /// A run of `owner` (main when nil) starts with `prompt`: it has sent nothing, and was woken when a message is what it starts with.
    func beginRun(_ owner: String?, prompt: String) {
        state.withLock { $0.messageRuns[owner ?? ""] = MessageRun(woken: prompt.hasPrefix(RunMessage.opening)) }
    }

    /// Counts one message `owner`'s run sends; false only when an explicit `perRun` cap is reached. Whether a message woke that run, too.
    func takeMessage(from owner: String?, limit: Int? = RunMessage.perRun) -> (allowed: Bool, woken: Bool) {
        state.withLock { state in
            var run = state.messageRuns[owner ?? ""] ?? MessageRun()
            if let limit, run.sent >= limit { return (false, run.woken) }
            run.sent += 1
            state.messageRuns[owner ?? ""] = run
            return (true, run.woken)
        }
    }

    /// The open threads and subagents, in the order they started: not those merging or merged, which are read-only.
    var messageRecipients: [MessageRecipient] {
        state.withLock { state in
            state.order.compactMap { name in
                guard let thread = state.threads[name], thread.state != .merging, thread.state != .merged else {
                    return nil
                }
                return MessageRecipient(
                    id: name,
                    title: thread.title,
                    kind: state.subagents.contains(name) ? .subagent : .thread,
                    state: thread.state.rawValue,
                    parent: thread.parent ?? "main",
                    startedWith: thread.prompt
                )
            }
        }
    }
}
