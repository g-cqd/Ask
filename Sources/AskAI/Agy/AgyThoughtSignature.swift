/// How Gemini 2.5 and later (including codenamed/unnumbered Gemini families such as `gemini-helium`,
/// `gemini-pro-orchestrator*`, and `gemini-flash-worker*`) handle the thought signature of a replayed function call
/// or model text turn.
///
/// They refuse a replayed call that has none ("Function call is missing a thought_signature", HTTP 400).
/// Google documents a sentinel for a call whose signature is not available, and live probes accepted it.
///
/// Rule: every `gemini-*` model requires a thought signature *except* explicitly legacy pre-2.5 numbered releases
/// (`gemini-1.*`, `gemini-2.0*`…`gemini-2.4*`, `gemini-2-*`, `gemini-live-2*`) and legacy Gemini 1.0/1.5 unnumbered
/// aliases (`gemini-pro`, `gemini-pro-vision`, `gemini-ultra`).
///
/// Provenance normalization: Cloud Code responses sometimes report a generation number in `modelVersion` that the
/// request ID omits (observed live in `agy 1.6.1`: request `model: "gemini-helium-low"` receives
/// `modelVersion: "gemini-4-helium"`). ``canonicalFamily(of:)`` strips the effort suffix, optional `-tiered`, and
/// optional generation number (`gemini-4-helium` → `gemini-helium`) so genuine thought signatures round-trip
/// across request/response turns instead of falling back to the sentinel.
enum AgyThoughtSignature {
    /// Stands in for a signature that is not available. Never sent over a real one.
    static let sentinel = "skip_thought_signature_validator"

    /// Whether `model` requires a thought signature on replayed function calls.
    static func requiresSignature(model: String) -> Bool {
        let lower = model.lowercased()
        guard lower.hasPrefix("gemini-") else { return false }
        let rest = lower.dropFirst("gemini-".count)
        guard !rest.isEmpty else { return false }
        if let version = geminiVersion(lower) {
            return version.major > 2 || (version.major == 2 && (version.minor ?? 0) >= 5)
        }
        if rest == "live-" { return false }
        if let first = rest.first, first.isASCII, first.isNumber { return false }
        let firstToken = rest.prefix { $0 != "-" }
        guard firstToken.count >= 2, firstToken.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        if lower == "gemini-pro" || lower == "gemini-pro-vision" || lower == "gemini-ultra" { return false }
        return true
    }

    /// Normalizes a Gemini request or `modelVersion` ID to a stable family key for signature provenance:
    /// strips trailing effort suffix (`-low`/`-medium`/`-high`/`-xhigh`/`-max`/`-minimal`), strips `-tiered`,
    /// and maps `gemini-<major>-<codename>` (e.g. `gemini-4-helium`) to `gemini-<codename>` when `<codename>` is a
    /// named element/codename (not a standard tier token like `flash`/`pro`/`lite`/`ultra`/`live`).
    static func canonicalFamily(of model: String) -> String {
        var base = AgyRequestEncoder.familyBase(of: model).lowercased()
        if base.hasSuffix("-tiered"), base.count > "-tiered".count {
            base = String(base.dropLast("-tiered".count))
        }
        guard base.hasPrefix("gemini-") else { return base }
        let parts = base.split(separator: "-")
        // e.g. ["gemini", "4", "helium"] -> "gemini-helium", matching request "gemini-helium-low"
        if parts.count >= 3,
            parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
            parts[2].allSatisfy({ $0.isASCII && $0.isLetter }),
            !["flash", "pro", "lite", "ultra", "live", "nano", "exp", "preview"].contains(String(parts[2]))
        {
            return "gemini-" + parts.dropFirst(2).joined(separator: "-")
        }
        return base
    }

    /// The provenance scheme a call signature issued by `model` is stored under, normalized via ``canonicalFamily(of:)``
    /// so `modelVersion: "gemini-4-helium"` matches a request for `"gemini-helium-low"` and `"gemini-4-neon"` matches
    /// `"gemini-4-neon-high"`.
    static func scheme(model: String) -> String {
        AgyStreamDecoder.schemePrefix + canonicalFamily(of: model)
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
        let minorDigits = rest.dropFirst().prefix { $0.isASCII && $0.isNumber }
        guard let minor = Int(minorDigits) else { return nil }
        return (major, minor)
    }
}
