internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Synchronization

extension AgentConversation {
    /// Leaves the current session intact on disk. A new file is created only when a prompt needs it.
    func newSession(arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) async {
        guard arguments.isEmpty else {
            update(.notice("Usage: /new (no arguments).", isError: true))
            return
        }
        guard await maySwitchSession("new", update: update) else { return }
        let hadSession = session.withLock { $0 != nil }
        await switchSession(to: nil, update: update)
        let note =
            hadSession
            ? "New session. The previous one is saved." : "New session. It will be saved when you send a prompt."
        update(.notice(note, isError: false))
    }

    /// Adopts `replacement`'s records, then makes it the session. The records come first, so the threads it restores see their models
    /// and its destination; what adopting them says (a kept sandbox, a pinned model) is shown after the switch has cleared the screen,
    /// not wiped by it.
    func switchSession(to replacement: SessionRecorder?, update: @Sendable (ConversationUpdate) -> Void) async {
        let said = Mutex<[ConversationUpdate]>([])
        await adoptRecords(of: replacement) { item in said.withLock { $0.append(item) } }
        activateSession(replacement, update: update)
        for item in said.withLock({ $0 }) { update(item) }
    }

    /// Adopts what `session` recorded, or nothing for a new one: its destination is pinned and its strict sandbox
    /// becomes the layer below the flags. Resuming also drops this run's `/model` and `/thinking` choices, so a session goes back
    /// where it was sent rather than silently moving to another model or failing with a thinking level from the previous session's
    /// provider; a new session keeps the choices. Then the settings are read again.
    func adoptRecords(of session: SessionRecorder?, update: @Sendable (ConversationUpdate) -> Void) async {
        sourceState.withLock { source in
            source = source.resuming(session)
            if session != nil {
                source.flags.selected = nil
                source.flags.thinking = nil
            }
        }
        await refreshSettings(update: update)
    }

    /// The open session if it has recorded anything; otherwise says `message` and returns nil.
    func recordedSession(orSay message: String, update: @Sendable (ConversationUpdate) -> Void) -> SessionRecorder? {
        guard let recorder = session.withLock({ $0 }), !recorder.tree.entries.isEmpty else {
            update(.notice(message, isError: false))
            return nil
        }
        return recorder
    }

    /// Sessions do not own processes: refuse to carry a running job into another conversation silently.
    func maySwitchSession(_ command: String, update: @escaping @Sendable (ConversationUpdate) -> Void) async -> Bool {
        // Threads at work are asked about first (roadmap 0195): switching stops them, kept unmerged in this session for when it comes
        // back, and stopping them ends the commands they ran.
        let working = threads.runners.filter { $0.kind == .agent && $0.state.isActive }.map(\.name)
        if !working.isEmpty {
            let which = working.joined(separator: ", ")
            let switching = await confirm(
                "/\(command): \(which) \(working.count == 1 ? "is" : "are") still working. Switching stops "
                    + "\(working.count == 1 ? "it" : "them"), kept unmerged in this session to go on with when you come back. Switch?",
                update: update
            )
            guard switching else { return false }
            await threads.stopForSwitch()
        }
        let running = jobs.running
        guard running.isEmpty else {
            update(
                .notice(
                    "/\(command): Cannot switch sessions while jobs are running (\(running.joined(separator: ", "))). Stop them first.",
                    isError: true
                )
            )
            return false
        }
        return true
    }

    /// Called only between runs, once a replacement has been opened successfully. Releasing the old recorder
    /// also releases its writer lock. Learned window state must not carry over from another session.
    func activateSession(_ replacement: SessionRecorder?, update: @Sendable (ConversationUpdate) -> Void) {
        let left = session.withLock { current in
            defer { current = replacement }
            return current?.path
        }
        // The session left behind keeps nothing in memory: its search index is read again if it is ever searched (roadmap 0230).
        if let left, left != replacement?.path { SessionSearch.forget(session: left) }
        plannedSession.withLock { $0 = nil }
        let scope = current.withLock { $0.settings.configuration.taskScope.value }
        let tasksNotice = lists.follow(replacement, scope: scope)
        // The model's narrowing and per-session state belong to the conversation they were made in.
        narrowing.policy = nil
        promptInput.withLock { $0 = nil }
        destinationSelected.withLock { $0 = false }
        focusedThread.withLock { $0 = nil }
        shellReports.withLock { $0.removeAll() }
        usage.withLock { $0 = UsageTotals() }
        current.withLock {
            $0.loop = nil
            $0.threadLoop = nil
            $0.subagentLoops = [:]
        }
        // One update, drawn once, as `/rewind` sends it (roadmap 0160).
        update(
            .batch(
                [.clearConversation] + history() + restoreThreads()
                    + (tasksNotice.map { [.notice($0, isError: true)] } ?? [])
            )
        )
    }
}
