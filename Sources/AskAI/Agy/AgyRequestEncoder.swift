internal import AemiJSON

/// Encodes a ``ModelRequest`` as a Cloud Code streaming request: the `v1internal` envelope around a Gemini `generateContent` body.
///
/// Matches the wire format observed from `agy 1.5.26`:
/// - envelope `userAgent` is `"antigravity"`, `requestType` is `"agent"`, and `userPromptId` is omitted;
/// - `systemInstruction` carries `role: "user"` and ask's instructions as one text part;
/// - tool declarations use Gemini `parameters` schemas (``AgyToolSchema``) with no `toolConfig`;
/// - `generationConfig.thinkingConfig` carries `includeThoughts: true` and `thinkingLevel` (`MINIMAL`/`LOW`/`MEDIUM`/`HIGH`)
///   when known from the effort or model variant suffix;
/// - Gemini 2.5+ and orchestrator calls replay their genuine `thoughtSignature` (or the documented sentinel when unavailable).
public enum AgyRequestEncoder {
    /// Short application identifier sent in the JSON envelope's `userAgent` field (`agy 1.5.26`).
    static let envelopeUserAgent = "antigravity"

    /// Encodes `request` for a conversation `turn`.
    public static func encode(
        _ request: ModelRequest,
        project: String,
        turn: AgyConversation.Turn
    ) throws(ThinkingError) -> [UInt8] {
        try encodeBody(request, project: project, requestID: turn.requestID, turn: turn)
    }

    /// Encodes `request` with an explicit `requestID` and no conversation metadata (for isolated encoder tests).
    public static func encode(
        _ request: ModelRequest,
        project: String,
        requestID: String
    ) throws(ThinkingError) -> [UInt8] {
        try encodeBody(request, project: project, requestID: requestID, turn: nil)
    }

    private static func encodeBody(
        _ request: ModelRequest,
        project: String,
        requestID: String,
        turn: AgyConversation.Turn?
    ) throws(ThinkingError) -> [UInt8] {
        let model: String
        let effort: ThinkingLevel?
        switch request.thinking {
            case nil:
                model = request.model
                effort = Self.effortSuffix(of: request.model)
            case .effort(let level):
                model = "\(Self.familyBase(of: request.model))-\(level.rawValue)"
                effort = level
            case .disabled, .betweenTools, .budget, .adaptive:
                throw .unsupportedProtocol("Antigravity")
        }
        let targetModel = model
        let contents = Content.all(in: request, targetModel: targetModel)
        var writer = JSONStreamWriter(capacity: 4_096)
        writer.object { writer in
            writer.field("project", project)
            writer.field("requestId", requestID)
            writer.field("model", model)
            writer.field("userAgent", Self.envelopeUserAgent)
            writer.field("requestType", "agent")
            writer.key("request")
            writer.object { writer in
                writer.key("contents")
                writer.array { writer in for content in contents { content.write(into: &writer) } }
                if !request.systemPrompt.isEmpty {
                    writer.key("systemInstruction")
                    writer.object { writer in
                        writer.field("role", "user")
                        writer.key("parts")
                        writer.array { $0.object { $0.field("text", request.systemPrompt.joined(separator: "\n\n")) } }
                    }
                }
                if !request.tools.isEmpty { writeTools(request.tools, into: &writer) }
                writer.key("generationConfig")
                writer.object { writer in
                    writer.field("maxOutputTokens", request.maxTokens)
                    writer.key("thinkingConfig")
                    writer.object { config in
                        config.field("includeThoughts", true)
                        if let wireLevel = effort.flatMap(Self.wireThinkingLevel) {
                            config.field("thinkingLevel", wireLevel)
                        }
                    }
                }
                if let turn {
                    writer.field("sessionId", turn.sessionID)
                    writeLabels(turn, into: &writer)
                }
            }
        }
        return writer.finish()
    }

    /// Strips a trailing effort suffix (`-low`, `-medium`, `-high`, `-xhigh`, `-max`, `-minimal`) when present.
    public static func familyBase(of model: String) -> String {
        for level in ThinkingLevel.allCases where level.isEffort {
            let suffix = "-\(level.rawValue)"
            if model.hasSuffix(suffix), model.count > suffix.count {
                return String(model.dropLast(suffix.count))
            }
        }
        return model
    }

    private static func effortSuffix(of model: String) -> ThinkingLevel? {
        for level in ThinkingLevel.allCases where level.isEffort {
            let suffix = "-\(level.rawValue)"
            if model.hasSuffix(suffix), model.count > suffix.count { return level }
        }
        return nil
    }

    /// Only the four enum names observed in `agy 1.5.26` configs and traces (`xhigh` / `max` are carried by the variant id alone).
    private static func wireThinkingLevel(_ level: ThinkingLevel) -> String? {
        switch level {
            case .minimal: "MINIMAL"
            case .low: "LOW"
            case .medium: "MEDIUM"
            case .high: "HIGH"
            case .xhigh, .max, .off, .providerDefault: nil
        }
    }

    private static func writeTools(_ tools: [ToolDefinition], into writer: inout JSONStreamWriter) {
        writer.key("tools")
        writer.array { writer in
            writer.object { writer in
                writer.key("functionDeclarations")
                writer.array { writer in
                    for tool in tools {
                        writer.object { writer in
                            writer.field("name", tool.name)
                            writer.field("description", tool.description)
                            writer.key("parameters")
                            AgyToolSchema.write(tool.inputSchema, into: &writer)
                        }
                    }
                }
            }
        }
    }

    private static func writeLabels(_ turn: AgyConversation.Turn, into writer: inout JSONStreamWriter) {
        writer.key("labels")
        writer.object { labels in
            labels.field("cascade_id", turn.cascadeID)
            labels.field("last_step_index", String(turn.stepIndex))
            if let modelEnum = turn.modelEnum { labels.field("model_enum", modelEnum) }
            labels.field("request_id", turn.labelRequestID)
            labels.field("root_cascade_id", turn.cascadeID)
            labels.field("trajectory_id", turn.trajectoryID)
            labels.field("trajectory_source", "CORTEX_TRAJECTORY_SOURCE_CLI")
            labels.field("used_claude", turn.usedClaude ? "true" : "false")
            labels.field("used_claude_conservative", turn.usedClaude ? "true" : "false")
            labels.field("used_non_gemini_model", turn.usedNonGemini ? "true" : "false")
        }
    }
}
