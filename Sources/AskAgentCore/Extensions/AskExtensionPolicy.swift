// @dl:disable near-clone -- formal @Proof/@Spec contract preconditions share uniform boolean-bound shape
internal import Contracts

/// Formally verified decision core for Ask's out-of-process extension host (`ProcessExtensionHook` &
/// `AskExtensionStore`), verified by `fcheck` (zero-Z3 SMT2 + Lean 4 `AskSpec`).
public enum AskExtensionPolicy {
    /// Returns `1` iff an Ask extension binary is admitted to execute:
    /// enabled (`enabled == 1`), SHA-256 matches its pinned grant (`hashMatches == 1`), and circuit breaker is not
    /// tripped (`crashesInWindow < maxCrashes`).
    @Proof(.realizes, .smt2("admitsExecution"))
    @Spec(
        requires: [
            "enabled >= 0", "enabled <= 1",
            "hashMatches >= 0", "hashMatches <= 1",
            "crashesInWindow >= 0", "maxCrashes >= 1", "maxCrashes <= 100"
        ],
        ensures: [
            "result >= 0", "result <= 1",
            "implies(enabled == 0, result == 0)",
            "implies(hashMatches == 0, result == 0)",
            "implies(crashesInWindow >= maxCrashes, result == 0)"
        ]
    )
    @inline(never)
    public static func admitsExecution(
        enabled: Int,
        hashMatches: Int,
        crashesInWindow: Int,
        maxCrashes: Int
    ) -> Int {
        (enabled == 1 && hashMatches == 1 && crashesInWindow < maxCrashes) ? 1 : 0
    }

    /// Returns `1` iff a mutating or blocking decision returned by an extension is authorized:
    /// baseline (`isBaseline == 1`) OR (declared in manifest AND granted by the user).
    @Proof(.realizes, .smt2("authorizesDecision"))
    @Spec(
        requires: [
            "isBaseline >= 0", "isBaseline <= 1",
            "declaredInManifest >= 0", "declaredInManifest <= 1",
            "grantedByUser >= 0", "grantedByUser <= 1"
        ],
        ensures: [
            "result >= 0", "result <= 1",
            "implies(isBaseline == 1, result == 1)",
            "implies(isBaseline == 0 && declaredInManifest == 0, result == 0)",
            "implies(isBaseline == 0 && grantedByUser == 0, result == 0)"
        ]
    )
    @inline(never)
    public static func authorizesDecision(
        isBaseline: Int,
        declaredInManifest: Int,
        grantedByUser: Int
    ) -> Int {
        if isBaseline == 1 { return 1 }
        return (declaredInManifest == 1 && grantedByUser == 1) ? 1 : 0
    }

    /// Clamps an extension's declared hook timeout (ms) into `[100, maxMs]`.
    @Proof(.realizes, .smt2("clampedTimeoutMs"))
    @Spec(
        requires: [
            "requestedMs >= -1000000", "requestedMs <= 1000000",
            "maxMs >= 100", "maxMs <= 60000"
        ],
        ensures: [
            "result >= 100", "result <= maxMs",
            "implies(requestedMs < 100, result == 100)",
            "implies(requestedMs > maxMs, result == maxMs)",
            "implies(requestedMs >= 100 && requestedMs <= maxMs, result == requestedMs)"
        ]
    )
    @inline(never)
    public static func clampedTimeoutMs(requestedMs: Int, maxMs: Int) -> Int {
        if requestedMs < 100 { return 100 }
        if requestedMs > maxMs { return maxMs }
        return requestedMs
    }
}
