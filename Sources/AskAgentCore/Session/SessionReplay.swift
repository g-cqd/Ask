// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
public import AskAI
internal import Contracts

/// A recorded session as the events that produced it, so a resumed conversation is shown by the same code that
/// showed it live.
///
/// A tool call is replayed where its result was recorded, started and finished together, as a live run shows it.
/// A call the run never answered finishes as interrupted, with the result the next request will carry for it.
public enum SessionReplay {
    /// One step: a prompt the user wrote, or something the loop reported.
    public enum Step: Sendable, Equatable {
        case prompt(String)
        /// The pictures pasted into the prompt just before (roadmap 0224).
        case pictures([ImagePart])
        case event(AgentEvent)
        /// Where the session's requests went from here: every recorded routing, for the reader to tell a change of model by the one
        /// before it (owner, 2026-11-27).
        case destination(SessionDestination)
    }

    /// The steps for `entries`, in order: a tree's active branch, root first.
    public static func steps(_ entries: [SessionEntry]) -> [Step] {
        var steps: [Step] = []
        var pending: [(id: String, name: String, input: JSONObject)] = []
        func interruptPending() {
            for call in pending {
                steps.append(.event(.toolStarted(id: call.id, name: call.name, input: call.input)))
                let output = ToolOutput(RequestContext.interruptedResult, isError: true)
                steps.append(.event(.toolFinished(id: call.id, name: call.name, output: output)))
            }
            pending.removeAll()
        }
        for entry in entries {
            // Not a turn: a call waiting for its result is not interrupted by it.
            if case .destination(let destination) = entry.payload {
                steps.append(.destination(destination))
                continue
            }
            if case .toolResult(let id, let content, let isError, let images, let facts) = entry.payload,
                let index = pending.firstIndex(where: { $0.id == id })
            {
                let call = pending.remove(at: index)
                steps.append(.event(.toolStarted(id: id, name: call.name, input: call.input)))
                var output = ToolOutput(content, isError: isError)
                output.facts = facts
                // The pictures too, so a resumed session shows them as the live one did (roadmap 0208).
                output.images = images
                steps.append(.event(.toolFinished(id: id, name: call.name, output: output)))
                continue
            }
            interruptPending()
            steps += replayed(entry.payload, calls: &pending)
        }
        interruptPending()
        return steps
    }

    /// Whether a recorded thinking block carries visible reasoning text to replay on screen.
    /// Empty or whitespace-only thinking blocks (such as Gemini thought-signature carriers, ADR-0090)
    /// stay in the session for wire re-encoding without creating an ongoing or empty UI block on resume.
    @Proof(.realizes, .smt2("shouldReplayThinkingBlock"))
    @Proof(.realizes, .tla("ReplayThinkingLifecycle!EmptyCarrierNeverShown"))
    @Spec(
        requires: ["hasVisibleContent >= 0", "hasVisibleContent <= 1"],
        ensures: [
            "implies(hasVisibleContent == 1, result)",
            "implies(hasVisibleContent == 0, !result)"
        ]
    )
    static func shouldReplayThinkingBlock(hasVisibleContent: Int) -> Bool {
        hasVisibleContent == 1
    }

    private static func replayed(
        _ payload: SessionPayload,
        calls: inout [(id: String, name: String, input: JSONObject)]
    ) -> [Step] {
        switch payload {
            case .destination, .unrecognized: return []
            case .user(let text, _) where text == AgentLoop.continuationPrompt: return [.event(.continuedAtOutputLimit)]
            case .user(let text, _) where AgentLoop.isReconnectionPrompt(text): return [.event(.continuedAfterDrop)]
            case .user(let text, let images):
                return [.prompt(SkillInvocation.shown(text))] + (images.isEmpty ? [] : [.pictures(images)])
            case .assistant(let text): return [.event(.model(.textDelta(index: 0, text)))]
            case .compaction(let summary, _): return [.event(.compacted(summary: summary, usage: TokenUsage()))]
            case .toolResult: return []  // Its call is not in context: the request drops it too.
            case .response(let response, _):
                var steps: [Step] = []
                for (index, block) in response.blocks.enumerated() {
                    switch block {
                        case .text(let text): steps.append(.event(.model(.textDelta(index: index, text))))
                        case .thinking(let text, _):
                            let visible = text.contains { !$0.isWhitespace } ? 1 : 0
                            if shouldReplayThinkingBlock(hasVisibleContent: visible) {
                                steps.append(.event(.model(.thinkingDelta(index: index, text))))
                            }
                        case .toolCall(let id, let name, let input): calls.append((id, name, input))
                        default: break
                    }
                }
                return steps + [.event(.responded(response))]
        }
    }
}
