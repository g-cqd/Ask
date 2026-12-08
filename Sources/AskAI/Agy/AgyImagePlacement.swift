/// Where a tool result's pictures go on the Antigravity wire, and which of its models take them (roadmap 0084).
enum AgyImagePlacement {
    /// Whether this model takes pictures inside the function response (`functionResponse.parts`): Gemini 3 and later
    /// (including Gemini 4 and its orchestrators); earlier models and Claude get `inlineData` parts after the responses.
    static func nests(model: String) -> Bool {
        let lower = model.lowercased()
        if lower.hasPrefix("gemini-pro-orchestrator") || lower.hasPrefix("gemini-flash-worker") { return true }
        guard let version = AgyThoughtSignature.geminiVersion(lower) else { return false }
        return version.major >= 3
    }

    /// Whether the model takes images, from its name: Gemini and Claude do, GPT-OSS does not, anything else is unknown.
    static func accepts(model: String) -> Bool? {
        if model.hasPrefix("gemini-") || model.hasPrefix("claude-") { return true }
        if model.hasPrefix("gpt-oss") { return false }
        return nil
    }
}
