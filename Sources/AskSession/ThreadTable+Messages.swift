internal import AemiKernel
internal import AskAgentCore
internal import AskTUI

/// What the threads know of the messages their runs send each other (ADR-0172).
extension ThreadTable {
    /// One run's messages: how many it sent, whether a message started it, who woke it, and whether it replied back.
    struct MessageRun {
        var sent = 0
        var woken = false
        var wokenBy: String?
        var wokenByAutoNotice = false
        var repliedToWaker = false
    }

    /// A run of `owner` (main when nil) starts with `prompt`: records who woke it (if a local message did) so a
    /// non-subagent thread ending without calling `message` back still notifies its waker once.
    func beginRun(_ owner: String?, prompt: String) {
        let isAuto = prompt.hasPrefix(RunMessage.completionOpening)
        let isMsg = prompt.hasPrefix(RunMessage.opening)
        let waker = isMsg ? RunMessage.wakerID(of: prompt) : nil
        state.withLock {
            $0.messageRuns[owner ?? ""] = MessageRun(
                woken: isMsg || isAuto,
                wokenBy: waker,
                wokenByAutoNotice: isAuto
            )
        }
    }

    /// Counts one message `owner`'s run sends; false only when an explicit `perRun` cap is reached.
    /// Marks `repliedToWaker` when `recipientID` matches the run's waker so settlement does not double-notify.
    func takeMessage(
        from owner: String?,
        to recipientID: String? = nil,
        limit: Int? = RunMessage.perRun
    ) -> (allowed: Bool, woken: Bool) {
        state.withLock { state in
            var run = state.messageRuns[owner ?? ""] ?? MessageRun()
            if let limit, run.sent >= limit { return (false, run.woken) }
            run.sent += 1
            if let recipientID, run.wokenBy == recipientID { run.repliedToWaker = true }
            state.messageRuns[owner ?? ""] = run
            return (true, run.woken)
        }
    }

    /// Returns and clears the local waker to auto-notify when thread `name` settles with `outcome`, or `nil` when no
    /// automatic notification is warranted (e.g. user-started run, subagent, stopped run, already replied, or auto-notice).
    func takePendingCompletionWaker(for name: String, outcome: RunnerInfo.State) -> String? {
        state.withLock { state in
            guard var run = state.messageRuns[name] else { return nil }
            let isSubagent = state.subagents.contains(name)
            let isTerminal = (outcome == .done || outcome == .failed)
            let shouldNotify = RunMessage.shouldAutoNotifyWaker(
                hasWaker: run.wokenBy != nil ? 1 : 0,
                alreadyReplied: run.repliedToWaker ? 1 : 0,
                isTerminalOutcome: isTerminal ? 1 : 0,
                isSubagent: isSubagent ? 1 : 0,
                wokenByAutoNotice: run.wokenByAutoNotice ? 1 : 0
            )
            guard shouldNotify, let waker = run.wokenBy else { return nil }
            run.wokenBy = nil
            run.repliedToWaker = true
            state.messageRuns[name] = run
            return waker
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
