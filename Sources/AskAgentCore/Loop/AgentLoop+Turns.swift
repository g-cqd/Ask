internal import AskAI

// A turn's tool calls, the reply that ends without any, and the records they leave; apart from AgentLoop.swift
// to keep each file under the 250-line ceiling and the type body under 200 lines.
extension AgentLoop {
    /// What a reply without tool calls means: the run is done, or it goes on after recording why.
    /// - Returns: whether the run continues.
    func continuesWithoutCalls(
        _ response: AssembledResponse,
        filled: Bool,
        in session: SessionRecorder,
        events: (AgentEvent) -> Void
    ) throws(AgentError) -> Bool {
        if filled {
            // The window filled: the next request is compacted first; say why the reply stopped.
            try record(.user(Self.contextFullPrompt), in: session)
            return true
        }
        if response.stopReason == Self.droppedStopReason {
            try record(.user(Self.reconnectionPrompt), in: session)
            events(.continuedAfterDrop)
            return true
        }
        switch response.stopReason {
            case .maxTokens:
                // Cut off mid-thought or mid-call: say so in the session and ask the model to carry on.
                try record(.user(Self.continuationPrompt), in: session)
                events(.continuedAtOutputLimit)
                return true
            case .pauseTurn:
                return true
            default:
                return false
        }
    }

    /// Runs a turn's calls, coalescing consecutive read-only calls into concurrent LLMCompiler waves
    /// (Kim et al., ICML 2024) when no hooks intercept execution, while recording every result in exact
    /// original call order so KV-cache prefixes and session transcripts stay deterministic.
    func runTurn(_ calls: [ToolInvocation], in session: SessionRecorder, events: (AgentEvent) -> Void)
        async throws(AgentError)
    {
        let limit = budget.toolOutputBytes.map { Swift.max(512, $0 / calls.count) }
        var addedContexts: [String] = []
        var completed = 0
        let waves: [ToolBatchScheduler.Wave] =
            hooks.isEmpty ? ToolBatchScheduler.partition(calls) : calls.map { .serial($0) }

        for wave in waves {
            guard !Task.isCancelled else {
                try recordNotRun(calls[completed...], in: session)
                throw .cancelled
            }
            switch wave {
                case .serial(let call):
                    let (rawOutput, contexts) = await runTool(call, events: events)
                    addedContexts += contexts
                    try recordCallOutput(rawOutput, for: call, limit: limit, in: session, events: events)
                    completed += 1
                case .parallel(let batch):
                    for call in batch {
                        events(.toolStarted(id: call.id, name: call.name, input: call.input))
                    }
                    let registry = tools
                    let prepared = batch.enumerated()
                        .map { idx, call -> (index: Int, call: ToolInvocation, state: (ToolContext, HookAnswers)) in
                            let answers = HookAnswers()
                            let ctx = approving(context.during(call: call.id), answers)
                                .offering(nestedTools(for: call, answers))
                            return (idx, call, (ctx, answers))
                        }
                    var results = [ToolOutput?](repeating: nil, count: batch.count)
                    await withTaskGroup(of: (Int, ToolOutput).self) { group in
                        for (idx, call, state) in prepared {
                            group.addTask {
                                let out = await registry.run(name: call.name, input: call.input, in: state.0)
                                return (idx, out)
                            }
                        }
                        for await (idx, out) in group {
                            results[idx] = out
                        }
                    }
                    for (idx, call, state) in prepared {
                        state.1.take().forEach(events)
                        let rawOutput = results[idx] ?? .error("Parallel tool call produced no output")
                        try recordCallOutput(rawOutput, for: call, limit: limit, in: session, events: events)
                        completed += 1
                    }
            }
        }
        if !addedContexts.isEmpty {
            let joined = addedContexts.joined(separator: "\n\n")
            try record(.user(joined), in: session)
            events(.hookAddedContext(joined))
        }
        guard !Task.isCancelled else { throw .cancelled }
    }

    private func recordCallOutput(
        _ rawOutput: ToolOutput,
        for call: ToolInvocation,
        limit: Int?,
        in session: SessionRecorder,
        events: (AgentEvent) -> Void
    ) throws(AgentError) {
        var output = rawOutput
        if let limit { output.content = Compaction.clipped(output.content, toBytes: limit, note: Self.clipNote) }
        try record(
            .toolResult(
                callID: call.id,
                content: output.content,
                isError: output.isError,
                images: output.images,
                facts: output.facts
            ),
            in: session
        )
        events(.toolFinished(id: call.id, name: call.name, output: output))
    }

    /// Streams one response for the tree's context, as the `request.before` hooks leave the request, and assembles it; nil when a change
    /// was offered while a retry waited. The rewrite, when hooks made one, goes with the response to be recorded.
    ///
    /// A request clearly longer than the window is refused here, unsent (ADR-0155), once a response has come since the last compaction:
    /// before one, the conversation is as short as compacting makes it, so the server decides and a wrong estimate cannot end the run.
    /// - Throws: ``AgentError/contextOverflow(_:)`` when the request is refused for its length, by the server or before it is sent.
    func respond(to tree: SessionTree, events: (AgentEvent) -> Void) async throws(AgentError)
        -> (response: AssembledResponse, rewrite: RequestRewrite?)?
    {
        let original = request(for: tree.context(), events: events)
        var sent = original
        var rewrittenBy: [String] = []
        for hook in hooks {
            let current = sent
            let decision = await HookDeadline.ask(
                hook,
                at: "request.before",
                clock: clock,
                orElse: .allow,
                timedOut: events
            ) { await hook.requestBefore(current) }
            if case .rewrite(let next) = decision {
                sent = next
                rewrittenBy.append(hook.name)
            }
        }
        if Compaction.contextTokens(sinceCompactionIn: tree) != nil { try refuseIfClearlyTooLong(sent) }
        guard let response = try await stream(sent, events: events, handsOver: true) else { return nil }
        let rewrite =
            rewrittenBy.isEmpty
            ? nil
            : RequestRewrite(
                hooks: rewrittenBy,
                bytesBefore: RequestRewrite.textBytes(of: original),
                bytesAfter: RequestRewrite.textBytes(of: sent)
            )
        return (response, rewrite)
    }

    /// Records `response` with the rewrite of the request it answered, says so, then shows it to the `response.after` hooks.
    mutating func recordResponse(
        _ response: AssembledResponse,
        rewrite: RequestRewrite?,
        in session: SessionRecorder,
        events: (AgentEvent) -> Void
    ) async throws(AgentError) {
        // An empty or thinking-only `end_turn` reply carries neither visible text nor a tool call; skipping the
        // session record keeps the transcript clean while still emitting `.responded` for usage accounting.
        if response.stopReason != .endTurn || Self.hasVisibleContent(response) {
            try record(.response(response, rewrite: rewrite), in: session)
        }
        // Once a run: every rewritten request costs the provider's prompt cache, and saying it each time would only repeat it.
        if let rewrite, !saidRewrite {
            saidRewrite = true
            events(.hookRewroteRequest(hooks: rewrite.hooks))
        }
        events(.responded(response))
        await notifyResponseAfter(response, events: events)
    }

    /// Calls `responseAfter` hooks once `response` has been recorded.
    private func notifyResponseAfter(_ response: AssembledResponse, events: (AgentEvent) -> Void) async {
        for hook in hooks {
            await HookDeadline.ask(hook, at: "response.after", clock: clock, orElse: (), timedOut: events) {
                await hook.responseAfter(response)
            }
        }
    }

    /// Whether `response` carries a tool call or any non-whitespace visible text.
    static func hasVisibleContent(_ response: AssembledResponse) -> Bool {
        response.blocks.contains { block in
            switch block {
                case .toolCall: true
                case .text(let text): !text.allSatisfy(\.isWhitespace)
                case .thinking, .redactedThinking, .unrecognized: false
            }
        }
    }

    func record(_ payload: SessionPayload, in session: SessionRecorder) throws(AgentError) {
        do { try session.append(payload) } catch { throw .session(error) }
    }
}
