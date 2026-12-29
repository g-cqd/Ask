internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import Contracts
internal import Darwin
internal import Foundation

/// Bounded in-memory inbox, memorized per-session peer trust, and peer endpoint lifecycle for an interactive `AgentConversation`.
final class PeerInbox: Sendable {
    struct HeldMessage: Sendable, Equatable {
        let id: Int
        let senderPeerID: String
        let senderPID: pid_t
        let senderPIDVersion: Int32
        let senderTitle: String?
        let senderWorkspace: String
        let targetRun: String
        let text: String
        let byteCount: Int
    }

    /// Kernel-bound identity of an accepted live `ask` peer session so PID reuse or spoofed peer IDs never inherit trust.
    private struct AcceptedPeer: Hashable, Sendable {
        let peerID: String
        let pid: pid_t
        let pidVersion: Int32
    }

    private struct State: Sendable {
        var nextID = 1
        var messages: [HeldMessage] = []
        var totalBytes = 0
        var acceptedPeers: Set<AcceptedPeer> = []
        var endpoint: PeerEndpoint?
    }

    let peerID: String
    let directory: PeerDirectory
    private let state = Lock(State())

    init(stateRoot: String) {
        let random = UInt32.random(in: 0 ... UInt32.max)
        peerID = String(format: "%08x", random)
        directory = PeerDirectory(stateRoot: stateRoot)
    }

    func attach(_ endpoint: PeerEndpoint?) {
        state.withLock { $0.endpoint = endpoint }
    }

    func stop() {
        let active = state.withLock { state -> PeerEndpoint? in
            let taken = state.endpoint
            state.endpoint = nil
            return taken
        }
        active?.stop()
    }

    var isListening: Bool { state.withLock { $0.endpoint != nil } }

    /// Memorizes that this session accepts future messages from `(peerID, pid, pidVersion)` without holding them.
    func acceptPeer(peerID: String, pid: pid_t, pidVersion: Int32) {
        state.withLock {
            _ = $0.acceptedPeers.insert(AcceptedPeer(peerID: peerID.lowercased(), pid: pid, pidVersion: pidVersion))
        }
    }

    /// True if `(peerID, pid, pidVersion)` was explicitly accepted in this session.
    func isPeerAccepted(peerID: String, pid: pid_t, pidVersion: Int32) -> Bool {
        state.withLock {
            $0.acceptedPeers.contains(AcceptedPeer(peerID: peerID.lowercased(), pid: pid, pidVersion: pidVersion))
        }
    }

    /// Revokes memorized acceptance for `peerID` (returns `true` if any entry was removed).
    @discardableResult
    func untrustPeer(peerID: String) -> Bool {
        let target = peerID.lowercased()
        return state.withLock { state in
            let before = state.acceptedPeers.count
            state.acceptedPeers = state.acceptedPeers.filter { $0.peerID != target }
            return state.acceptedPeers.count < before
        }
    }

    /// Sorted IDs of peer sessions currently memorized as accepted in this session.
    var acceptedPeerIDs: [String] {
        state.withLock { Array(Set($0.acceptedPeers.map(\.peerID))).sorted() }
    }

    /// Admits a cross-boundary peer message into the bounded inbox (`<= 32` messages, `<= 256 KiB` total).
    func enqueueHeld(
        senderPeerID: String,
        verified: PeerAuditToken.VerifiedPeer,
        senderTitle: String?,
        senderWorkspace: String,
        targetRun: String,
        text: String
    ) -> Int? {
        let bytes = text.utf8.count
        guard bytes >= 1, bytes <= RunMessage.maximumInterSessionBytes else { return nil }
        return state.withLock { state in
            let decision = PeerSecurityGate.peerInboxAdmit(
                currentCount: state.messages.count,
                currentBytes: state.totalBytes,
                incomingBytes: bytes
            )
            guard decision == 1 else { return nil }
            let id = state.nextID
            state.nextID += 1
            state.messages.append(
                HeldMessage(
                    id: id,
                    senderPeerID: senderPeerID,
                    senderPID: verified.pid,
                    senderPIDVersion: verified.pidVersion,
                    senderTitle: senderTitle,
                    senderWorkspace: senderWorkspace,
                    targetRun: targetRun,
                    text: text,
                    byteCount: bytes
                )
            )
            state.totalBytes += bytes
            return id
        }
    }

    var heldMessages: [HeldMessage] { state.withLock { $0.messages } }

    func takeHeld(id: Int) -> HeldMessage? {
        state.withLock { state in
            guard let idx = state.messages.firstIndex(where: { $0.id == id }) else { return nil }
            let removed = state.messages.remove(at: idx)
            state.totalBytes = Swift.max(0, state.totalBytes - removed.byteCount)
            return removed
        }
    }

    /// Drains all remaining held messages from the exact accepted `(peerID, pid, pidVersion)` in FIFO order.
    func takeAllHeld(fromPeerID peerID: String, pid: pid_t, pidVersion: Int32) -> [HeldMessage] {
        let target = peerID.lowercased()
        return state.withLock { state in
            var taken: [HeldMessage] = []
            var kept: [HeldMessage] = []
            for msg in state.messages {
                if msg.senderPeerID.lowercased() == target && msg.senderPID == pid && msg.senderPIDVersion == pidVersion
                {
                    taken.append(msg)
                    state.totalBytes = Swift.max(0, state.totalBytes - msg.byteCount)
                } else {
                    kept.append(msg)
                }
            }
            state.messages = kept
            return taken
        }
    }
}
