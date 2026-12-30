internal import AskAI
internal import Contracts

/// Light compaction (roadmap 0032, the owner's choice of 2026-11-12). Once the context reaches a trigger below the compaction
/// threshold, a tool's output and the reasoning before the kept tail leave the request: an output becomes one line saying so, the
/// reasoning is not sent. Compaction then comes later; the session keeps everything, and the summary is still made from all of it.
///
/// Nothing is recorded. How far the clearing reaches is worked out from the context alone, a walk over the responses' recorded sizes,
/// so every request after a clearing has the same prefix (the provider's cache breaks once, at the clearing) and a resumed session
/// sends what it sent. A clearing is made only when it frees as many bytes as the trigger has tokens (about a quarter of the context),
/// and at least ``minimumBytes``: each one makes the provider cache the prefix again, so a few large ones are cheaper than many small.
enum ContextClearing {
    /// The least a clearing frees, whatever the trigger.
    static let minimumBytes = 64 * 1024
    /// The share of the compaction threshold that triggers a clearing.
    static let share = 0.6

    /// Exact trigger token count (`60%` of `threshold`) via fail-closed `CheckedFloatCast`.
    static func triggerTokens(for threshold: Int) -> Int {
        CheckedFloatCast.toInt(Double(threshold) * share) ?? (threshold / 5 * 3)
    }

    /// The tools whose results a clearing keeps: a skill's instructions guide the rest of the work, and a model that lost them would
    /// go on without them and not know it (the Agent Skills guide; owner, 2026-12-08). They are short beside the outputs cleared.
    static let keptTools: Set<String> = ["skill"]

    /// The calls in `context` to a tool in ``keptTools``, by id.
    static func keptCalls(in context: some Sequence<SessionEntry>) -> Set<String> {
        var kept = Set<String>()
        for entry in context {
            guard case .response(let response, _) = entry.payload else { continue }
            for case .toolCall(let id, let name, _) in response.blocks where keptTools.contains(name) {
                kept.insert(id)
            }
        }
        return kept
    }

    /// What stands in for an output that was cleared.
    static func stub(for content: String) -> String {
        let lines = content.utf8.reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
        return "[ask left this output out to keep the context small: \(lines) lines, \(content.utf8.count) bytes. "
            + "Run the tool again if it is needed.]"
    }

    /// Where a clearing cuts: outputs before `outputsBefore` become stubs, and reasoning before `reasoningBefore` is
    /// dropped so no turn signed against the pre-clearing prefix replays a mismatched thinking block.
    struct Clearing: Equatable, Sendable {
        let outputsBefore: Int
        let reasoningBefore: Int
    }

    /// The index in `context` before which output is cleared, or nil when nothing is.
    static func reach(in context: [SessionEntry], at trigger: Int, keepingRecentBytes keep: Int) -> Int? {
        clearing(in: context, at: trigger, keepingRecentBytes: keep)?.outputsBefore
    }

    /// The clearing cut in `context`: `outputsBefore` is the kept tail's cut at the last response whose size reached
    /// `trigger` and whose clearing freed enough (or after which a clearing shows in the sizes), and `reasoningBefore`
    /// reaches past that response so no turn signed before the clearing replays a thinking block whose prefix changed.
    ///
    /// The trigger is the current model's, and a clearing may have been made under a lower one, before a change of model or of
    /// `compactAt`. Measured (ADR-0155): 14 clearings at 408,945 tokens, then a model whose trigger was 463,200; no response had
    /// reached it, so nothing was cleared and a 240,000-token request became one of 3,330,961. A context only grows, so a response
    /// much smaller than the one before it, to the same model and as ask built it, is a clearing that was made: it is kept.
    static func clearing(in context: [SessionEntry], at trigger: Int, keepingRecentBytes keep: Int) -> Clearing? {
        var outputsBefore: Int?
        var reasoningBefore = 0
        var before: (index: Int, size: Int, model: String)?
        /// Moves the reach to the kept tail's cut at the response at `index`, when that clears at least `least` bytes more.
        func clear(at index: Int, freeing least: Int) {
            guard let cut = Compaction.cut(context[...index], keepingRecentBytes: keep), cut > (outputsBefore ?? 0)
            else { return }
            if freed(context[(outputsBefore ?? 0) ..< cut]) >= Swift.max(minimumBytes, least) {
                outputsBefore = cut
                reasoningBefore = nextReasoningBound(
                    previousReasoning: reasoningBefore,
                    responseIndex: index,
                    cut: cut,
                    contextCount: context.count
                )
            }
        }
        for index in firstNew(in: context) ..< context.count {
            switch context[index].payload {
                case .destination: before = nil
                case .response(let response, let rewrite):
                    let size = size(response.usage)
                    if let earlier = before, rewrite == nil, earlier.model == response.model,
                        fell(from: earlier.size, to: size)
                    {
                        clear(at: earlier.index, freeing: earlier.size - size)
                    }
                    // A request hooks rewrote, or one with no count, says nothing of the context's size.
                    before = rewrite == nil && size > 0 ? (index, size, response.model) : nil
                    if size >= trigger { clear(at: index, freeing: trigger) }
                default: continue
            }
        }
        // @dl:disable near-clone -- @Spec formal contract macro attribute syntax matches other integer @Spec declarations by design
        return outputsBefore.map { Clearing(outputsBefore: $0, reasoningBefore: reasoningBefore) }
    }
    /// Computes the reasoning-strip boundary `reasoningBefore >= outputsBefore` past `responseIndex` so no turn signed
    /// against the pre-clearing prefix replays a mismatched thinking block.
    @Proof(.realizes, .smt2("nextReasoningBound"))
    @Spec(
        requires: [
            "contextCount >= 1",
            "contextCount <= 1_000_000_000",
            "responseIndex >= 0",
            "responseIndex < contextCount",
            "cut > 0",
            "cut <= responseIndex + 1",
            "previousReasoning >= 0",
            "previousReasoning <= contextCount"
        ],
        ensures: [
            "result >= cut",
            "result >= previousReasoning",
            "result <= contextCount"
        ]
    )
    static func nextReasoningBound(
        previousReasoning: Int,
        responseIndex: Int,
        cut: Int,
        contextCount: Int
    ) -> Int {
        let after = responseIndex + 1
        let best = previousReasoning >= after ? previousReasoning : after
        let clamped = best < cut ? cut : best
        return clamped > contextCount ? contextCount : clamped
    }
    // @dl:enable near-clone

    /// Whether a response of `size` tokens after one of `earlier` shows a clearing between them: smaller by an eighth, and by what the
    /// least clearing frees at eight bytes a token. A clearing frees a quarter of the context or more; a model that drops its earlier
    /// reasoning, or counts a little differently from one request to the next, frees less.
    private static func fell(from earlier: Int, to size: Int) -> Bool {
        earlier - size >= Swift.max(minimumBytes / 8, earlier / 8)
    }

    /// `payload` as a request before the reach sends it; the result of a call in `kept` as it is.
    static func cleared(_ payload: SessionPayload, keeping kept: Set<String> = []) -> SessionPayload {
        switch payload {
            case .toolResult(let id, let content, let isError, let images, let facts):
                guard !kept.contains(id) else { return payload }
                let stub = stub(for: content)
                guard content.utf8.count > stub.utf8.count || !images.isEmpty else { return payload }
                return .toolResult(callID: id, content: stub, isError: isError, images: [], facts: facts)
            case .response(var response, let rewrite):
                response.blocks.removeAll(where: isReasoning)
                return .response(response, rewrite: rewrite)
            default:
                return payload
        }
    }

    /// `payload` with its reasoning blocks removed, keeping text and tool outputs whole.
    static func strippingReasoning(_ payload: SessionPayload) -> SessionPayload {
        guard case .response(var response, let rewrite) = payload else { return payload }
        response.blocks.removeAll(where: isReasoning)
        return .response(response, rewrite: rewrite)
    }

    /// Where the entries written since the last compaction start: the kept ones before them report sizes from before it
    /// and carry thinking blocks signed against the pre-compaction prefix.
    static func firstNew(in context: [SessionEntry]) -> Int {
        guard let first = context.first, case .compaction = first.payload else { return 0 }
        return context.firstIndex { $0.parentID == first.id } ?? context.count
    }

    private static func size(_ usage: TokenUsage) -> Int {
        (usage.input ?? 0) + (usage.cacheRead ?? 0) + (usage.cacheCreation ?? 0) + (usage.output ?? 0)
    }

    /// The bytes a clearing of `entries` frees: their outputs and their reasoning.
    private static func freed(_ entries: ArraySlice<SessionEntry>) -> Int {
        let kept = keptCalls(in: entries)
        return entries.reduce(0) { total, entry in
            switch entry.payload {
                case .toolResult(let id, let content, _, _, _): kept.contains(id) ? total : total + content.utf8.count
                case .response(let response, _):
                    total + response.blocks.filter(isReasoning).reduce(0) { $0 + reasoningBytes($1) }
                default: total
            }
        }
    }

    private static func isReasoning(_ block: ContentBlock) -> Bool {
        switch block {
            case .thinking, .redactedThinking: true
            default: false
        }
    }

    private static func reasoningBytes(_ block: ContentBlock) -> Int {
        switch block {
            case .thinking(let text, let signature): text.utf8.count + signature.utf8.count
            case .redactedThinking(let data): data.utf8.count
            default: 0
        }
    }
}
