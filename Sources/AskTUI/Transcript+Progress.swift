internal import Contracts
internal import TerminalKitText

extension Transcript {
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
        if let index = items.indices.last, case .thinking = items[index], progress[index]?.ended == nil {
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

    /// Adds a queued message with a spinner of its own.
    mutating func addQueued(_ text: String, now: ContinuousClock.Instant = .now) {
        append(.queued(text))
        progress[items.count - 1] = BlockProgress(at: now, spinner: spinnerStyle)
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

    /// Ends the thinking block that is last, if one is. One that said nothing (roadmap 0081: empty, only white space, as a provider that
    /// hides its reasoning streams it) is dropped instead: live, its spinner said the model was thinking; ended, it would be a header that
    /// opens on nothing. Only the screen loses it: the session file and what is sent back to the provider keep the block.
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!ResumedTranscriptHasNoLiveThinking"))
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!LiveProgressCleanAfterResponse"))
    mutating func finishThinking(now: ContinuousClock.Instant = .now) {
        guard let index = items.indices.last, case .thinking(let text) = items[index] else { return }
        guard Self.saysSomething(text) else {
            items.removeLast()
            revisions.removeLast()
            progress[index] = nil
            folds.clearChoice(for: index)
            return
        }
        finishProgress(at: index, now: now)
    }
}
