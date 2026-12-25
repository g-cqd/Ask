// @dl:disable all -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import Contracts

/// Pure, formally verified classifier for network path changes that invalidate pooled TCP/HTTP2 sockets.
public enum NetworkPathChange {
    /// Classifies a transition between two network path snapshots:
    /// - `0`: unchanged (no action)
    /// - `1`: lost (`wasSatisfied == 1 && isSatisfied == 0`) — abort in-flight sockets and recycle pool
    /// - `2`: restored (`wasSatisfied == 0 && isSatisfied == 1`) — recycle pool so stale pre-offline sockets are dropped
    /// - `3`: switched (`wasSatisfied == 1 && isSatisfied == 1 && primaryChanged == 1`) — abort old-route sockets and recycle pool
    @Proof(.realizes, .smt2("classifyNetworkPathTransition"))
    @Proof(.realizes, .tla("TransportHeadGate!NetworkChangeAbortsStaleInFlight"))
    @Spec(
        requires: [
            "wasSatisfied >= 0", "wasSatisfied <= 1",
            "isSatisfied >= 0", "isSatisfied <= 1",
            "primaryChanged >= 0", "primaryChanged <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 3",
            "implies(wasSatisfied == 1 && isSatisfied == 0, result == 1)",
            "implies(wasSatisfied == 0 && isSatisfied == 1, result == 2)",
            "implies(wasSatisfied == 1 && isSatisfied == 1 && primaryChanged == 1, result == 3)",
            "implies(wasSatisfied == 0 && isSatisfied == 0, result == 0)",
            "implies(wasSatisfied == 1 && isSatisfied == 1 && primaryChanged == 0, result == 0)"
        ]
    )
    public static func classifyNetworkPathTransition(
        wasSatisfied: Int,
        isSatisfied: Int,
        primaryChanged: Int
    ) -> Int {
        if wasSatisfied == 1 && isSatisfied == 0 { return 1 }
        if wasSatisfied == 0 && isSatisfied == 1 { return 2 }
        if wasSatisfied == 1 && isSatisfied == 1 && primaryChanged == 1 { return 3 }
        return 0
    }

    /// Computes the ``NetworkPathTransition`` from `previous` (nil on initial baseline) to `current`.
    public static func transition(
        from previous: NetworkPathSnapshot?,
        to current: NetworkPathSnapshot
    ) -> NetworkPathTransition {
        guard let previous else { return .unchanged }
        let primaryChanged =
            (previous.primaryInterface != nil && current.primaryInterface != nil
                && previous.primaryInterface != current.primaryInterface) ? 1 : 0
        switch classifyNetworkPathTransition(
            wasSatisfied: previous.isSatisfied ? 1 : 0,
            isSatisfied: current.isSatisfied ? 1 : 0,
            primaryChanged: primaryChanged
        ) {
            case 1: return .lost
            case 2: return .restored
            case 3: return .switched(from: previous.interfaceSummary, to: current.interfaceSummary)
            default: return .unchanged
        }
    }
}
