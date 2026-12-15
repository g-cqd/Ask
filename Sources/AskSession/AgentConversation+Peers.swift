internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Darwin
internal import Foundation
internal import Synchronization

/// Brokerless inter-session discovery, metadata publishing, and outbound `@peer` RPC dispatch.
extension AgentConversation {
    /// Starts the local peer endpoint after launch (off the cold-start critical path) and publishes initial metadata.
    func startPeerMesh(update: @escaping @Sendable (ConversationUpdate) -> Void) {
        guard !peers.isListening else {
            publishPeerMetadata()
            return
        }
        let endpoint = PeerEndpoint(peerID: peers.peerID, directory: peers.directory) {
            [weak self] envelope, verified in
            guard let self else {
                return PeerEndpoint.Receipt(
                    accepted: false,
                    recipientID: "main",
                    recipientTitle: nil,
                    recipientState: "closed",
                    delivery: nil,
                    refusal: "Recipient ask session is closing."
                )
            }
            return self.receivePeerMessage(envelope, verified: verified, update: update)
        }
        peers.attach(endpoint)
        publishPeerMetadata()
    }

    func stopPeerMesh() {
        peers.stop()
    }

    var isSessionEncrypted: Bool {
        if let recorder = session.withLock({ $0 }) { return recorder.format.encrypted }
        return SessionKeyAccess.protection.format.encrypted
    }

    var conversationTitle: String? {
        session.withLock { recorder in
            recorder?.tree.threads
                .last(where: { $0.event == .renamed && $0.id == ThreadRecord.conversation })?
                .title
        }
    }

    /// Publishes coarse edge-triggered metadata (`started`, `turnStarted`, `turnEnded`, `renamed`, `encryptedChanged`) if listening.
    func publishPeerMetadata() {
        guard peers.isListening else { return }
        let (workspace, modelLabel, running) = current.withLock {
            ($0.settings.workspace, $0.settings.label, $0.turnRunning)
        }
        let sockPath = peers.directory.socketPath(for: peers.peerID)
        let threadSummaries = threads.messageRecipients.map {
            PeerDirectory.ThreadSummary(id: $0.id, title: $0.title, state: $0.state)
        }
        peers.directory.publish(
            PeerDirectory.Metadata(
                peerID: peers.peerID,
                pid: getpid(),
                workspace: workspace,
                gitCommonDir: PeerDirectory.gitCommonDirectory(for: workspace),
                title: conversationTitle,
                model: modelLabel,
                state: running ? "running" : "idle",
                encrypted: isSessionEncrypted,
                socketPath: sockPath,
                threads: threadSummaries
            )
        )
    }

    /// Lists live peer sessions on this Mac as `MessageRecipient` entries (`@<peerID>` and `@<peerID>/<thread>`).
    func peerMessageRecipients() -> [MessageRecipient] {
        var out: [MessageRecipient] = []
        for meta in peers.directory.livePeers(excluding: peers.peerID) {
            out.append(
                MessageRecipient(
                    id: "@\(meta.peerID)",
                    title: meta.title,
                    kind: .session,
                    state: meta.state,
                    parent: meta.workspace,
                    startedWith: meta.encrypted ? nil : "model \(meta.model)"
                )
            )
            for thread in meta.threads {
                out.append(
                    MessageRecipient(
                        id: "@\(meta.peerID)/\(thread.id)",
                        title: thread.title,
                        kind: .session,
                        state: thread.state,
                        parent: nil,
                        startedWith: nil
                    )
                )
            }
        }
        return out
    }

    /// Fast ~0.7 us `stat()` check for dynamic `MessageTool` inclusion (`0` prompt tokens when solo).
    func hasAnyMessageRecipients(from sender: String?) -> Bool {
        if !messageRecipients(from: sender, includePeers: false).isEmpty { return true }
        return peers.directory.hasOtherLivePeers(excluding: peers.peerID)
    }

    /// Sends `text` to `@<peer>[/<thread>]` over the kernel-authenticated `AF_UNIX` endpoint.
    func sendPeerMessage(
        _ text: String,
        to rawTarget: String,
        from sender: String?,
        isPerson: Bool
    ) -> MessageOutcome {
        let stripped = String(rawTarget.trimmingCharacters(in: .whitespaces).dropFirst())
        let parts = stripped.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        guard let targetKey = parts.first?.lowercased(), !targetKey.isEmpty else {
            return .refused("Name a peer session after @, such as @a1b2c3d4 (run /sessions or message() to list them).")
        }
        let targetRun = parts.count > 1 ? parts[1] : "main"
        let live = peers.directory.livePeers(excluding: peers.peerID)
        guard let peer = resolvePeer(matching: targetKey, in: live) else {
            return .refused(
                "No live peer session matches \"@\(targetKey)\": run /sessions or message without \"to\" to list active sessions."
            )
        }
        let hopCount: Int
        if isPerson {
            hopCount = 0
        } else {
            let slot = threads.takeMessage(from: sender)
            guard slot.allowed else {
                let cap = RunMessage.perRun ?? 0
                return .refused("This run has sent the \(cap) messages one run may send.")
            }
            hopCount = slot.woken ? 1 : 0
        }
        let settings = current.withLock { $0.settings }
        let effectivePolicy = narrowing.policy.map { settings.sandbox.intersecting($0) } ?? settings.sandbox
        let envelope = PeerEndpoint.Envelope(
            senderPeerID: peers.peerID,
            senderTitle: isSessionEncrypted ? nil : conversationTitle,
            senderWorkspace: settings.workspace,
            senderGitCommonDir: PeerDirectory.gitCommonDirectory(for: settings.workspace),
            senderEncrypted: isSessionEncrypted,
            senderSandbox: PeerSecurityGate.SandboxSummary(policy: effectivePolicy),
            targetRun: targetRun,
            text: text,
            isPerson: isPerson,
            hopCount: hopCount
        )
        switch PeerEndpoint.send(envelope, to: peer.socketPath) {
            case .failure(let failure):
                return .refused(failure.reason)
            case .success(let receipt):
                guard receipt.accepted, let delivery = receipt.delivery else {
                    return .refused(receipt.refusal ?? "Peer session refused the message.")
                }
                let recipient = MessageRecipient(
                    id: parts.count > 1 ? "@\(peer.peerID)/\(receipt.recipientID)" : "@\(peer.peerID)",
                    title: receipt.recipientTitle ?? peer.title,
                    kind: .session,
                    state: receipt.recipientState,
                    parent: peer.workspace,
                    startedWith: nil
                )
                return .delivered(recipient, delivery)
        }
    }

    private func resolvePeer(matching query: String, in live: [PeerDirectory.Metadata]) -> PeerDirectory.Metadata? {
        if let exact = live.first(where: { $0.peerID.lowercased() == query }) { return exact }
        if let byTitle = live.first(where: { $0.title?.lowercased() == query }) { return byTitle }
        let byFolder = live.filter { ($0.workspace as NSString).lastPathComponent.lowercased() == query }
        return byFolder.count == 1 ? byFolder[0] : nil
    }
}
