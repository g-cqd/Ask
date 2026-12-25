internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Contracts

extension AgentConversation {
    /// Whether `response` ends with a thinking block (possibly followed only by non-displayable blocks),
    /// so a live or replayed transcript must explicitly close its thinking progress when the response ends.
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!LiveProgressCleanAfterResponse"))
    static func endsWithThinking(_ response: AssembledResponse) -> Bool {
        for block in response.blocks.reversed() {
            switch block {
                case .thinking: return true
                case .text, .toolCall: return false
                case .redactedThinking, .unrecognized: continue
            }
        }
        return false
    }

    /// What the screen shows for one loop event: nothing, or one update, or two when a connection drops.
    static func updates(for event: AgentEvent) -> [ConversationUpdate] {
        switch event {
            case .compacting: return [.compacting(true)]
            case .responded(let response):
                let finish: [ConversationUpdate] = endsWithThinking(response) ? [.thinkingFinished] : []
                let refusal: [ConversationUpdate] =
                    RunNotices.refusal(for: event).map { [.notice($0, isError: true)] } ?? []
                return finish + refusal
            // A dropped connection is shown in the status bar with explicit attempt, countdown, and concise reason;
            // the full diagnostic line is also recorded as a detail for `--verbose` / `/verbose`.
            case .retrying(let attempt, let total, let delay, let reason):
                return [
                    .connectionStatus(.retrying(attempt: attempt, of: total, delay: delay, reason: reason)),
                    .detail(RunNotices.retry(attempt: attempt, of: total, delay: delay, reason: reason))
                ]
            case .waitingForNetwork: return [.waitingForNetwork]
            case .connection(let activity):
                return [Self.connectionUpdate(for: activity)]
            case .compacted(let summary, let usage):
                return [.compactionFinished(.succeeded, text: summary, tokens: UsageTotals.compactionTokens(usage))]
            case .compactionFailed(let reason): return [.compactionFinished(.failed("failed"), text: reason)]
            case .promptBlocked(let prompt, let reason):
                return [.promptRefused(id: prompt.id), .notice(reason, isError: true)]
            case .hookContinued, .hookContinuesStopped, .hookAnswered, .hookChangedPrompt,
                .hookRewroteRequest, .hookAddedContext, .hookTimedOut:
                return RunNotices.hook(for: event).map { [.notice($0, isError: false)] } ?? []
            default: return update(for: event).map { [$0] } ?? []
        }
    }

    private static func connectionUpdate(for activity: ConnectionActivity) -> ConversationUpdate {
        switch activity {
            case .connecting(let attempt, let total, let reason):
                .connectionStatus(.connecting(attempt: attempt, of: total, reason: reason))
            case .active:
                .connectionStatus(.active)
            case .offline(let reason):
                .connectionStatus(.offline(reason: reason))
            case .networkRestored(let attempt, let total):
                .connectionStatus(.networkRestored(attempt: attempt, of: total))
        }
    }

    /// What the screen shows for one loop event other than a compaction's, or nil when it shows nothing.
    private static func update(for event: AgentEvent) -> ConversationUpdate? {
        switch event {
            case .model(.textDelta(_, let text)): return .assistantText(text)
            case .model(.thinkingDelta(_, let text)): return .thinkingText(text)
            case .model(.notice(let text)): return .notice(text, isError: false)
            case .promptAccepted(let prompt):
                return .promptAccepted(id: prompt.id, text: SkillInvocation.shown(prompt.text))
            case .toolStarted(let id, let name, let input):
                // Decoded once for the whole block: a resumed session draws every call it holds (note n47).
                let started = ToolSummary.started(input, tool: name)
                return .toolStarted(
                    name: ToolSummary.shownName(name, input: input),
                    summary: started.header,
                    id: id,
                    fullInput: started.fullInput,
                    command: started.limits
                        .map {
                            ToolCommand(
                                timeout: $0.timeout.map(Duration.seconds),
                                yield: $0.yield.map(Duration.seconds),
                                defaultTimeout: .seconds(BashTool.defaultTimeout)
                            )
                        },
                    path: started.path,
                    // The bytes the call already holds, not a copy.
                    rawInput: input.bytes
                )
            case .toolFinished(let id, _, let output):
                // The last line only for a failure, read from the output's end: splitting every output for it cost seconds (n47).
                return .toolFinished(
                    output.isError ? .failed(TextLines.last(of: output.content) ?? "") : .succeeded,
                    output: output.content,
                    id: id,
                    backgroundJob: output.backgroundJob,
                    replacements: output.facts.replacements,
                    // The bytes are shared with the session's record, not copied (roadmap 0208).
                    images: output.images.map { ToolImage(mediaType: $0.mediaType, data: $0.data) }
                )
            case .repaired(let repairs):
                return .notice("Repaired the context: \(RequestContext.describe(repairs)).", isError: false)
            case .continuedAtOutputLimit:
                return .detail("The response hit the output limit; asking the model to continue.")
            default: return nil
        }
    }
}
