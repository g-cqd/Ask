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

    /// Replays `record`'s session branch into `.thread(id: ...)` updates, prefixed with its label when known.
    private func replayThreadLane(
        record: ThreadRecord,
        recorder: SessionRecorder,
        label: String?,
        records: [ThreadRecord]
    ) -> [ConversationUpdate] {
        let branch = recorder.tree.activeBranch()
        // A subagent starts an empty session of its own: `record.at` is its parent's leaf, not an entry inside its own session.
        let start = record.subagent != nil ? nil : record.at
        let lane = replayed(
            branch,
            after: start,
            placing: Self.threadBlocks(records, under: record.id, on: branch),
            beside: true
        )
        let prefix: [ConversationUpdate] =
            label.map { [.thread(id: record.id, .labelVariants(Self.statusForms(ofLabel: $0)))] } ?? []
        let used = ContextOccupancy.estimate(recorder.tree.context(), contextWindow: nil)
        let initialContext: [ConversationUpdate] =
            used.map {
                [
                    .thread(
                        id: record.id,
                        .context(UsageTotals.formatContextStatus(used: $0, limit: nil), used: $0, size: nil)
                    )
                ]
            } ?? []
        return prefix + initialContext + lane.map { .thread(id: record.id, $0) }
    }

    /// `branch` from the entry after `start` (all of it when nil or not on it), as the screen shows it, each block after the entry it
    /// names (a block naming none comes first; one naming an entry not shown is left out).
    /// `beside`: true when replaying a thread/subagent so its spend adds to session totals without overwriting main's context occupancy.
    func replayed(
        _ branch: [SessionEntry],
        after start: EntryID?,
        placing blocks: [(at: EntryID?, update: ConversationUpdate)],
        beside: Bool = false
    ) -> [ConversationUpdate] {
        let first = start.flatMap { id in branch.firstIndex { $0.id == id }.map { $0 + 1 } } ?? 0
        var updates = blocks.filter { $0.at == nil }.map(\.update)
        var pending: [SessionEntry] = []
        // The model that answered before what is shown, so the first change shown is told as one.
        var routed = branch[..<first].last { if case .destination = $0.payload { true } else { false } }
            .flatMap { if case .destination(let destination) = $0.payload { destination } else { nil } }
        func flush() {
            for step in SessionReplay.steps(pending) {
                switch step {
                    case .prompt(let text): updates.append(.userPrompt(text))
                    case .pictures(let images): updates.append(.promptPictures(images.map(ToolImage.init)))
                    case .destination(let destination):
                        if let earlier = routed, earlier != destination {
                            updates.append(Self.answersFromHere(destination))
                        }
                        routed = destination
                    case .event(let event):
                        if beside {
                            if let spent = event.usage { usage.withLock { $0.addBeside(spent) } }
                        } else {
                            recordUsage(event)
                        }
                        updates += Self.updates(for: event)
                }
            }
            pending = []
        }
        for entry in branch[first...] {
            pending.append(entry)
            let here = blocks.filter { $0.at == entry.id }
            if !here.isEmpty {
                flush()
                updates += here.map(\.update)
            }
        }
        flush()
        return updates
    }

    /// The blocks the threads under `parent` (main when nil) leave in its conversation, `branch`: where each started, and where each
    /// merged, at the end of the turn its summary came in (``ThreadRecord/shown(in:)``).
    static func threadBlocks(_ records: [ThreadRecord], under parent: String?, on branch: [SessionEntry]) -> [(
        at: EntryID?, update: ConversationUpdate
    )] {
        let started = records.filter { $0.event == .started && $0.parent == parent }
        let prompts = Dictionary(started.map { ($0.id, $0.prompt ?? "") }, uniquingKeysWith: { first, _ in first })
        // In the order they were recorded, which is the order they happened: blocks after one entry keep it.
        return records.compactMap { record in
            guard let prompt = prompts[record.id] else { return nil }
            switch record.event {
                case .started:
                    return (
                        record.at,
                        .threadStarted(
                            id: "fork-\(record.id)",
                            name: record.id,
                            prompt: prompt,
                            subagent: record.subagent != nil
                        )
                    )
                case .merged:
                    let merged = ConversationUpdate.threadMerged(
                        id: "merge-\(record.id)",
                        name: record.id,
                        prompt: prompt,
                        summary: record.summary ?? ""
                    )
                    return (record.shown(in: branch), merged)
                case .identity, .renamed, .model, .thinking: return nil
            }
        }
    }
}
