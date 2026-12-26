// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import Contracts
internal import TerminalKitText

extension Transcript {
    /// Whether an incoming streamed delta (`targetKind`: `0 = assistant`, `1 = thinking`) merges into the
    /// last non-queued item (`lastKind`: `0 = assistant`, `1 = thinking`, `2 = other`, `lastThinkingLive`: `0 | 1`).
    /// Queued user messages sitting below a live thinking or assistant block never split that block in two,
    /// while a finished thinking block (`lastThinkingLive == 0`) never merges with a later thinking block.
    @Proof(.realizes, .smt2("shouldMergeStreamDelta"))
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!QueuedMessageNeverCutsThinking"))
    @Spec(
        requires: [
            "targetKind >= 0", "targetKind <= 1",
            "lastKind >= 0", "lastKind <= 2",
            "lastThinkingLive >= 0", "lastThinkingLive <= 1"
        ],
        ensures: [
            "implies(targetKind == 0 && lastKind == 0, result)",
            "implies(targetKind == 1 && lastKind == 1 && lastThinkingLive == 1, result)",
            "implies(targetKind == 1 && lastKind == 1 && lastThinkingLive == 0, !result)",
            "implies(targetKind != lastKind, !result)"
        ]
    )
    static func shouldMergeStreamDelta(targetKind: Int, lastKind: Int, lastThinkingLive: Int) -> Bool {
        if targetKind == 0 && lastKind == 0 { return true }
        if targetKind == 1 && lastKind == 1 && lastThinkingLive == 1 { return true }
        return false
    }

    /// Index of the most recent non-queued item in the transcript, if any.
    var lastUnqueuedIndex: Int? {
        items.lastIndex { if case .queued = $0 { false } else { true } }
    }

    /// Streams `text` into the block being written. Messages queued meanwhile wait below it and do not cut it in two (owner,
    /// 2026-11-26): the reply or chain of thought goes on in its block, above them, preserving its live progress clock.
    mutating func stream(_ text: String, as make: (String) -> Item) {
        let targetKind: Int
        if case .thinking = make("") { targetKind = 1 } else { targetKind = 0 }
        let last = lastUnqueuedIndex
        let lastKind: Int
        let lastThinkingLive: Int
        switch last.map({ items[$0] }) {
            case .assistant?:
                lastKind = 0
                lastThinkingLive = 0
            case .thinking?:
                lastKind = 1
                lastThinkingLive = last.flatMap({ progress[$0] != nil && progress[$0]?.ended == nil ? 1 : 0 }) ?? 0
            default:
                lastKind = 2
                lastThinkingLive = 0
        }
        guard
            let last,
            Self.shouldMergeStreamDelta(targetKind: targetKind, lastKind: lastKind, lastThinkingLive: lastThinkingLive)
        else {
            append(make(text))
            return
        }
        let existing: String
        switch items[last] {
            case .thinking(let value), .assistant(let value): existing = value
            default: return
        }
        updateInPlace(at: last, with: make(existing + text))
    }

    /// Updates `items[index]` in place while preserving its live `BlockProgress` clock and folds.
    mutating func updateInPlace(at index: Int, with item: Item) {
        items[index] = item
        revisions[index] = bump()
    }

    mutating func appendRaw(_ item: Item) {
        items.append(item)
        revisions.append(bump())
        trimHistory()
    }
    /// Yielded jobs outlive the turn, so they are not candidates for its implicit tool completion.
    var latestForegroundTool: Int? {
        // A running tool's clock is live (`startTool`), so the few live blocks are where to look.
        progress.live.sorted()
            .last {
                // A background job and an aside are no part of the run: its end and its stop leave them going.
                guard !jobBlocks.values.contains($0), !asideBlocks.contains($0) else { return false }
                if case .tool(_, _, .running, _, _) = items[$0] { return true }
                return false
            }
    }

    /// Cancellation can end a run without delivering a result for its last tool.
    /// Shows `text` on the header of the tool started as `id` while it runs; a report for an ended call, or for none, changes nothing.
    mutating func noteProgress(_ text: String, id: String) {
        // A clock that has not ended is a call still running.
        guard let index = toolBlocks[id], var clock = progress[index], clock.ended == nil, clock.note != text else {
            return
        }
        clock.note = text
        progress[index] = clock
        revisions[index] = bump()
    }

    mutating func finishRunProgress() {
        finishThinking()
        while latestForegroundTool != nil {
            finishTool(.failed("run ended without a tool result"))
        }
    }

    /// The person stopped the turn (roadmap 0142): every block still going, reasoning and foreground tools, ends now and turns orange.
    /// Background jobs go on. A tool's result arriving later is still kept.
    mutating func interruptRunning(at now: ContinuousClock.Instant = .now) {
        // Reasoning cut off midway is replaced by one message, not left half written (roadmap 0163); the session keeps what the model sent.
        if let index = lastUnqueuedIndex, case .thinking = items[index], progress[index]?.ended == nil {
            replace(at: index, with: .notice(Self.stoppedWhileThinking, isError: false))
            interrupted.insert(index)
        }
        finishThinking(now: now)
        while let index = latestForegroundTool,
            case .tool(let name, let summary, _, let output, let input) = items[index]
        {
            finishProgress(at: index, now: now)
            interrupted.insert(index)
            items[index] = .tool(name: name, summary: summary, status: .interrupted, output: output, fullInput: input)
            revisions[index] = bump()
        }
    }

    /// Puts `item` at `index`, a different kind of block than was there, laying out again both it and the block after it: whether a block
    /// has a blank row above depends on the one before it (``ScreenComposer/isSpaced(_:)``), and the layout cache knows only revisions.
    mutating func replace(at index: Int, with item: Item) {
        items[index] = item
        progress[index] = nil
        revisions[index] = bump()
        if revisions.indices.contains(index + 1) { revisions[index + 1] = bump() }
    }

    /// What a turn stopped during the model's reasoning shows in its place.
    static let stoppedWhileThinking = "Stopped while the model was thinking."

    /// Adds a queued message with a spinner of its own without disturbing any live thinking block above it.
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!QueuedMessageNeverCutsThinking"))
    mutating func addQueued(_ text: String, now: ContinuousClock.Instant = .now) {
        appendRaw(.queued(text))
        progress[items.count - 1] = BlockProgress(at: now, spinner: spinnerStyle)
    }

    /// Stops live spinners on any remaining queued items (for example when a thread run ends without accepting them).
    mutating func finishQueuedProgress(now: ContinuousClock.Instant = .now) {
        for index in progress.live where items.indices.contains(index) {
            if case .queued = items[index] { finishProgress(at: index, now: now) }
        }
    }

    var hasLiveProgress: Bool { !progress.live.isEmpty }

    /// Only live blocks change revision; completed blocks remain cached across animation ticks.
    mutating func advanceProgress(at instant: ContinuousClock.Instant = .now, advancingFrames: Bool = true) {
        for index in progress.live {
            progress[index]?.sampled = instant
            if advancingFrames { progress[index]?.frame += 1 }
            revisions[index] = bump()
        }
    }

    mutating func finishProgress(at index: Int, now: ContinuousClock.Instant = .now) {
        guard progress[index]?.ended == nil else { return }
        progress[index]?.ended = now
        revisions[index] = bump()
    }

    /// Ends the active thinking block (the last non-queued item), if one is open. One that said nothing (roadmap 0081: empty, only white
    /// space, as a provider that hides its reasoning streams it) is dropped instead (or hidden as `.trimmed` when queued items sit below it
    /// so queued indices stay stable): live, its spinner said the model was thinking; ended, it would be a header that opens on nothing.
    /// Only the screen loses it: the session file and what is sent back to the provider keep the block.
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!ResumedTranscriptHasNoLiveThinking"))
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!LiveProgressCleanAfterResponse"))
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!QueuedMessageNeverCutsThinking"))
    mutating func finishThinking(now: ContinuousClock.Instant = .now) {
        guard let index = lastUnqueuedIndex, case .thinking(let text) = items[index] else { return }
        guard Self.saysSomething(text) else {
            if index == items.count - 1 {
                items.removeLast()
                revisions.removeLast()
                progress[index] = nil
                folds.clearChoice(for: index)
            } else {
                replace(at: index, with: .trimmed)
                folds.clearChoice(for: index)
            }
            return
        }
        finishProgress(at: index, now: now)
    }
}
