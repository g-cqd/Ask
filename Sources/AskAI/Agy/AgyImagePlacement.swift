/// Where a tool result's pictures go on the Antigravity wire, and which of its models take them (roadmap 0084).
enum AgyImagePlacement {
    /// Whether this model takes pictures inside the function response (`functionResponse.parts`): Gemini 3 and later
    /// (including Gemini 4, codenamed releases such as `gemini-helium`, and orchestrators/workers); earlier numbered
    /// Gemini 1/2 models and Claude get `inlineData` parts after the responses.
    static func nests(model: String) -> Bool {
        let lower = model.lowercased()
        if let version = AgyThoughtSignature.geminiVersion(lower) { return version.major >= 3 }
        return AgyThoughtSignature.requiresSignature(model: lower)
    }

    /// Whether the model takes images, from its name: Gemini and Claude do, GPT-OSS does not, anything else is unknown.
    static func accepts(model: String) -> Bool? {
        if model.hasPrefix("gemini-") || model.hasPrefix("claude-") { return true }
        if model.hasPrefix("gpt-oss") { return false }
        return nil
    }
}
