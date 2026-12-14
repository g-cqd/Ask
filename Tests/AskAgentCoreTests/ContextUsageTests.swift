internal import AskAI
internal import Testing

@testable import AskAgentCore

@Suite("Context occupancy measures the last request, not session spend")
struct ContextUsageTests {
    @Test func `cached input and reply count toward the current window`() {
        var totals = UsageTotals()
        totals.add(TokenUsage(input: 20_000, output: 5_000, cacheRead: 20_000, cacheCreation: 5_000))
        #expect(totals.contextStatus(limit: 200_000) == "25%/200k")
        totals.add(TokenUsage(input: 1_000, output: 1_000))
        #expect(totals.contextStatus(limit: 200_000) == "1%/200k")
        #expect(totals.prompt == 46_000)
    }

    @Test func `unknown counts and capacities are not reported as zero`() {
        var totals = UsageTotals()
        #expect(totals.contextStatus(limit: 200_000) == "—%/200k")
        totals.add(TokenUsage(output: 100))
        #expect(totals.contextStatus(limit: 200_000) == "—%/200k")
        #expect(totals.contextStatus(limit: nil) == "—%/?")
        #expect(totals.contextStatus(limit: 0) == "—%/?")
    }

    @Test func `compaction does not mistake the summary request for the kept context`() {
        var totals = UsageTotals()
        totals.add(TokenUsage(input: 100_000, output: 1_000), isCompaction: true)
        #expect(totals.contextTokens == nil)
        #expect(totals.contextStatus(limit: 1_000_000) == "—%/1.0M")
        totals.add(TokenUsage(input: 50_000, output: 10_000))
        #expect(totals.contextStatus(limit: 1_000_000) == "6%/1.0M")
    }

    @Test func `rebuilding active context occupancy adjusts for post-response context clearing and compaction`() throws
    {
        // Turn 1 had 500k tokens and a giant 400KB tool result that ContextClearing now omits for a smaller 200k-window model.
        let giantOutput = String(repeating: "x", count: 1_200_000)  // ~300k tokens at 4 B/tok
        var tree = SessionTree()
        _ = try tree.append(.user("read big file"))
        _ = try tree.append(
            .response(
                AssembledResponse(
                    id: "r1",
                    model: "claude-opus-5-5",
                    blocks: [.toolCall(id: "c1", name: "read", input: .empty)],
                    stopReason: .toolUse,
                    usage: TokenUsage(input: 20_000, output: 500),
                    unrecognized: []
                )
            )
        )
        _ = try tree.append(.toolResult(callID: "c1", content: giantOutput, isError: false))
        _ = try tree.append(
            .response(
                AssembledResponse(
                    id: "r2",
                    model: "claude-opus-5-5",
                    blocks: [.text(String(repeating: "y", count: 85_000))],
                    stopReason: .endTurn,
                    usage: TokenUsage(input: 100, output: 21_400, cacheRead: 320_000),
                    unrecognized: []
                )
            )
        )
        let entries = tree.activeBranch()
        // Under a 1M window (trigger ~ 390k), clearing has not dropped e3: active occupancy is 341,500.
        let beforeSwitch = ContextOccupancy.estimate(entries, contextWindow: 1_000_000)
        #expect(beforeSwitch == 341_500)

        // Switching to a 200k window (trigger = 80k) causes ContextClearing to omit e3 (~300k tokens freed!),
        // so accurate context occupancy for the new model drops dramatically instead of claiming 160%/200k!
        let afterSwitch = ContextOccupancy.estimate(entries, contextWindow: 200_000)
        #expect(afterSwitch != nil && afterSwitch! < 60_000)
    }
}
