internal import Foundation
internal import Synchronization

/// Thread-safe per-conversation trajectory, session, and step state for Antigravity exchanges.
///
/// Mirrors the wire invariants observed in `agy 1.5.26`: a stable `cascadeID`, `trajectoryID`, and signed 64-bit `sessionID`
/// across the conversation, monotonically advancing request/step counters, and one-shot `writeTrajectoryAcls` gating.
public final class AgyConversation: Sendable {
    /// Immutable snapshot captured atomically for one outgoing streaming turn.
    public struct Turn: Sendable, Equatable {
        public let cascadeID: String
        public let trajectoryID: String
        public let sessionID: String
        public let requestIndex: Int
        public let stepIndex: Int
        public let timestampMillis: Int64
        public let usedClaude: Bool
        public let usedNonGemini: Bool
        public let modelEnum: String?

        /// Wire `requestId`: `agent/<cascadeId>/<epochMs>/<trajectoryId>/<stepIndex>`.
        public var requestID: String {
            "agent/\(cascadeID)/\(timestampMillis)/\(trajectoryID)/\(stepIndex)"
        }

        /// Wire `labels.request_id`: `<trajectoryId>-<requestIndex>`.
        public var labelRequestID: String { "\(trajectoryID)-\(requestIndex)" }
    }

    private struct State: Sendable {
        var requestIndex = 0
        var stepIndex = 0
        var usedClaude = false
        var usedNonGemini = false
        var aclClaimed = false
    }

    public let cascadeID: String
    public let trajectoryID: String
    public let sessionID: String
    public let writesACL: Bool
    private let nowMillis: @Sendable () -> Int64
    private let state = Mutex<State>(State())

    /// Creates a conversation with deterministic or randomly generated identifiers.
    public init(
        cascadeID: String? = nil,
        trajectoryID: String? = nil,
        sessionID: String? = nil,
        writesACL: Bool = false,
        nowMillis: (@Sendable () -> Int64)? = nil
    ) {
        self.cascadeID = cascadeID ?? UUID().uuidString.lowercased()
        self.trajectoryID = trajectoryID ?? UUID().uuidString.lowercased()
        self.sessionID = sessionID ?? String(Int64.random(in: Int64.min ... Int64.max))
        self.writesACL = writesACL
        self.nowMillis = nowMillis ?? { Int64(Date().timeIntervalSince1970 * 1_000) }
    }

    /// Claims the one-shot trajectory ACL write, returning `trajectoryID` on the first call when `writesACL` is true.
    public func claimACL() -> String? {
        guard writesACL else { return nil }
        return state.withLock { current in
            guard !current.aclClaimed else { return nil }
            current.aclClaimed = true
            return trajectoryID
        }
    }

    /// Advances the conversation by one turn and returns its immutable wire snapshot.
    public func nextTurn(model: String, modelEnum: String? = nil) -> Turn {
        let lower = model.lowercased()
        let isClaude = lower.hasPrefix("claude-")
        let isNonGemini = !lower.hasPrefix("gemini-")
        let timestamp = nowMillis()
        return state.withLock { current in
            let reqIndex = current.requestIndex
            current.requestIndex += 1
            current.stepIndex += 1
            if isClaude { current.usedClaude = true }
            if isNonGemini { current.usedNonGemini = true }
            return Turn(
                cascadeID: cascadeID,
                trajectoryID: trajectoryID,
                sessionID: sessionID,
                requestIndex: reqIndex,
                stepIndex: current.stepIndex,
                timestampMillis: timestamp,
                usedClaude: current.usedClaude,
                usedNonGemini: current.usedNonGemini,
                modelEnum: modelEnum
            )
        }
    }
}
