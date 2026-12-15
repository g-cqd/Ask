internal import AskAgentCore
internal import AskTUI
internal import Contracts
internal import Darwin
internal import Foundation
internal import Synchronization

/// Bounded in-memory inbox and peer endpoint lifecycle for an interactive `AgentConversation`.
final class PeerInbox: Sendable {
    struct HeldMessage: Sendable, Equatable {
        let id: Int
        let senderPeerID: String
        let senderTitle: String?
        let senderWorkspace: String
        let targetRun: String
        let text: String
        let byteCount: Int
    }

    private struct State: Sendable {
        var nextID = 1
        var messages: [HeldMessage] = []
        var totalBytes = 0
        var endpoint: PeerEndpoint?
    }

    let peerID: String
    let directory: PeerDirectory
    private let state = Mutex(State())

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

    /// Admits a cross-boundary peer message into the bounded inbox (`<= 32` messages, `<= 256 KiB` total).
    func enqueueHeld(
        senderPeerID: String,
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
}
