public import AskAI
public import AskAgentCore
internal import BasaltEngine
internal import Foundation

/// In-process local GGUF / MLX ``ModelProvider`` backed by ``BasaltModelHost`` (zero HTTP server, zero network,
/// zero API key). Supports streaming text, reasoning blocks, tool calling, and optional JSON Schema constraints.
public struct BasaltProvider: ModelProvider {
    private let section: BasaltSection
    private let host: BasaltModelHost
    private let jsonSchema: String?
    private let allowDiskPrefixCache: Bool

    public init(
        section: BasaltSection,
        host: BasaltModelHost = .shared,
        jsonSchema: String? = nil,
        allowDiskPrefixCache: Bool = true
    ) {
        self.section = section
        self.host = host
        self.jsonSchema = jsonSchema
        self.allowDiskPrefixCache = allowDiskPrefixCache
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let section = section
        let host = host
        let jsonSchema = jsonSchema
        let allowDiskPrefixCache = allowDiskPrefixCache
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (modelID, session, profile) = try await host.session(
                        for: request.model,
                        section: section,
                        allowDiskPrefixCache: allowDiskPrefixCache
                    ) { status in
                        continuation.yield(.notice("basalt: \(status)"))
                    }
                    let genRequest = BasaltRequestBridge.makeGenerationRequest(
                        from: request,
                        profile: profile,
                        jsonSchema: jsonSchema
                    )
                    let tier = session.metalCapabilitiesSummary ?? session.metalHardwareTierName ?? "cpu"
                    let accel = BasaltModelHost.acceleratorMode(section.accelerator)
                    let aneNote = BasaltEngineSession.coreMLSummary(for: accel).map { " + \($0)" } ?? ""
                    continuation.yield(.notice("basalt: prefilling on \(tier)\(aneNote) (\(modelID))…"))
                    var state = StreamEmitter(model: modelID)
                    for try await event in session.streamGenerate(genRequest) {
                        state.emit(event, yield: { continuation.yield($0) })
                    }
                    state.finish(yield: { continuation.yield($0) })
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct StreamEmitter {
        let model: String
        var started = false
        var blockIndex = -1
        var openKind: OpenKind?
        var usage = TokenUsage()
        var stopReason: StopReason = .endTurn

        enum OpenKind { case thinking, text }

        mutating func emit(_ event: BasaltEngineSession.StreamEvent, yield: (ModelEvent) -> Void) {
            if !started {
                started = true
                yield(
                    .messageStarted(id: "basalt-\(UUID().uuidString.lowercased())", model: model, usage: TokenUsage())
                )
            }
            if !event.reasoning.isEmpty {
                if openKind != .thinking {
                    closeOpen(yield: yield)
                    blockIndex += 1
                    openKind = .thinking
                    yield(.blockStarted(index: blockIndex, .thinking))
                }
                yield(.thinkingDelta(index: blockIndex, event.reasoning))
            }
            if !event.piece.isEmpty {
                if openKind != .text {
                    closeOpen(yield: yield)
                    blockIndex += 1
                    openKind = .text
                    yield(.blockStarted(index: blockIndex, .text))
                }
                yield(.textDelta(index: blockIndex, event.piece))
            }
            if event.isDone {
                closeOpen(yield: yield)
                for call in event.toolCalls {
                    blockIndex += 1
                    let id = call.id.isEmpty ? "call_\(blockIndex)" : call.id
                    yield(.blockStarted(index: blockIndex, .toolUse(id: id, name: call.function.name)))
                    yield(.toolInputDelta(index: blockIndex, call.function.arguments))
                    yield(.blockStopped(index: blockIndex))
                }
                let uncachedPrompt = max(0, event.promptTokens - event.cachedPromptTokens)
                usage = TokenUsage(
                    input: uncachedPrompt,
                    output: event.completionTokens,
                    cacheRead: event.cachedPromptTokens,
                    cacheCreation: 0
                )
                stopReason = BasaltRequestBridge.mapFinishReason(
                    event.finishReason,
                    hasToolCalls: !event.toolCalls.isEmpty
                )
            }
        }

        mutating func finish(yield: (ModelEvent) -> Void) {
            closeOpen(yield: yield)
            if started {
                yield(.messageDelta(stopReason: stopReason, usage: usage))
                yield(.messageStopped)
            }
        }

        private mutating func closeOpen(yield: (ModelEvent) -> Void) {
            guard openKind != nil else { return }
            yield(.blockStopped(index: blockIndex))
            openKind = nil
        }
    }
}
