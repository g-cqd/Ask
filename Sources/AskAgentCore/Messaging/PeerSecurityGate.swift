// @dl:disable near-clone -- pure @Spec formal contract kernels share macro attribute syntax by design
// @dl:disable structural-clone -- pure @Spec formal contract enums match LaneRouting's integer decision shape by design
internal import Contracts

/// Formally verified delivery and bounded-inbox gates for brokerless inter-session messaging.
public enum PeerSecurityGate {
    /// Delivery decision codes:
    /// - `0`: refused (e.g. model attempting to exfiltrate from an encrypted session into an unencrypted session)
    /// - `1`: held for the person at the recipient terminal (cross-repo, privilege escalation, or secret-read exfiltration risk)
    /// - `2`: delivered passively as `.waiting` (safe trust zone, recipient idle, `hopCount >= 1`)
    /// - `3`: delivered actively — steers running turn or wakes idle recipient (`hopCount == 0` or explicit person `/tell`)
    @Proof(.realizes, .smt2("interSessionDeliveryGate"))
    @Proof(.realizes, .tla("InterSessionMesh!NoDistributedWakeStorm"))
    @Spec(
        requires: [
            "isPerson >= 0", "isPerson <= 1",
            "hopCount >= 0", "hopCount <= 10",
            "boundaryClear >= 0", "boundaryClear <= 1",
            "encryptionDowngrade >= 0", "encryptionDowngrade <= 1",
            "recipientRunning >= 0", "recipientRunning <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 3",
            "implies(isPerson == 0 && encryptionDowngrade == 1, result == 0)",
            "implies(isPerson == 0 && encryptionDowngrade == 0 && boundaryClear == 0, result == 1)",
            "implies(isPerson == 0 && hopCount >= 1 && recipientRunning == 0 && result >= 2, result == 2)",
            "implies(isPerson == 1, result == 3)"
        ]
    )
    @inline(never)
    public static func interSessionDeliveryGate(
        isPerson: Int,
        hopCount: Int,
        boundaryClear: Int,
        encryptionDowngrade: Int,
        recipientRunning: Int
    ) -> Int {
        if isPerson == 1 { return 3 }
        if encryptionDowngrade == 1 { return 0 }
        if boundaryClear == 0 { return 1 }
        if recipientRunning == 1 || hopCount == 0 { return 3 }
        return 2
    }

    /// Formally verified boundary-clearance decision for inter-session peer messages:
    /// a peer clears the workspace/sandbox hold ONLY when the sender is a kernel-verified `ask` process
    /// (`peerVerifiedAsk == 1`) AND either matches the same workspace/sandbox boundary (`sameBoundary == 1`),
    /// was explicitly accepted in this session (`peerAccepted == 1`), or the user's own config enabled
    /// `threads.acceptPeerMessages` (`acceptAllAskPeers == 1`).
    /// A non-`ask` process (`peerVerifiedAsk == 0`) NEVER clears the boundary.
    @Proof(.realizes, .smt2("isPeerBoundaryCleared"))
    @Spec(
        requires: [
            "sameBoundary >= 0", "sameBoundary <= 1",
            "peerAccepted >= 0", "peerAccepted <= 1",
            "acceptAllAskPeers >= 0", "acceptAllAskPeers <= 1",
            "peerVerifiedAsk >= 0", "peerVerifiedAsk <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 1",
            "implies(peerVerifiedAsk == 0, result == 0)",
            "implies(peerVerifiedAsk == 1 && (sameBoundary == 1 || peerAccepted == 1 || acceptAllAskPeers == 1), result == 1)",
            "implies(peerVerifiedAsk == 1 && sameBoundary == 0 && peerAccepted == 0 && acceptAllAskPeers == 0, result == 0)"
        ]
    )
    @inline(never)
    public static func isPeerBoundaryCleared(
        sameBoundary: Int,
        peerAccepted: Int,
        acceptAllAskPeers: Int,
        peerVerifiedAsk: Int
    ) -> Int {
        guard peerVerifiedAsk == 1 else { return 0 }
        return (sameBoundary == 1 || peerAccepted == 1 || acceptAllAskPeers == 1) ? 1 : 0
    }

    /// Bounded inbox admission check (`maxMessages = 32`, `maxBytes = 262_144`, `maxFrame = 16_384`):
    /// returns `1` when the message fits within both queue-count and total-byte caps, else `0`.
    @Proof(.realizes, .smt2("peerInboxAdmit"))
    @Proof(.realizes, .tla("InterSessionMesh!BoundedInboxMemory"))
    @Spec(
        requires: [
            "currentCount >= 0", "currentCount <= 32",
            "currentBytes >= 0", "currentBytes <= 262_144",
            "incomingBytes >= 1", "incomingBytes <= 16_384"
        ],
        ensures: [
            "result >= 0",
            "result <= 1",
            "implies(currentCount >= 32, result == 0)",
            "implies(currentBytes + incomingBytes > 262_144, result == 0)",
            "implies(result == 1, currentCount + 1 <= 32 && currentBytes + incomingBytes <= 262_144)"
        ]
    )
    @inline(never)
    public static func peerInboxAdmit(
        currentCount: Int,
        currentBytes: Int,
        incomingBytes: Int
    ) -> Int {
        if currentCount >= 32 { return 0 }
        if currentBytes + incomingBytes > 262_144 { return 0 }
        return 1
    }

    /// Compact capability summary of a session's effective `SandboxPolicy`, used to verify bidirectional non-escalation
    /// and non-exfiltration without trusting disk files.
    public struct SandboxSummary: Codable, Sendable, Equatable {
        public let isUnrestricted: Bool
        public let networkLevel: Int
        public let writeRoots: [String]?
        public let readRoots: [String]?
        public let liftedSecretReads: [String]
        public let liftedProtectedWrites: [String]

        public init(policy: SandboxPolicy) {
            isUnrestricted = policy.isUnrestricted
            networkLevel = policy.network.rawValue
            switch policy.write {
                case .anywhere: writeRoots = nil
                case .roots(let roots): writeRoots = roots.sorted()
            }
            switch policy.read {
                case .anywhere: readRoots = nil
                case .roots(let roots): readRoots = roots.sorted()
            }
            let deniedReads = Set(policy.denyRead.map { $0.path.lowercased() })
            let deniedWrites = Set(policy.denyWrite.map { $0.path.lowercased() })
            liftedSecretReads = policy.askable
                .map { $0.path.lowercased() }
                .filter { !deniedReads.contains($0) }
                .sorted()
            liftedProtectedWrites = policy.askable
                .map { $0.path.lowercased() }
                .filter { !deniedWrites.contains($0) }
                .sorted()
        }

        /// True if `recipient` possesses wider write or network execution capabilities than `sender` (Integrity / Confused Deputy).
        public static func canEscalate(from sender: SandboxSummary, to recipient: SandboxSummary) -> Bool {
            if recipient.isUnrestricted && !sender.isUnrestricted { return true }
            if recipient.networkLevel > sender.networkLevel { return true }
            if !scopeIsSubset(recipient.writeRoots, of: sender.writeRoots) { return true }
            if !Set(recipient.liftedProtectedWrites).isSubset(of: Set(sender.liftedProtectedWrites)) { return true }
            return false
        }

        /// True if `sender` has lifted secret reads or narrower network confinement that `recipient` could exfiltrate (Confidentiality).
        public static func canExfiltrate(from sender: SandboxSummary, to recipient: SandboxSummary) -> Bool {
            if sender.isUnrestricted && !recipient.isUnrestricted { return false }
            if !Set(sender.liftedSecretReads).isSubset(of: Set(recipient.liftedSecretReads)) { return true }
            if !scopeIsSubset(sender.readRoots, of: recipient.readRoots) && recipient.networkLevel > sender.networkLevel
            {
                return true
            }
            return false
        }

        private static func scopeIsSubset(_ inner: [String]?, of outer: [String]?) -> Bool {
            guard let outer else { return true }
            guard let inner else { return false }
            return inner.allSatisfy { target in
                outer.contains { root in
                    target == root || target.hasPrefix(root.hasSuffix("/") ? root : root + "/")
                }
            }
        }
    }
}
// @dl:enable structural-clone
// @dl:enable near-clone
