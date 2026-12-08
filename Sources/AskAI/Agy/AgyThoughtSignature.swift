/// How Gemini 2.5 and later handle the thought signature of a replayed function call or model text turn.
///
/// They refuse a replayed call that has none ("Function call is missing a thought_signature", HTTP 400, observed live on Gemini 3
/// and `gemini-2.5-*`). Google documents a sentinel for a call whose signature is not available, and the live probes accepted it.
enum AgyThoughtSignature {
    /// Stands in for a signature that is not available. Never sent over a real one.
    static let sentinel = "skip_thought_signature_validator"

    /// Whether `model` is a Gemini of version 2.5 or later (including Gemini 4 orchestrator/worker ids), ignoring case.
    static func requiresSignature(model: String) -> Bool {
        let lower = model.lowercased()
        if lower.hasPrefix("gemini-pro-orchestrator") || lower.hasPrefix("gemini-flash-worker") { return true }
        guard let version = geminiVersion(lower) else { return false }
        return version.major > 2 || (version.major == 2 && (version.minor ?? 0) >= 5)
    }

    /// The provenance scheme a call signature issued by `model` is stored under, normalized to its effort-free family id so
    /// `modelVersion: "gemini-4-neon"` matches a request for `"gemini-4-neon-high"`.
    static func scheme(model: String) -> String {
        AgyStreamDecoder.schemePrefix + AgyRequestEncoder.familyBase(of: model)
    }

    /// The provenance scheme a text-turn signature issued by `model` is stored under.
    static func textScheme(model: String) -> String { scheme(model: model) + "/text" }

    /// Major (and optional minor) version parsed from `gemini-[live-]<major>[.<minor>]`.
    static func geminiVersion(_ lowercased: String) -> (major: Int, minor: Int?)? {
        var name = Substring(lowercased)
        guard name.hasPrefix("gemini-") else { return nil }
        name = name.dropFirst("gemini-".count)
        if name.hasPrefix("live-") { name = name.dropFirst("live-".count) }
        let digits = name.prefix { $0.isASCII && $0.isNumber }
        guard let major = Int(digits) else { return nil }
        let rest = name.dropFirst(digits.count)
        guard rest.hasPrefix(".") else { return (major, nil) }
        let minor = Int(rest.dropFirst().prefix { $0.isASCII && $0.isNumber })
        return (major, minor)
    }
}
