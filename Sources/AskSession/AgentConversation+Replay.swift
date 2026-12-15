internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Synchronization

/// Session branch and thread-lane replay into `ConversationUpdate`s, extracting clean `PersonPrompt` entries for Up/Down history.
extension AgentConversation {
    /// Replays `record`'s session branch into `.thread(id: ...)` updates, prefixed with its label when known.
    func replayThreadLane(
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
        var routed = branch[..<first].last { if case .destination = $0.payload { true } else { false } }
            .flatMap { if case .destination(let destination) = $0.payload { destination } else { nil } }
        func flush() {
            for step in SessionReplay.steps(pending) {
                switch step {
                    case .prompt(let text):
                        if let clean = PersonPrompt.extract(from: text) {
                            updates.append(.userPrompt(clean))
                        } else {
                            updates.append(.systemPrompt(text))
                        }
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
