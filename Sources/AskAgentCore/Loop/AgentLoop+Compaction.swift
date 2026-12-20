internal import AskAI

/// Compaction in the loop (roadmap 0030): summarise the context before the kept tail and record it.
extension AgentLoop {
    /// Whether to compact before the next request: the window is full, or the context reached the threshold and
    /// something sits before the kept tail to summarise. Synchronous and O(1) in the common case, since it runs
    /// before every request: a small window floors the threshold (its margin leaves nothing of the window), so
    /// the tail check keeps a whole conversation that fits the tail from trying every turn.
    func compactionDue(_ session: SessionRecorder, contextFull: Bool) -> Bool {
        if contextFull { return true }
        guard let threshold = budget.compactAtTokens else { return false }
        return session.reading { tree in
            guard (Compaction.contextTokens(sinceCompactionIn: tree) ?? 0) >= threshold else { return false }
            return Compaction.hasContent(beforeTailIn: tree, keepingRecentBytes: budget.keepRecentBytes)
        }
    }

    /// Compacts now, at the user's request, whatever the context's size. A summary that cannot be made is reported
    /// as a ``AgentEvent/compactionFailed(_:)``, and the session is left whole.
    /// - Throws: ``AgentError/cancelled`` when aborted.
    public func compactNow(in session: SessionRecorder, events: (AgentEvent) -> Void) async throws(AgentError) {
        try await compact(session, contextFull: false, explicit: true, events: events)
    }

    /// Compacts the session's context.
    ///
    /// A threshold compaction with nothing before the kept tail is skipped: it has nothing to do, and a window
    /// whose threshold sits at the floor would otherwise announce its own no-op on every turn. An explicit
    /// compaction still reports it, because the user asked. A threshold compaction that fails is reported and
    /// skipped: the run goes on with the whole context. A full window cannot go on without one, so its failure
    /// ends the run.
    /// - Parameters:
    ///   - session: the session whose context is compacted.
    ///   - contextFull: the window refused the request, so the compaction cannot be skipped.
    ///   - explicit: the user asked for this compaction, so "nothing to summarise" is reported rather than
    ///     skipped.
    ///   - events: where completed steps are reported.
    /// - Throws: ``AgentError``, only when `contextFull` or on abort.
    func compact(
        _ session: SessionRecorder,
        contextFull: Bool,
        explicit: Bool = false,
        events: (AgentEvent) -> Void
    ) async throws(AgentError) {
        let context = session.tree.context()
        if !contextFull, !explicit, Compaction.cut(context, keepingRecentBytes: budget.keepRecentBytes) == nil {
            return
        }
        // @dl:accept -- each hook point asks its hooks the same way through HookDeadline.ask; the point, answer type and fallback are the data
        var extraInstructions: [String] = []
        for hook in hooks {
            let decision = await HookDeadline.ask(
                hook,
                at: "compaction.before",
                clock: clock,
                orElse: .allow,
                timedOut: events
            ) {
                await hook.compactionBefore(entries: context)
            }
            if case .instructions(let text) = decision, !text.allSatisfy(\.isWhitespace) {
                extraInstructions.append(text)
            }
        }
        events(.compacting)
        do {
            let (summary, usage, firstKept) = try await summarise(
                context,
                contextFull: contextFull,
                extraInstructions: extraInstructions,
                events: events
            )
            readCache.invalidate()
            try record(.compaction(summary: summary, firstKept: firstKept), in: session)
            events(.compacted(summary: summary, usage: usage))
            for hook in hooks {
                await HookDeadline.ask(hook, at: "compaction.after", clock: clock, orElse: (), timedOut: events) {
                    await hook.compactionAfter(summary: summary, usage: usage)
                }
            }
        } catch {
            if contextFull || error == .cancelled { throw error }
            events(.compactionFailed(String(describing: error)))
        }
    }

    /// Each tool result in a summary request that had to be made smaller keeps at most this much of its output.
    static var clippedResultBytes: Int { 4_096 }

    /// `summary`, followed by the skills loaded in `summarised` when there were any (``Compaction/skillsNote(for:)``).
    static func noting(_ summarised: ArraySlice<SessionEntry>, after summary: String) -> String {
        Compaction.skillsNote(for: summarised).map { summary + "\n\n" + $0 } ?? summary
    }

    /// Asks the model to summarise everything before the kept tail.
    ///
    /// The first request is the context as last sent plus the instruction, so the provider reads it from its cache
    /// (ADR-0026). When that is refused for its length, or is clearly too long to send, only the part being replaced is
    /// summarised, as it was last sent and with each tool output clipped, in as many requests as it takes for each to fit
    /// (``summariseInParts(_:instruction:events:)``, ADR-0155). When the model writes no summary, a mechanical record of
    /// the part takes its place (``Compaction/record(of:)``).
    /// - Parameters:
    ///   - context: the context as the tree gives it.
    ///   - contextFull: the compaction cannot be skipped, so the kept tail shrinks if it would leave nothing.
    ///   - extraInstructions: additional summarisation instructions from `compaction.before` hooks.
    ///   - events: where retries are reported.
    /// - Returns: the summary, the usage of the requests that made it, and the first entry kept word for word.
    /// - Throws: ``AgentError`` when there is nothing to summarise or the requests fail.
    private func summarise(
        _ context: [SessionEntry],
        contextFull: Bool,
        extraInstructions: [String] = [],
        events: (AgentEvent) -> Void
    )
        async throws(AgentError) -> (summary: String, usage: TokenUsage, firstKept: EntryID)
    {
        let tail = budget.keepRecentBytes
        guard
            let cut = Compaction.cut(context, keepingRecentBytes: tail)
                ?? (contextFull ? Compaction.cut(context, keepingAtMost: tail) : nil)
        else { throw .provider("nothing before the recent messages to summarise") }
        let instruction = ([Compaction.instruction] + extraInstructions).joined(separator: "\n\n")
        let cleared = clearing(in: context)
        do {
            let whole = request(for: context, clearing: cleared) { _ in }
            let response = try await summaryResponse(to: whole, instruction: instruction, events: events)
            let text = Self.text(of: response)
            // No summary from the model, as a reasoning model out of reply budget does: record the part instead.
            let summary = !text.allSatisfy(\.isWhitespace) ? text : Compaction.record(of: context[..<cut])
            return (Self.noting(context[..<cut], after: summary), response.usage, context[cut].id)
        } catch .contextOverflow {
            let kept = ContextClearing.keptCalls(in: context[..<cut])
            let outputsBefore = cleared?.outputsBefore ?? 0
            let sent = context[..<cut].enumerated()
                .map { index, entry in
                    index < outputsBefore
                        ? SessionEntry(
                            id: entry.id,
                            parentID: entry.parentID,
                            payload: ContextClearing.cleared(entry.payload, keeping: kept)
                        )
                        : SessionEntry(
                            id: entry.id,
                            parentID: entry.parentID,
                            payload: ContextClearing.strippingReasoning(entry.payload)
                        )
                }
            let older = Compaction.clippingResults(sent, toBytes: Self.clippedResultBytes)
            let made = try await summariseInParts(older, instruction: instruction, events: events)
            return (Self.noting(context[..<cut], after: made.summary), made.usage, context[cut].id)
        }
    }

    /// The model's reply to `request` followed by the summary instruction. Only retries are reported; the summary is ask's own
    /// request and is not shown as the assistant speaking.
    /// - Throws: ``AgentError/contextOverflow(_:)`` when the request is refused for its length, by the server or before it is sent.
    func summaryResponse(to request: ModelRequest, instruction: String, events: (AgentEvent) -> Void)
        async throws(AgentError) -> AssembledResponse
    {
        var request = request
        if request.messages.last?.role == .user {
            request.messages[request.messages.count - 1].blocks.append(.text(instruction))
        } else {
            request.messages.append(ModelMessage(role: .user, blocks: [.text(instruction)]))
        }
        try refuseIfClearlyTooLong(request)
        if let local = compactionProvider {
            var handed = request
            handed.model = local.model
            handed.tools = []
            handed.thinking = nil
            var localLoop = withoutRetries()
            localLoop.provider = local.provider
            if let reply = try? await localLoop.stream(handed, events: { _ in }),
                !Self.text(of: reply).allSatisfy(\.isWhitespace)
            {
                return reply
            }
        }
        return try await stream(request) { event in
            if case .retrying = event { events(event) }
        }
    }

    /// The text a response wrote, its blocks joined.
    static func text(of response: AssembledResponse) -> String {
        response.blocks.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }
}
