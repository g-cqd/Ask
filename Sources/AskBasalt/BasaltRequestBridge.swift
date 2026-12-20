internal import AemiJSON
internal import AskAI
internal import BasaltEngine
internal import Foundation

/// Pure translation between Ask's ``ModelRequest`` / ``ModelEvent`` and Basalt's ``BasaltEngineSession``
/// request & stream event types (zero Metal/weight dependency; fully unit-testable offline).
enum BasaltRequestBridge {
    /// Builds a ``BasaltEngineSession/GenerationRequest`` from `request`, applying an optional profile (`:fast`,
    /// `:thinking`, `:concise`) and optional JSON Schema constraint (e.g. for local `/goal` judging).
    static func makeGenerationRequest(
        from request: ModelRequest,
        profile: BasaltModelRegistry.Profile? = nil,
        jsonSchema: String? = nil
    ) -> BasaltEngineSession.GenerationRequest {
        var turns: [BasaltEngineSession.Turn] = []
        var systemParts = request.systemPrompt
        if let prefix = profile?.systemPrefix, !prefix.isEmpty {
            systemParts.insert(prefix, at: 0)
        }
        if !systemParts.isEmpty {
            turns.append(.init(role: "system", content: systemParts.joined(separator: "\n\n")))
        }
        let toolNames = collectToolNames(in: request.messages)
        for message in request.messages {
            turns.append(contentsOf: convert(message, toolNames: toolNames))
        }
        let tools = request.tools.map(convertTool)
        let (thinkingMode, thinkingBudget) = mapThinking(request.thinking, profile: profile)
        let maxTokens = min(request.maxTokens, profile?.defaultMaxTokens ?? request.maxTokens)
        return BasaltEngineSession.GenerationRequest(
            turns: turns,
            maxTokens: max(1, maxTokens),
            temperature: profile?.defaultTemperature ?? 0.0,
            jsonSchema: jsonSchema,
            tools: tools,
            toolChoice: tools.isEmpty ? .none : .auto,
            thinking: thinkingMode,
            thinkingBudget: thinkingBudget
        )
    }

    static func mapFinishReason(_ reason: String?, hasToolCalls: Bool) -> StopReason {
        if hasToolCalls { return .toolUse }
        switch reason {
            case "length": return .maxTokens
            case "tool_calls": return .toolUse
            default: return .endTurn
        }
    }

    private static func mapThinking(
        _ control: ThinkingControl?,
        profile: BasaltModelRegistry.Profile?
    ) -> (BasaltEngineSession.ThinkingMode, Int?) {
        if let control {
            switch control {
                case .disabled: return (.disabled, nil)
                case .budget(let tokens, _): return (.enabled, max(0, tokens))
                case .adaptive, .effort, .betweenTools: return (.enabled, nil)
            }
        }
        if let profileThinking = profile?.thinking { return (profileThinking, nil) }
        return (.automatic, nil)
    }

    private static func collectToolNames(in messages: [ModelMessage]) -> [String: String] {
        var names: [String: String] = [:]
        for message in messages where message.role == .assistant {
            for case .toolCall(let id, let name, _) in message.blocks { names[id] = name }
        }
        return names
    }

    private static func convert(_ message: ModelMessage, toolNames: [String: String]) -> [BasaltEngineSession.Turn] {
        if message.role == .assistant {
            var texts: [String] = []
            var thoughts: [String] = []
            var calls: [ToolCallWire] = []
            for block in message.blocks {
                switch block {
                    case .text(let s): texts.append(s)
                    case .thinking(let t, _): thoughts.append(t)
                    case .toolCall(let id, let name, let input):
                        let args = String(decoding: input.bytes, as: UTF8.self)
                        calls.append(ToolCallWire(id: id, function: ToolFunctionWire(name: name, arguments: args)))
                    case .toolResult, .redactedThinking, .image: break
                }
            }
            guard !texts.isEmpty || !thoughts.isEmpty || !calls.isEmpty else { return [] }
            return [
                BasaltEngineSession.Turn(
                    role: "assistant",
                    content: texts.joined(separator: "\n"),
                    reasoning: thoughts.isEmpty ? nil : thoughts.joined(separator: "\n"),
                    toolCalls: calls
                )
            ]
        }

        // User message: tool results become individual `tool` turns; remaining text becomes a `user` turn.
        var out: [BasaltEngineSession.Turn] = []
        var userTexts: [String] = []
        for block in message.blocks {
            switch block {
                case .text(let s): userTexts.append(s)
                case .toolResult(let id, let content, let isError, _):
                    let body = isError ? "[error] \(content)" : content
                    out.append(
                        BasaltEngineSession.Turn(
                            role: "tool",
                            content: body,
                            toolCallID: id,
                            name: toolNames[id]
                        )
                    )
                case .thinking, .redactedThinking, .toolCall, .image: break
            }
        }
        if !userTexts.isEmpty {
            out.append(BasaltEngineSession.Turn(role: "user", content: userTexts.joined(separator: "\n")))
        }
        return out
    }

    private static func convertTool(_ tool: ToolDefinition) -> ToolDefinitionWire {
        let params = try? Foundation.JSONDecoder().decode(RawJSONValue.self, from: Data(tool.inputSchema.bytes))
        return ToolDefinitionWire(
            function: ToolDefinitionWire.FunctionSpec(
                name: tool.name,
                description: tool.description,
                parameters: params
            )
        )
    }
}
