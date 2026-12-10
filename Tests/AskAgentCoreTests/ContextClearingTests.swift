import AemiJSON
import AskAI
import Testing

@testable import AskAgentCore

/// Light compaction (roadmap 0032, the owner's choice of 2026-11-12): once the context reaches the trigger, a tool's old output and
/// earlier reasoning before the kept tail leave the request; the session keeps them, and every request after reaches as far.
@Suite("Old tool output and reasoning are cleared before the kept tail")
struct ContextClearingTests {
    private static let big = String(repeating: "x", count: 40_000)

    /// A call with reasoning, its result, `rounds` times; the last response reports `tokens`.
    private func context(rounds: Int, tokens: Int, compactedFirst: Bool = false) throws -> [SessionEntry] {
        try context(sizes: Array(repeating: 1_000, count: rounds - 1) + [tokens], compactedFirst: compactedFirst)
    }

    /// The same, the response of each round reporting its own size; `between` is recorded before the round `at`.
    private func context(
        sizes: [Int],
        compactedFirst: Bool = false,
        between: SessionPayload? = nil,
        at: Int = 0,
        rewritten: Int? = nil,
        tool: (Int) -> String = { _ in "bash" }
    ) throws -> [SessionEntry] {
        let input = try JSONObject(validating: Array("{}".utf8))
        var payloads: [SessionPayload] = compactedFirst ? [] : [.user("start")]
        for (round, tokens) in sizes.enumerated() {
            if let between, round == at { payloads.append(between) }
            let response = AssembledResponse(
                id: "m\(round)",
                model: "x",
                blocks: [
                    .thinking(text: "why \(round)", signature: "sig\(round)"),
                    .toolCall(id: "t\(round)", name: tool(round), input: input)
                ],
                stopReason: .toolUse,
                usage: TokenUsage(input: tokens),
                unrecognized: []
            )
            let rewrite = round == rewritten ? RequestRewrite(hooks: ["h"], bytesBefore: 9, bytesAfter: 1) : nil
            payloads += [
                .response(response, rewrite: rewrite),
                .toolResult(callID: "t\(round)", content: Self.big, isError: false)
            ]
        }
        var entries: [SessionEntry] = []
        if compactedFirst {
            // A compaction's kept entries come before the new ones; theirs are sizes from before it.
            entries.append(
                SessionEntry(
                    id: EntryID("c"),
                    parentID: nil,
                    payload: .compaction(summary: "s", firstKept: EntryID("e0"))
                )
            )
        }
        for (offset, payload) in payloads.enumerated() {
            entries.append(
                SessionEntry(
                    id: EntryID("e\(offset)"),
                    parentID: offset == 0 ? nil : EntryID("e\(offset - 1)"),
                    payload: payload
                )
            )
        }
        return entries
    }

    @Test func `below the trigger nothing is cleared`() throws {
        #expect(
            ContextClearing.reach(in: try context(rounds: 8, tokens: 50_000), at: 90_000, keepingRecentBytes: 100_000)
                == nil
        )
    }

    @Test
    func
        `at the trigger, old output becomes a line and reasoning before the clearing leaves while later turns keep theirs`()
        throws
    {
        let entries = try context(sizes: Self.cleared)
        let cleared = try #require(ContextClearing.clearing(in: entries, at: 90_000, keepingRecentBytes: 100_000))
        #expect(cleared.outputsBefore > 1 && cleared.outputsBefore < entries.count - 2)
        #expect(cleared.reasoningBefore > cleared.outputsBefore && cleared.reasoningBefore < entries.count)
        let messages = RequestContext(
            entries,
            clearingBefore: cleared.outputsBefore,
            strippingReasoningBefore: cleared.reasoningBefore
        )
        .messages
        let results = messages.flatMap(\.blocks)
            .compactMap { block -> String? in
                if case .toolResult(_, let content, _, _) = block { return content }
                return nil
            }
        #expect(results.count == Self.cleared.count)
        #expect(results.first?.hasPrefix("[ask left this output out") == true)
        #expect(results.last == Self.big, "the kept tail's output is whole")
        let thinking = messages.flatMap(\.blocks)
            .compactMap { block -> String? in
                if case .thinking(let text, _) = block { return text }
                return nil
            }
        // Rounds 0..7 were recorded before the clearing changed the prefix; only post-clearing rounds 8..9 keep thinking.
        #expect(thinking == ["why 8", "why 9"])
        #expect(RequestContext(entries).messages != messages, "without a clearing the request is as before")
    }

    @Test func `a skill's instructions are kept whole when the outputs around them are cleared`() throws {
        let entries = try context(sizes: Array(repeating: 1_000, count: 7) + [95_000]) { $0 == 0 ? "skill" : "bash" }
        let reach = try #require(ContextClearing.reach(in: entries, at: 90_000, keepingRecentBytes: 100_000))
        let results = RequestContext(entries, clearingBefore: reach).messages.flatMap(\.blocks)
            .compactMap { block -> String? in
                if case .toolResult(_, let content, _, _) = block { return content }
                return nil
            }
        #expect(results.first == Self.big, "the skill's result is whole")
        #expect(results.dropFirst().first?.hasPrefix("[ask left this output out") == true, "the next output is cleared")
    }

    @Test func `a clearing that frees too little is not made, so the cache is not broken for it`() throws {
        let entries = try context(rounds: 2, tokens: 95_000)
        #expect(ContextClearing.reach(in: entries, at: 90_000, keepingRecentBytes: 30_000) == nil)
    }

    @Test func `the sizes a compaction kept from before it do not trigger a clearing`() throws {
        var entries = try context(rounds: 8, tokens: 95_000, compactedFirst: true)
        // Only the kept entries, none new: their 95,000 is the size before the compaction.
        entries = entries.map {
            $0.id == EntryID("e0") ? SessionEntry(id: $0.id, parentID: EntryID("x"), payload: $0.payload) : $0
        }
        #expect(ContextClearing.reach(in: entries, at: 90_000, keepingRecentBytes: 100_000) == nil)
    }

    /// Eight rounds reach 95,000 tokens, a clearing is made at a 90,000-token trigger, and the next response reports what is left.
    private static let cleared = Array(repeating: 1_000, count: 7) + [95_000, 20_000, 22_000]

    @Test func `a clearing made under a lower trigger reaches as far once the trigger is higher`() throws {
        // Measured (diary 2026-11-15): 14 clearings at a 408,945-token trigger, then a model whose trigger was 463,200; no response
        // had reached it, nothing was cleared, and the request went from 240,000 tokens to 3,330,961.
        let entries = try context(sizes: Self.cleared)
        let made = try #require(ContextClearing.reach(in: entries, at: 90_000, keepingRecentBytes: 100_000))
        #expect(ContextClearing.reach(in: entries, at: 150_000, keepingRecentBytes: 100_000) == made)
    }

    @Test func `a smaller count from another destination is that model's count, not a clearing`() throws {
        let other = SessionDestination(connectionID: "provider:b", authorizationID: nil, name: "b", model: "y")
        let entries = try context(sizes: Self.cleared, between: .destination(other), at: 8)
        #expect(ContextClearing.reach(in: entries, at: 150_000, keepingRecentBytes: 100_000) == nil)
    }

    @Test func `a smaller count after a hook rewrote the request is the hook's doing, not a clearing`() throws {
        let entries = try context(sizes: Self.cleared, rewritten: 8)
        #expect(ContextClearing.reach(in: entries, at: 150_000, keepingRecentBytes: 100_000) == nil)
    }

    @Test func `a count that falls by less than an eighth is not taken for a clearing`() throws {
        let entries = try context(sizes: Array(repeating: 1_000, count: 7) + [95_000, 85_000, 86_000])
        #expect(ContextClearing.reach(in: entries, at: 150_000, keepingRecentBytes: 100_000) == nil)
    }
}
