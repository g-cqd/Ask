internal import AskAI
internal import Contracts

/// Computes accurate live context occupancy across provider responses, `ContextClearing` tool/reasoning drops,
/// compactions, and mid-session model switches.
public enum ContextOccupancy {
    /// Subtracts the estimated tokens freed by post-response `ContextClearing` from a recorded response's occupancy,
    /// clamping below by `floorTokens` (the un-cleared tail + prompt floor) and above by `recordedTokens`.
    @Proof(.realizes, .smt2("adjustedOccupancyTokens"))
    @Spec(
        requires: [
            "recordedTokens >= 0",
            "recordedTokens <= 1_000_000_000",
            "freedTokens >= 0",
            "freedTokens <= 1_000_000_000",
            "floorTokens >= 0",
            "floorTokens <= recordedTokens"
        ],
        ensures: [
            "result >= floorTokens",
            "result <= recordedTokens",
            "implies(freedTokens == 0, result == recordedTokens)"
        ]
    )
    static func adjustedOccupancyTokens(
        recordedTokens: Int,
        freedTokens: Int,
        floorTokens: Int
    ) -> Int {
        let reduced = recordedTokens > freedTokens ? recordedTokens - freedTokens : 0
        return reduced > floorTokens ? reduced : floorTokens
    }

    /// Estimates the active context's token occupancy for a target `contextWindow` (and optional compaction settings),
    /// accounting for any `ContextClearing` drops that take effect on the next request under that window.
    public static func estimate(
        _ context: [SessionEntry],
        contextWindow: Int?,
        maxOutputTokens: Int? = nil,
        requestedCompactAt: Int? = nil,
        compactAtShare: Int? = nil
    ) -> Int? {
        guard !context.isEmpty else { return nil }
        let start = ContextClearing.firstNew(in: context)
        let budget = effectiveBudget(
            contextWindow: contextWindow,
            maxOutputTokens: maxOutputTokens,
            requestedCompactAt: requestedCompactAt,
            compactAtShare: compactAtShare
        )
        let clearing = budget.compactAtTokens.flatMap { threshold in
            ContextClearing.clearing(
                in: context,
                at: Int(Double(threshold) * ContextClearing.share),
                keepingRecentBytes: budget.keepRecentBytes
            )
        }
        // Find the last non-rewritten response written since the latest compaction that reported input/cache tokens.
        var lastMeasured: (index: Int, tokens: Int)?
        if start < context.count {
            for idx in stride(from: context.count - 1, through: start, by: -1) {
                if case .response(let response, let rewrite) = context[idx].payload,
                    rewrite == nil,
                    let tokens = responseTokens(response.usage)
                {
                    lastMeasured = (idx, tokens)
                    break
                }
            }
        }
        guard let measured = lastMeasured else {
            // Immediately after a compaction (or before any response), estimate directly from the active context's kept bytes.
            let bytes = liveBytes(in: context, range: 0 ..< context.count, clearing: clearing)
            return bytes > 0 ? Swift.max(1, (bytes + 3) / 4) : nil
        }
        let trailingBytes = liveBytes(in: context, range: (measured.index + 1) ..< context.count, clearing: clearing)
        let trailingTokens = (trailingBytes + 3) / 4

        // Determine whether ContextClearing now omits outputs/reasoning that were STILL PRESENT when `measured` ran.
        let clearingBeforeMeasured = budget.compactAtTokens.flatMap { threshold in
            ContextClearing.clearing(
                in: Array(context[...measured.index]),
                at: Int(Double(threshold) * ContextClearing.share),
                keepingRecentBytes: budget.keepRecentBytes
            )
        }
        // Wait: `measured` itself may have run under an OLDER model with a larger window (higher trigger), so its
        // recorded token count included giant tool outputs that `clearingBeforeMeasured` under the NEW model's smaller
        // window will omit! Detect whether `measured`'s recorded size is still larger than what remains live up to `measured.index`.
        let newlyClearedBytes = newlyFreedBytes(
            in: context,
            upTo: measured.index,
            recordedTokens: measured.tokens,
            targetClearing: clearing ?? clearingBeforeMeasured
        )
        guard newlyClearedBytes > 0 else {
            return measured.tokens + trailingTokens
        }
        let liveUpToMeasured = liveBytes(in: context, range: 0 ..< (measured.index + 1), clearing: clearing)
        let floorTokens = Swift.min(measured.tokens, Swift.max(1, (liveUpToMeasured + 3) / 4))
        let freedTokens = newlyClearedBytes / 4
        let adjusted = adjustedOccupancyTokens(
            recordedTokens: measured.tokens,
            freedTokens: freedTokens,
            floorTokens: floorTokens
        )
        return adjusted + trailingTokens
    }

    private static func effectiveBudget(
        contextWindow: Int?,
        maxOutputTokens: Int?,
        requestedCompactAt: Int?,
        compactAtShare: Int?
    ) -> ContextBudget {
        let shareThreshold = contextWindow.flatMap { window in
            compactAtShare.map { window * $0 / 100 }
        }
        let defaultCompact = contextWindow.map { window -> Int in
            let reply = Swift.max(1, Swift.min(maxOutputTokens ?? ContextBudget.defaultMaximumTokens, window / 4))
            let margin = Swift.max(window / 10, 4_096)
            return Swift.max(1, window - reply - margin)
        }
        return ContextBudget(
            contextWindow: contextWindow,
            maxOutputTokens: maxOutputTokens,
            requestedCompactAt: shareThreshold ?? requestedCompactAt ?? defaultCompact
        )
    }

    private static func responseTokens(_ usage: TokenUsage) -> Int? {
        guard usage.input != nil || usage.cacheRead != nil || usage.cacheCreation != nil else { return nil }
        return (usage.input ?? 0) + (usage.cacheRead ?? 0) + (usage.cacheCreation ?? 0) + (usage.output ?? 0)
    }

    /// Bytes newly omitted by `targetClearing` that were still counted in `recordedTokens`.
    private static func newlyFreedBytes(
        in context: [SessionEntry],
        upTo measuredIndex: Int,
        recordedTokens: Int,
        targetClearing: ContextClearing.Clearing?
    ) -> Int {
        guard let targetClearing else { return 0 }
        let kept = ContextClearing.keptCalls(in: context[...measuredIndex])
        let outputLimit = Swift.min(targetClearing.outputsBefore, measuredIndex + 1)
        let reasoningLimit = Swift.min(targetClearing.reasoningBefore, measuredIndex + 1)
        var candidateFreed = 0
        for idx in 0 ..< Swift.max(outputLimit, reasoningLimit) {
            switch context[idx].payload {
                case .toolResult(let id, let content, _, _, _) where idx < outputLimit && !kept.contains(id):
                    let stubLen = ContextClearing.stub(for: content).utf8.count
                    if content.utf8.count > stubLen { candidateFreed += content.utf8.count - stubLen }
                case .response(let response, _) where idx < reasoningLimit:
                    for block in response.blocks {
                        switch block {
                            case .thinking(let text, let sig): candidateFreed += text.utf8.count + sig.utf8.count
                            case .redactedThinking(let data): candidateFreed += data.utf8.count
                            default: break
                        }
                    }
                default: break
            }
        }
        guard candidateFreed > 0 else { return 0 }
        // If recordedTokens already dropped after an earlier clearing that covered these exact entries,
        // liveBytes + candidateFreed would greatly exceed recordedTokens * 4; only subtract what was actually still in recordedTokens.
        let remainingLiveBytes = liveBytes(in: context, range: 0 ..< (measuredIndex + 1), clearing: targetClearing)
        let impliedFullTokens = (remainingLiveBytes + candidateFreed) / 4
        guard recordedTokens > (remainingLiveBytes / 4) + (ContextClearing.minimumBytes / 8),
            recordedTokens >= impliedFullTokens / 2
        else { return 0 }
        return candidateFreed
    }

    private static func liveBytes(
        in context: [SessionEntry],
        range: Range<Int>,
        clearing: ContextClearing.Clearing?
    ) -> Int {
        guard !range.isEmpty else { return 0 }
        let kept = ContextClearing.keptCalls(in: context)
        var total = 0
        for idx in range {
            let payload: SessionPayload
            if let clearing, idx < clearing.outputsBefore {
                payload = ContextClearing.cleared(context[idx].payload, keeping: kept)
            } else if let clearing, idx < clearing.reasoningBefore {
                payload = ContextClearing.strippingReasoning(context[idx].payload)
            } else {
                payload = context[idx].payload
            }
            total += payloadBytes(payload)
        }
        return total
    }

    private static func payloadBytes(_ payload: SessionPayload) -> Int {
        switch payload {
            case .user(let text, _): return text.utf8.count
            case .assistant(let text): return text.utf8.count
            case .compaction(let summary, _): return summary.utf8.count
            case .toolResult(_, let content, _, _, _): return content.utf8.count
            case .response(let response, _):
                return response.blocks.reduce(0) { sum, block in
                    switch block {
                        case .text(let t): sum + t.utf8.count
                        case .thinking(let t, let s): sum + t.utf8.count + s.utf8.count
                        case .redactedThinking(let d): sum + d.utf8.count
                        case .toolCall(_, let name, let input): sum + name.utf8.count + input.bytes.count
                        case .unrecognized(let u): sum + u.utf8.count
                    }
                }
            case .destination, .unrecognized: return 0
        }
    }
}
