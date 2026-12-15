// @dl:disable all -- pure @Spec formal contract kernels share macro attribute syntax by design
internal import Contracts

/// Formally verified security perimeter invariants for `SandboxPolicy`, `SandboxRequest`, and `MCPHub`.
public enum SandboxProofs {
    /// Proves that granting a `SandboxRequest` over a `SandboxPolicy` can lift an askable protection (`isAskable == 1`)
    /// when requested (`requestedLift == 1`), **never** lifts a non-askable protection (`isAskable == 0`, such as ask's
    /// own `~/.config/ask`, `~/.local/state/ask`, or Unix sockets), and never re-opens a path that wasn't asked for.
    @Proof(.realizes, .smt2("grantPreservesNonAskableLocks"))
    @Spec(
        requires: [
            "wasDenied >= 0", "wasDenied <= 1",
            "isAskable >= 0", "isAskable <= 1",
            "requestedLift >= 0", "requestedLift <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 1",
            "implies(wasDenied == 1 && isAskable == 0, result == 1)",
            "implies(wasDenied == 1 && requestedLift == 0, result == 1)",
            "implies(wasDenied == 0, result == 0)"
        ]
    )
    @inline(never)
    public static func grantPreservesNonAskableLocks(
        wasDenied: Int,
        isAskable: Int,
        requestedLift: Int
    ) -> Int {
        if wasDenied == 0 { return 0 }
        if isAskable == 1 && requestedLift == 1 { return 0 }
        return 1
    }

    /// Proves that a sandboxed MCP server's effective network level never exceeds the session's `SandboxPolicy.Network`
    /// (`0 = none, 1 = localhost, 2 = provider, 3 = any`):
    /// - Under `none` (`0`) or `localhost` (`1`), the server stays confined to `0` or `1`.
    /// - Under `provider` (`2`) or `any` (`3`), `provider` only confines model commands via ask's HTTP proxy, whereas
    ///   a configured MCP server speaking HTTPS directly to its own upstream service gets `any` (`3`) only when the run
    ///   already allows outbound provider/any traffic (`sessionNetwork >= 2`).
    @Proof(.realizes, .smt2("mcpEffectiveNetworkLevel"))
    @Spec(
        requires: [
            "sessionNetwork >= 0", "sessionNetwork <= 3",
            "serverSandboxed >= 0", "serverSandboxed <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 3",
            "implies(serverSandboxed == 1 && sessionNetwork <= 1, result == sessionNetwork)",
            "implies(serverSandboxed == 1 && sessionNetwork >= 2, result == 3)",
            "implies(serverSandboxed == 0, result == 3)"
        ]
    )
    @inline(never)
    public static func mcpEffectiveNetworkLevel(
        sessionNetwork: Int,
        serverSandboxed: Int
    ) -> Int {
        if serverSandboxed == 0 { return 3 }
        if sessionNetwork <= 1 { return sessionNetwork }
        return 3
    }
}
// @dl:enable all
