/// Compatibility knobs for OpenAI-compatible chat-completions endpoints (mirrors Pi's `compat` block).
///
/// Allows a single `openai-completions` adapter to talk cleanly to vLLM, SGLang, Ollama, LM Studio,
/// DeepSeek, Qwen, xAI, Groq, OpenRouter, and corporate gateways without per-vendor code forks.
public struct OpenAICompat: Codable, Sendable, Equatable {
    /// Field name used for the output token cap (`max_tokens` vs `max_completion_tokens`).
    public var maxTokensField: String?
    /// Whether to include `"stream_options": {"include_usage": true}` (defaults to `true`).
    public var supportsUsageInStreaming: Bool?
    /// Whether system prompts use `"developer"` role instead of `"system"` (defaults to `false`).
    public var supportsDeveloperRole: Bool?
    /// Whether to send `"store": false` when supported (nil = omit).
    public var supportsStore: Bool?

    public static let `default` = OpenAICompat()

    public init(
        maxTokensField: String? = nil,
        supportsUsageInStreaming: Bool? = nil,
        supportsDeveloperRole: Bool? = nil,
        supportsStore: Bool? = nil
    ) {
        self.maxTokensField = maxTokensField
        self.supportsUsageInStreaming = supportsUsageInStreaming
        self.supportsDeveloperRole = supportsDeveloperRole
        self.supportsStore = supportsStore
    }

    var effectiveMaxTokensField: String {
        maxTokensField == "max_completion_tokens" ? "max_completion_tokens" : "max_tokens"
    }

    var includeUsageInStreaming: Bool { supportsUsageInStreaming ?? true }
    var systemRole: String { supportsDeveloperRole == true ? "developer" : "system" }
}
