internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization

/// `/sync` in a thread's lane (owner, 2026-12-07): the thread and its parent tell each other what they did since they last did,
/// without merging. Up (the default) reports the thread's work to its parent; down tells the thread what its parent did; both.
extension AgentConversation {
    func syncThread(
        _ name: String,
        arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard let direction = ThreadSync.direction(arguments) else {
            laneUpdate(
                .notice(
                    "Usage: /sync [up|down|both]. Up, the default, reports this thread's work to the conversation it was "
                        + "started from; down tells it what happened there.",
                    isError: true
                )
            )
            return
        }
        guard let thread = threads.thread(name) else { return }
        if threads.isSubagent(name) {
            laneUpdate(.notice("A subagent reports when it is done; write to it instead.", isError: true))
            return
        }
        guard thread.state != .merged, thread.state != .merging else {
            laneUpdate(.notice("\(name) has merged; there is nothing to sync.", isError: true))
            return
        }
        if direction != .down { await syncUp(thread, update: update, laneUpdate: laneUpdate) }
        if direction != .up { await syncDown(thread, update: update, laneUpdate: laneUpdate) }
    }

    /// The thread writes what it did since its task, or since it last reported, beside its run; its parent gets it, and the thread a
    /// marker where it reported.
    private func syncUp(
        _ thread: ThreadTable.Thread,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        let parent = thread.parent ?? "main"
        let written = await writeBeside(
            "Reporting to \(parent)",
            over: thread.recorder.tree,
            loop: { try await self.loopForThread(thread) },
            instruction: ThreadSync.upInstruction(parent: parent),
            update: update,
            laneUpdate: laneUpdate
        )
        guard let written else { return }
        place(ThreadSync.fromThread(thread.name, written), in: thread.parent, update: update)
        show("\(thread.name)'s report so far", written, in: thread.parent, update: update)
        place(ThreadSync.reported(to: parent), in: thread.name, update: update)
    }

    /// The parent writes what happened since the thread started, or was last told, beside its own run; the thread gets it, and the
    /// parent a marker where it was told.
    private func syncDown(
        _ thread: ThreadTable.Thread,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        let parentThread = thread.parent.flatMap { threads.thread($0) }
        let tree = parentThread?.recorder.tree ?? session.withLock { $0?.tree }
        let written = await writeBeside(
            "What happened in \(thread.parent ?? "main")",
            over: tree,
            loop: { if let parentThread { try await self.loopForThread(parentThread) } else { try self.agentLoop() } },
            instruction: ThreadSync.downInstruction(name: thread.name, task: thread.prompt),
            update: update,
            laneUpdate: laneUpdate
        )
        guard let written else { return }
        place(ThreadSync.fromParent(thread.parent ?? "main", written), in: thread.name, update: update)
        place(ThreadSync.told(thread.name), in: thread.parent, update: update)
    }

    /// One request beside a conversation, shown as a folded block in the thread's lane: its text, or nil when it failed or said
    /// nothing.
    private func writeBeside(
        _ title: String,
        over tree: SessionTree?,
        loop makeLoop: () async throws -> AgentLoop,
        instruction: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async -> String? {
        let id = "sync-" + UUID().uuidString
        laneUpdate(.asideStarted(id: id, question: title, name: "sync"))
        do {
            let (answer, spent) = try await makeLoop().aside("", over: tree, instruction: instruction)
            usage.withLock { $0.addBeside(spent) }
            update(.status(usage.withLock { $0.compact }))
            guard !answer.allSatisfy(\.isWhitespace) else {
                laneUpdate(.asideFinished(id: id, .failed("no answer"), answer: "The model gave no answer in text."))
                return nil
            }
            laneUpdate(.asideFinished(id: id, .succeeded, answer: answer))
            return answer
        } catch {
            laneUpdate(.asideFinished(id: id, .failed("failed"), answer: "The sync could not be written: \(error)"))
            return nil
        }
    }

    /// Puts `text` in `owner`'s conversation (main when nil) where it stands: into its running turn at the next step, else with what
    /// it is sent next. It starts no run.
    func place(_ text: String, in owner: String?, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        if let owner {
            if !threads.steer(owner, with: text) { threads.addReport("\n\n" + text, to: owner) }
            return
        }
        if turnRunning { update(.submitPrompt(text)) } else { threads.addReport("\n\n" + text, to: nil) }
    }

    /// `text` as a folded block in `owner`'s lane (main when nil).
    private func show(
        _ title: String,
        _ text: String,
        in owner: String?,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        let id = "sync-" + UUID().uuidString
        let shown: [ConversationUpdate] = [
            .asideStarted(id: id, question: title, name: "sync"), .asideFinished(id: id, .succeeded, answer: text)
        ]
        for item in shown { update(owner.map { .thread(id: $0, item) } ?? item) }
    }
}
