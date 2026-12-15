internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization
internal import System

/// Threads kept with the session (roadmap 0195, step 3): main's session records where each thread started and where it merged, a
/// thread's own session says whose it is, and a resume rebuilds the tree from them. Merged threads come back read-only; the others come
/// back stopped, never restarted, and continue when something is typed in their lane.
extension AgentConversation {
    /// Records that `name` started over `recorder`, forked from `source` (main's session, or its parent thread's) at its leaf.
    func recordStarted(
        _ name: String,
        parent: String?,
        prompt: String,
        recorder: SessionRecorder,
        source: SessionRecorder?,
        subagent: String? = nil
    ) {
        guard let main = session.withLock({ $0 }) else { return }
        var started = ThreadRecord.started(
            name,
            parent: parent,
            prompt: prompt,
            file: recorder.path,
            at: source?.tree.leaf
        )
        // A subagent says so, and as which definition, so a resume brings it back as one (roadmap 0063 phase 5).
        started.subagent = subagent
        saveThreadRecord(started, in: main, as: "that \(name) started")
        saveThreadRecord(.identity(name, of: main.path), in: recorder, as: "which conversation \(name) belongs to")
    }

    /// Records that `name` works with `model` from here (nil: back to `threads.model`, else the conversation's).
    func recordModel(_ name: String, _ model: String?) {
        guard let main = session.withLock({ $0 }) else { return }
        saveThreadRecord(.model(name, model), in: main, as: "\(name)'s model")
    }

    /// Records that `name` works with `thinking` from here (nil: back to the conversation's).
    func recordThinking(_ name: String, _ thinking: ThinkingLevel?) {
        guard let main = session.withLock({ $0 }) else { return }
        saveThreadRecord(.thinking(name, thinking?.rawValue), in: main, as: "\(name)'s thinking")
    }

    /// Records that `name` merged, with `summary`, at the leaf of the conversation it merged into.
    func recordMerged(_ name: String, summary: String, into parent: SessionRecorder?) {
        guard let main = session.withLock({ $0 }) else { return }
        saveThreadRecord(
            .merged(name, summary: summary, at: (parent ?? main).tree.leaf),
            in: main,
            as: "that \(name) merged"
        )
    }

    /// Replays existing open threads' transcripts and labels back onto the screen without resetting running tasks (used by `/rewind`).
    func replayOpenThreads() -> [ConversationUpdate] {
        guard let main = session.withLock({ $0 }) else { return [] }
        let records = main.tree.threads
        return records.filter { $0.event == .started }
            .flatMap { record in
                guard let thread = threads.thread(record.id) else { return [ConversationUpdate]() }
                let label = thread.model ?? thread.recorder.destination.map(Self.destinationLabel)
                return replayThreadLane(record: record, recorder: thread.recorder, label: label, records: records)
            }
    }

    /// Empties the thread table, stopping what runs there, and rebuilds it from the active session's records: what the screen needs to
    /// list each thread and show its conversation, with the blocks of the threads under it, and the conversation's name (note n60).
    func restoreThreads() -> [ConversationUpdate] {
        threads.reset()
        guard let main = session.withLock({ $0 }) else { return [.runners(threads.runners), .conversationName(nil)] }
        let records = main.tree.threads
        let shown = records.filter { $0.event == .started }.flatMap { restoreThread($0, records: records) }
        return [.runners(threads.runners), .conversationName(main.tree.conversationName)] + shown
            + [.status(usage.withLock { $0.compact })]
    }

    /// Opens and restores one started thread record, returning the updates that draw its lane and label.
    private func restoreThread(_ record: ThreadRecord, records: [ThreadRecord]) -> [ConversationUpdate] {
        let recorder: SessionRecorder
        do {
            guard let file = record.file else {
                return [.notice("\(record.id) has no session file recorded; it is left out.", isError: true)]
            }
            recorder = SessionRecorder(try SessionFile.open(at: FilePath(file), keyring: SessionKeyAccess.keyring))
        } catch {
            return [.notice("\(record.id)'s session could not be opened (\(error)); it is left out.", isError: true)]
        }
        let merged = records.contains { $0.event == .merged && $0.id == record.id }
        let title = records.last { $0.event == .renamed && $0.id == record.id }?.title
        let scope = current.withLock { $0.settings.configuration.taskScope.value }
        threads.restore(
            record.id,
            prompt: record.prompt ?? "",
            parent: record.parent,
            recorder: recorder,
            state: merged ? .merged : .stopped,
            scope: scope
        )
        if let title { threads.rename(record.id, to: title) }
        let label = restoreThreadIdentity(record, recorder: recorder, records: records)
        return replayThreadLane(record: record, recorder: recorder, label: label, records: records)
    }

    /// Restores a thread's own model or subagent definition and returns the label its lane status bar should show.
    private func restoreThreadIdentity(
        _ record: ThreadRecord,
        recorder: SessionRecorder,
        records: [ThreadRecord]
    ) -> String? {
        if let definition = record.subagent {
            let (workspace, otherHarnesses) = current.withLock {
                ($0.settings.workspace, $0.settings.configuration.agents.value.readsOtherHarnesses)
            }
            let found =
                definition.isEmpty
                ? nil
                : agentDefinitions(workspace: workspace, otherHarnesses: otherHarnesses)
                    .first { $0.name == definition }
            threads.markSubagent(record.id, definition: found)
            return recorder.destination.map(Self.destinationLabel)
        }
        let chosen = records.last(where: { $0.event == .model && $0.id == record.id })
        let model = restoredThreadModel(for: recorder, recorded: chosen)
        threads.setModel(record.id, to: model)
        if let chosenThinking = records.last(where: { $0.event == .thinking && $0.id == record.id }) {
            threads.setThinking(record.id, to: chosenThinking.thinking.flatMap(ThinkingLevel.init(rawValue:)))
        }
        return model ?? recorder.destination.map(Self.destinationLabel)
    }
}
