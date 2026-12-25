internal import AskAI

/// The agent loop: request, stream, record, run tools, record their results, repeat.
///
/// Everything the model or a tool produces is recorded as soon as it is complete, so an interrupted run
/// resumes from exactly what happened. A response cut off mid-stream is not recorded as if it were complete.
public struct AgentLoop: Sendable {
    // The model, tools and settings are `var` so that a running turn can take a newer loop's (``LoopHandover``, roadmap 0113).
    var provider: any ModelProvider
    var tools: ToolRegistry
    var settings: AgentSettings
    var context: ToolContext
    var retry: RetryPolicy
    let clock: any Clock<Duration>
    /// Where a change made during a turn is offered to it; nil for a loop that keeps its settings.
    var handover: LoopHandover?
    /// Optional dedicated provider + model handed compaction summaries (e.g., an in-process Basalt local model).
    var compactionProvider: (provider: any ModelProvider, model: String)?
    /// The system's route to the network, checked when a request fails (roadmap 0141); nil never waits.
    let network: (any NetworkPath)?
    /// The longest a request waits for the network to come back.
    let networkWait: Duration
    /// Optional hook to recycle pooled transport connections before retrying after a drop or network recovery.
    let onConnectionReset: (@Sendable () -> Void)?
    var hooks: [any AgentHook]
    var learnedWindow = LearnedWindow()
    /// How many times hooks continued this run (roadmap 0192).
    var hookContinues = 0
    /// Whether this run said that hooks rewrote its requests (roadmap 0192): once a run.
    var saidRewrite = false
    /// How many session entries there were at the run's start or its last stop, so a stop can tell what came after (roadmap 0192).
    var stopMark = 0
    /// Answers in a row that lost their connection part way (roadmap 0141).
    let drops = DropCount()
    /// Repairs already reported, so an old session's damage is said once and not before every request.
    let reportedRepairs = ReportedRepairs()
    /// Deduplicates unchanged file reads while their outputs remain live in the active context window.
    let readCache = ReadCache()

    /// What the loop sends, as a recorded user message, after a response stopped at the output-token limit.
    public static let continuationPrompt =
        "[ask] Your previous response was cut off at the output token limit. Continue from where you stopped. "
        + "If you were writing a tool call, it was dropped: issue it again, in smaller steps if it was large."

    /// What the loop sends, as a recorded user message, after the connection dropped part way through a response (roadmap 0141); the
    /// part that arrived is recorded before it.
    ///
    /// Worded as a request to go on, not an order to resume output verbatim: Claude Opus 5.5 answered every request after the earlier
    /// wording (``earlierReconnectionPrompts``) with `stop_reason: refusal` and no output, while this one is answered (diary 2026-11-18).
    public static let reconnectionPrompt =
        "[ask] The connection dropped while you were answering, so your answer above is incomplete. Please go on from where it "
        + "ends. A tool call you had started was not received; make it again."

    /// The stop reason of a response cut by a dropped connection, as the session keeps it.
    static let droppedStopReason = StopReason.other("ask_connection_lost")

    /// What the loop sends, as a recorded user message, after a response stopped because the context window
    /// was full. The conversation is compacted before it is sent.
    public static let contextFullPrompt =
        "[ask] The context window filled up and the conversation was compacted. Continue from where you stopped."

    /// A loop over `provider` and `tools`, retrying transient failures per `retry` and waiting on `clock`.
    public init(
        provider: any ModelProvider,
        tools: ToolRegistry,
        settings: AgentSettings,
        context: ToolContext,
        retry: RetryPolicy = .standard,
        clock: any Clock<Duration> = ContinuousClock(),
        hooks: [any AgentHook] = [],
        network: (any NetworkPath)? = nil,
        // @dl:accept -- three types' defaulted inputs and their assignments (the loop's, its settings', a tool's context): no shared contract
        networkWait: Duration = .seconds(300),
        // @dl:accept -- the same initializer tails, matched against AgentSettings' and ToolContext's
        handover: LoopHandover? = nil,
        compactionProvider: (provider: any ModelProvider, model: String)? = nil,
        onConnectionReset: (@Sendable () -> Void)? = nil
    ) {
        self.handover = handover
        self.compactionProvider = compactionProvider
        self.network = network
        self.networkWait = networkWait
        self.onConnectionReset = onConnectionReset
        self.hooks = hooks
        self.provider = provider
        self.tools = tools
        self.settings = settings
        self.context = context.withReadCache(readCache)
        self.retry = retry
        self.clock = clock
    }

    /// What a tool output clipped to fit the window says in place of its middle.
    static let clipNote = "omitted to fit the context window; read again with an offset and limit for the rest"

    /// Whether generation stopped because the context window filled, not because the reply reached its limit.
    ///
    /// Anthropic says so in its stop reason. llama.cpp says `length` for both, so a reply stopped for length having
    /// written less than it was allowed is taken as a full window: asking it to continue would only fill it again
    /// (diary 14, six continuations in a row on an 8k server). A provider that reports no output count is trusted.
    static func filledTheWindow(_ response: AssembledResponse, allowedOutput: Int) -> Bool {
        switch response.stopReason {
            case .contextWindowExceeded: true
            case .maxTokens: (response.usage.output ?? allowedOutput) < allowedOutput
            default: false
        }
    }

    /// `run`'s body, on a copy that takes what is offered to it before each request.
    mutating func drive(
        _ prompt: String,
        images: [ImagePart],
        in session: SessionRecorder,
        input: PromptQueue?,
        events: (AgentEvent) -> Void
    ) async throws(AgentError) {
        try await recordFirst(prompt, images: images, in: session, events: events)
        var watch = WindowWatch()
        var turn = 0
        while turn < settings.maximumTurns {
            takeOffered()
            if compactionDue(session, contextFull: watch.contextFull) {
                try await compact(session, contextFull: watch.contextFull, events: events)
            }
            let allowedOutput = budget.maximumTokens
            let answered: (response: AssembledResponse, rewrite: RequestRewrite?)
            do {
                // nil: a change was offered while a retry waited; the request goes again, to the new loop, without counting.
                guard let reply = try await respond(to: session.tree, events: events) else { continue }
                answered = reply
            } catch .contextOverflow(let reason) {
                // Refused for its length: compact and send the shorter conversation, once.
                try watch.overflowed(reason)
                try await compact(session, contextFull: true, events: events)
                turn += 1
                continue
            }
            watch.responded()
            let response = answered.response
            try await recordResponse(response, rewrite: answered.rewrite, in: session, events: events)
            let filled = Self.filledTheWindow(response, allowedOutput: allowedOutput)
            // What the reply held when the window filled is the window: size every later request to it.
            if filled { learnedWindow.learn(Self.contextTokens(of: response)) }
            try watch.observe(filled: filled)
            let calls = Self.toolCalls(in: response)
            let continuing: Bool
            if calls.isEmpty {
                continuing = try continuesWithoutCalls(response, filled: filled, in: session, events: events)
            } else {
                try await runTurn(calls, in: session, events: events)
                continuing = true
            }
            guard !Task.isCancelled else { throw .cancelled }
            turn += 1
            if try await acceptInput(
                input,
                finished: !continuing,
                atLimit: turn == settings.maximumTurns,
                in: session,
                events: events
            ) {
                continue
            }
            if !continuing {
                if try await continuesByHook(
                    response,
                    atLimit: turn == settings.maximumTurns,
                    in: session,
                    events: events
                ) {
                    continue
                }
                events(.finished(response.stopReason))
                return
            }
        }
        throw .turnLimit(settings.maximumTurns)
    }

    /// The tool calls a response makes, in order.
    static func toolCalls(in response: AssembledResponse) -> [ToolInvocation] {
        response.blocks.compactMap { block in
            guard case .toolCall(let id, let name, let input) = block else { return nil }
            return ToolInvocation(id: id, name: name, input: input)
        }
    }
}
