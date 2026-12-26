/// Threads (roadmap 0194): each one's conversation is a transcript of its own, filled by its updates whether or not its lane is shown;
/// in its lane, the input talks to it.
extension ScreenController {
    /// An update from thread `id`, drawn in its conversation. During ``onMain(_:)`` the lane's view waits in the lane, so a thread whose
    /// lane is shown is changed there. Only what a conversation shows applies: a thread's run, status or questions are not main's.
    mutating func applyThread(_ id: String, _ update: ConversationUpdate) -> [Effect] {
        // A thread's model is its own, never main's label (owner, 2026-11-26), named in the same forms as main's.
        let forms: [String]? =
            switch update {
                case .label(let text): [text]
                case .labelVariants(let variants) where !variants.isEmpty: variants
                default: nil
            }
        if let forms {
            state.threadLabels[id] = forms
            // Its model changed: the `/model` list marks another one now.
            if state.lane?.id == id { forgetLaneChoices() }
            return []
        }
        if case .context(let text, _, _) = update {
            state.threadContexts[id] = text
            return []
        }
        let inLane = state.lane?.isThread == true && state.lane?.id == id
        var thread: ThreadView
        if inLane, let lane = state.lane {
            thread = ThreadView(
                transcript: lane.stashed,
                approval: lane.stashedApproval,
                questions: lane.stashedQuestions
            )
            state.lane?.stashed = Transcript()
        } else {
            thread = state.threads.removeValue(forKey: id) ?? ThreadView(transcript: newThreadTranscript())
        }
        // The thread's view stands in for main's while its update applies; main's scroll position is not the thread's
        // to move, and when this thread's lane is focused on screen its own scroll position holds across appends.
        let mainScrollback = state.scrollback
        swapView(&thread)
        let effects: [Effect]
        if inLane, let laneScrollback = state.lane?.stashedScrollback {
            state.scrollback = laneScrollback
            effects = holdingView { $0.applyInThread(update, threadID: id) }
            let updatedScrollback = state.scrollback
            state.lane?.stashedScrollback = updatedScrollback
        } else {
            effects = applyInThread(update, threadID: id)
        }
        swapView(&thread)
        state.scrollback = mainScrollback
        if inLane {
            state.lane?.stashed = thread.transcript
            state.lane?.stashedApproval = thread.approval
            state.lane?.stashedQuestions = thread.questions
        } else {
            state.threads[id] = thread
        }
        return effects
    }

    private mutating func swapView(_ thread: inout ThreadView) {
        swap(&thread.transcript, &state.transcript)
        swap(&thread.approval, &state.pendingApproval)
        swap(&thread.questions, &state.pendingQuestions)
    }

    /// Shows thread `runner`'s conversation in place of main's.
    mutating func enterThread(_ runner: RunnerInfo) -> [Effect] {
        let view = state.threads.removeValue(forKey: runner.id) ?? ThreadView(transcript: newThreadTranscript())
        state.lane = LaneView(
            id: runner.id,
            name: runner.name,
            stashed: state.transcript,
            stashedScrollback: state.scrollback,
            isThread: true,
            stashedApproval: state.pendingApproval,
            stashedQuestions: state.pendingQuestions
        )
        state.transcript = view.transcript
        state.pendingApproval = view.approval
        state.pendingQuestions = view.questions
        state.scrollback = 0
        state.stripSelection = nil
        clearSelection()
        return []
    }

    /// What is typed in a thread's lane goes to the thread, shown in its conversation; nil outside one.
    /// While the thread is actively working, the message is queued below the live thinking/reply block so it never
    /// cuts the model's chain of thought or answer in two, and promotes when the thread accepts it.
    mutating func sendToThread(_ text: String, followUp: Bool = false) -> [Effect]? {
        guard let lane = state.lane, lane.isThread else { return nil }
        guard text.contains(where: { !$0.isWhitespace }) else {
            state.transcript.addNotice("Give a message after /follow-up.", isError: true)
            return []
        }
        let isActive = state.runners.first { $0.id == lane.id }?.state.isActive == true
        if isActive {
            state.transcript.addQueued(text)
        } else {
            state.transcript.addUser(text)
        }
        showPictures(of: text)
        state.scrollback = 0
        return [followUp ? .followUpThread(id: lane.id, text: text) : .sendToThread(id: lane.id, text: text)]
    }

    private mutating func newThreadTranscript() -> Transcript {
        state.laneSerial += 1
        return state.transcript.emptyLike(revisionBase: state.laneSerial << 40)
    }

    /// The thread's conversation is the transcript while this runs, so what changes only a transcript is main's own handling.
    private mutating func applyInThread(_ update: ConversationUpdate, threadID: String) -> [Effect] {
        switch update {
            // Initial thread/subagent task: drawn in its transcript, never injected into Up/Down history.
            case .userPrompt(let text):
                state.transcript.addUser(text)
                if threadSawInitialTask.insert(threadID).inserted == false {
                    recordHistory(text, inLane: threadID)
                }
            case .systemPrompt(let text):
                state.transcript.addPromptOrMessage(text)
                threadSawInitialTask.insert(threadID)
            case .promptAccepted(_, let text):
                promoteThreadQueuedPrompt(text)
            // The thread's own questions, choice summaries, drafts, asides and compaction blocks stay in its lane.
            case .assistantText, .thinkingText, .thinkingFinished, .toolStarted, .toolFinished, .toolProgress,
                .jobOutput, .notice, .choiceSummary, .detail, .fillDraft, .editDraft, .askApproval, .askQuestions,
                .asideStarted, .asideFinished, .threadStarted, .threadMerged:
                return apply(update)
            case .compacting(let active):
                if active { startCompactionBlock() }
            case .compactionFinished(let status, let text, let tokens):
                finishThreadCompactionBlock(status, text: text, tokens: tokens)
            // Its run's end takes away what it still asked.
            case .runEnded:
                state.transcript.finishRunProgress()
                state.transcript.finishQueuedProgress()
                state.pendingApproval = nil
                state.pendingQuestions = nil
            default: break
        }
        return []
    }

    /// Promotes a queued thread prompt in place (or below intervening work) when the thread loop accepts it,
    /// or appends it as a prompt/message block when it arrived from another run while the thread was running.
    private mutating func promoteThreadQueuedPrompt(_ text: String) {
        let matchIndex =
            state.transcript.items.firstIndex {
                if case .queued(let queued) = $0 { return queued == text }
                return false
            }
            ?? state.transcript.items.firstIndex {
                if case .queued = $0 { return true }
                return false
            }
        if let index = matchIndex, case .queued(let queued) = state.transcript.items[index] {
            showSent(at: index, queued: queued, as: text)
        } else {
            state.transcript.addPromptOrMessage(text)
        }
    }

    /// Finishes the thread's compaction block without disturbing main's `state.compacting` flag.
    /// Starts a fresh compaction block when none is currently `.running`, so repeated compactions in a thread
    /// (live or replayed) never overwrite an earlier finished compaction block.
    private mutating func finishThreadCompactionBlock(
        _ status: Transcript.ToolStatus,
        text: String,
        tokens: String?
    ) {
        let hasRunningCompaction: Bool =
            if let existing = state.transcript.toolBlocks[Self.compactionBlock],
                state.transcript.items.indices.contains(existing),
                case .tool(_, _, .running, _, _) = state.transcript.items[existing]
            {
                true
            } else {
                false
            }
        if !hasRunningCompaction { startCompactionBlock() }
        if let tokens { state.transcript.renameTool(summary: tokens, id: Self.compactionBlock) }
        state.transcript.finishTool(status, output: text, id: Self.compactionBlock)
    }
}
