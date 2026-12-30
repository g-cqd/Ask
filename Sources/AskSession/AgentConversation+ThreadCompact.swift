internal import AskAgentCore
internal import AskTUI

/// Compacting a thread's own session (`/compact` inside a focused thread lane).
extension AgentConversation {
    /// Compacts thread `id`'s own session on its own loop, keeping main's session and transcript untouched.
    func compactThread(
        _ id: String,
        thread: ThreadTable.Thread,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard !thread.state.isActive else {
            laneUpdate(
                .notice("\(id) is still working. Let it finish, or stop it first, then /compact.", isError: true)
            )
            return
        }
        guard thread.state != .merged else {
            laneUpdate(.notice("\(id) has merged; it is read-only now.", isError: false))
            return
        }
        guard let threadRecorder = thread.recorder, !threadRecorder.tree.entries.isEmpty else {
            laneUpdate(.notice("Nothing to compact yet.", isError: false))
            return
        }
        keepAwake.turnStarted()
        defer { keepAwake.turnEnded() }
        do {
            let loop = try await loopForThread(thread)
            var compacted = false
            try await loop.compactNow(in: threadRecorder) { event in
                if case .compacted = event { compacted = true }
                self.deliverThreadEvent(event, update: update, laneUpdate: laneUpdate)
            }
            if compacted {
                sayCompactionSpend(in: threadRecorder.tree, update: laneUpdate)
                if let ctx = await threadContextUpdate(for: id) { laneUpdate(ctx) }
            }
        } catch {
            report(error, to: laneUpdate)
        }
    }
}
