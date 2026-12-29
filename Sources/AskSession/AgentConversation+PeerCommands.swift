internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation

/// `/sessions` (listing live peer `ask` sessions & reviewing held cross-boundary messages) and `/tell @peer TEXT` (person-sent peer messaging).
extension AgentConversation {
    func sessionsCommand(_ arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        let trimmed = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("accept ") || trimmed.hasPrefix("drop ") || trimmed.hasPrefix("untrust ") {
            handleHeldSessionAction(trimmed, update: update)
            return
        }
        let live = peers.directory.livePeers(excluding: peers.peerID)
        let held = peers.heldMessages
        let acceptedPeers = peers.acceptedPeerIDs
        let acceptsAll = current.withLock { $0.settings.configuration.threads.value.acceptsPeerMessages }
        var lines: [String] = [
            "This session: @\(peers.peerID)"
                + (conversationTitle.map { " \"\($0)\"" } ?? "")
                + " (\(turnRunning ? "running" : "idle")\(isSessionEncrypted ? ", encrypted" : "")"
                + "\(acceptsAll ? ", accepting ask peers" : ""))"
        ]
        if live.isEmpty {
            lines.append("No other live ask sessions on this computer.")
        } else {
            lines.append("Live peer sessions:")
            for peer in live {
                let title = peer.title.map { " \"\($0)\"" } ?? ""
                let enc = peer.encrypted ? " · encrypted" : ""
                let trusted = acceptedPeers.contains(peer.peerID.lowercased()) ? " · accepted" : ""
                lines.append(
                    "  @\(peer.peerID)\(title) · \(peer.state) · \(peer.model)\(enc)\(trusted) · \(peer.workspace)"
                )
                for thread in peer.threads {
                    let tTitle = thread.title.map { " \"\($0)\"" } ?? ""
                    lines.append("    @\(peer.peerID)/\(thread.id)\(tTitle) · \(thread.state)")
                }
            }
        }
        if !acceptedPeers.isEmpty {
            lines.append(
                "Auto-accepted sessions (/sessions untrust @id to revoke): "
                    + acceptedPeers.map { "@\($0)" }.joined(separator: ", ")
            )
        }
        if !held.isEmpty {
            lines.append("Held cross-boundary messages (/sessions accept ID or /sessions drop ID):")
            for msg in held {
                lines.append(
                    "  #\(msg.id) from @\(msg.senderPeerID) (\(msg.senderWorkspace)) -> \(msg.targetRun): «\(RunMessage.clipped(msg.text, to: 120))»"
                )
            }
        }
        update(.notice(lines.joined(separator: "\n"), isError: false))
    }

    private func handleHeldSessionAction(_ command: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        let parts = command.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else {
            update(.notice("Usage: /sessions accept ID, /sessions drop ID, or /sessions untrust @ID.", isError: true))
            return
        }
        if parts[0] == "untrust" {
            let target = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let id = target.hasPrefix("@") ? String(target.dropFirst()) : target
            guard !id.isEmpty, peers.untrustPeer(peerID: id) else {
                update(.notice("@\(id) is not currently auto-accepted in this session.", isError: true))
                return
            }
            update(.notice("Revoked auto-acceptance for @\(id).", isError: false))
            return
        }
        guard let id = Int(parts[1]), let held = peers.takeHeld(id: id) else {
            update(.notice("Usage: /sessions accept ID, /sessions drop ID, or /sessions untrust @ID.", isError: true))
            return
        }
        if parts[0] == "drop" {
            update(.notice("Dropped held message #\(id) from @\(held.senderPeerID).", isError: false))
            return
        }
        // Memorize acceptance for this exact kernel-authenticated peer process so future (and any queued) messages
        // from the accepted session deliver automatically without re-prompting.
        peers.acceptPeer(peerID: held.senderPeerID, pid: held.senderPID, pidVersion: held.senderPIDVersion)
        let extraHeld = peers.takeAllHeld(
            fromPeerID: held.senderPeerID,
            pid: held.senderPID,
            pidVersion: held.senderPIDVersion
        )
        for msg in [held] + extraHeld {
            deliverAcceptedHeldMessage(msg, update: update)
        }
        let extraNote = extraHeld.isEmpty ? "" : " and \(extraHeld.count) more held"
        update(
            .notice(
                "Accepted held message #\(id)\(extraNote) from @\(held.senderPeerID) into \(held.targetRun) (future messages from @\(held.senderPeerID) will be auto-accepted in this session).",
                isError: false
            )
        )
    }

    private func deliverAcceptedHeldMessage(
        _ held: PeerInbox.HeldMessage,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        let formatted = RunMessage.deliveredFromPeer(
            held.text,
            peerID: held.senderPeerID,
            peerTitle: held.senderTitle,
            workspace: held.senderWorkspace,
            isPerson: false
        )
        if held.targetRun == "main" {
            update(.submitPrompt(formatted))
        } else {
            update(.thread(id: held.targetRun, .systemPrompt(formatted)))
            sendToThread(held.targetRun, text: formatted, update: update)
        }
    }

    /// `/tell @peer[/thread] TEXT`: sends a direct person-authorized message to another live `ask` session on this Mac.
    func tellCommand(_ arguments: String, update: @Sendable (ConversationUpdate) -> Void) {
        let trimmed = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else {
            update(
                .notice("Usage: /tell @session[/thread] TEXT (run /sessions to list active sessions).", isError: true)
            )
            return
        }
        let rawTarget = parts[0].hasPrefix("@") ? String(parts[0]) : "@" + String(parts[0])
        let text = String(parts[1])
        switch sendPeerMessage(text, to: rawTarget, from: nil, isPerson: true) {
            case .delivered(let recipient, let delivery):
                update(.notice(MessageTool.said(delivery, to: recipient), isError: false))
            case .refused(let reason):
                update(.notice(reason, isError: true))
        }
    }

    /// Rows for `/tell `: each live peer session (and its open threads) ready to fill `@peer `.
    func peerChoiceRows() -> [ChoiceRow] {
        var rows: [ChoiceRow] = []
        for peer in peers.directory.livePeers(excluding: peers.peerID) {
            let title = peer.title.map { "\($0) · " } ?? ""
            rows.append(
                ChoiceRow(
                    label: "@\(peer.peerID)",
                    detail: "\(title)\(peer.state) · \(peer.model) · \(peer.workspace)",
                    arguments: "@\(peer.peerID)",
                    completes: true
                )
            )
            for thread in peer.threads {
                let tTitle = thread.title.map { "\($0) · " } ?? ""
                rows.append(
                    ChoiceRow(
                        label: "@\(peer.peerID)/\(thread.id)",
                        detail: "\(tTitle)\(thread.state)",
                        arguments: "@\(peer.peerID)/\(thread.id)",
                        completes: true
                    )
                )
            }
        }
        return rows
    }
}
