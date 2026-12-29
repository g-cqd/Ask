internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import Foundation

/// Inbound inter-session RPC policy evaluation (`PeerSecurityGate.interSessionDeliveryGate`) and bounded inbox delivery.
extension AgentConversation {
    private struct ResolvedPeerTarget {
        let isMain: Bool
        let id: String
        let title: String?
        let isRunning: Bool
        var state: String { isRunning ? "running" : "idle" }
    }

    func receivePeerMessage(
        _ envelope: PeerEndpoint.Envelope,
        verified: PeerAuditToken.VerifiedPeer,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> PeerEndpoint.Receipt {
        guard let target = resolvePeerTarget(targetRun: envelope.targetRun) else {
            return PeerEndpoint.Receipt(
                accepted: false,
                recipientID: envelope.targetRun,
                recipientTitle: nil,
                recipientState: "missing",
                delivery: nil,
                refusal: "No open thread \"\(envelope.targetRun)\" in @\(peers.peerID)."
            )
        }
        let sameBoundary = isPeerBoundaryClear(for: envelope)
        let peerAccepted = peers.isPeerAccepted(
            peerID: envelope.senderPeerID,
            pid: verified.pid,
            pidVersion: verified.pidVersion
        )
        let acceptAllAskPeers = current.withLock { $0.settings.configuration.threads.value.acceptsPeerMessages }
        let boundaryClear = PeerSecurityGate.isPeerBoundaryCleared(
            sameBoundary: sameBoundary ? 1 : 0,
            peerAccepted: peerAccepted ? 1 : 0,
            acceptAllAskPeers: acceptAllAskPeers ? 1 : 0,
            peerVerifiedAsk: verified.isVerifiedAskProcess ? 1 : 0
        )
        let encDowngrade = (envelope.senderEncrypted && !isSessionEncrypted) ? 1 : 0
        let clampedHops = Swift.min(10, Swift.max(0, envelope.hopCount))
        let gate = PeerSecurityGate.interSessionDeliveryGate(
            isPerson: envelope.isPerson ? 1 : 0,
            hopCount: clampedHops,
            boundaryClear: boundaryClear,
            encryptionDowngrade: encDowngrade,
            recipientRunning: target.isRunning ? 1 : 0
        )
        let receipt = applyPeerDeliveryGate(
            gate,
            envelope: envelope,
            verified: verified,
            target: target,
            update: update
        )
        let outcome = receipt.delivery?.rawValue ?? "refused"
        let trustReason =
            sameBoundary
            ? "boundary"
            : (peerAccepted ? "accepted-peer" : (acceptAllAskPeers ? "config-ask-peers" : "held"))
        SecurityAuditLog.defaultLog(environment: LaunchEnvironment.values)
            .record(
                kind: "peers.message",
                outcome: outcome,
                attributes: [
                    "sender": envelope.senderPeerID,
                    "pid": "\(verified.pid)",
                    "signing": verified.signingSummary,
                    "trust": trustReason,
                    "target": target.id
                ]
            )
        return receipt
    }

    @inline(never)
    private func isPeerBoundaryClear(for envelope: PeerEndpoint.Envelope) -> Bool {
        let (rawWorkspace, baseSandbox) = current.withLock { ($0.settings.workspace, $0.settings.sandbox) }
        let myEffective: SandboxPolicy
        if let narrowed = narrowing.policy {
            myEffective = baseSandbox.intersecting(narrowed)
        } else {
            myEffective = baseSandbox
        }
        let mySummary = PeerSecurityGate.SandboxSummary(policy: myEffective)
        let myGit = PeerDirectory.gitCommonDirectory(for: rawWorkspace)
        let myWorkspace = CanonicalPath.of(rawWorkspace, relativeTo: "/") ?? rawWorkspace
        let theirWorkspace = CanonicalPath.of(envelope.senderWorkspace, relativeTo: "/") ?? envelope.senderWorkspace
        let sameWorkspace = myWorkspace == theirWorkspace
        let sameGit = myGit != nil && myGit == envelope.senderGitCommonDir
        guard sameWorkspace || sameGit else { return false }
        if PeerSecurityGate.SandboxSummary.canEscalate(from: envelope.senderSandbox, to: mySummary) { return false }
        if PeerSecurityGate.SandboxSummary.canExfiltrate(from: envelope.senderSandbox, to: mySummary) { return false }
        return true
    }

    @inline(never)
    private func resolvePeerTarget(targetRun: String) -> ResolvedPeerTarget? {
        let targetLower = targetRun.lowercased()
        if targetLower == "main" {
            return ResolvedPeerTarget(
                isMain: true,
                id: "main",
                title: conversationTitle,
                isRunning: turnRunning
            )
        }
        for candidate in threads.messageRecipients
        where candidate.id == targetLower || candidate.title?.lowercased() == targetLower {
            return ResolvedPeerTarget(
                isMain: false,
                id: candidate.id,
                title: candidate.title,
                isRunning: candidate.state == "running"
            )
        }
        return nil
    }

    @inline(never)
    private func applyPeerDeliveryGate(
        _ gate: Int,
        envelope: PeerEndpoint.Envelope,
        verified: PeerAuditToken.VerifiedPeer,
        target: ResolvedPeerTarget,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> PeerEndpoint.Receipt {
        switch gate {
            case 0:
                return PeerEndpoint.Receipt(
                    accepted: false,
                    recipientID: target.id,
                    recipientTitle: target.title,
                    recipientState: target.state,
                    delivery: nil,
                    refusal:
                        "Refused: encrypted session cannot send model messages to an unencrypted session (use /encrypt on there or /tell)."
                )
            case 1:
                return holdCrossBoundaryMessage(envelope, verified: verified, target: target, update: update)
            case 2:
                let formatted = RunMessage.deliveredFromPeer(
                    envelope.text,
                    peerID: envelope.senderPeerID,
                    peerTitle: envelope.senderTitle,
                    workspace: envelope.senderWorkspace,
                    isPerson: false
                )
                let threadTarget: String? = target.isMain ? nil : target.id
                threads.addReport("\n\n" + formatted, to: threadTarget)
                if target.isMain {
                    update(.systemPrompt(formatted))
                } else {
                    update(.thread(id: target.id, .systemPrompt(formatted)))
                }
                return PeerEndpoint.Receipt(
                    accepted: true,
                    recipientID: target.id,
                    recipientTitle: target.title,
                    recipientState: target.state,
                    delivery: .waiting,
                    refusal: nil
                )
            default:
                return deliverActivePeerMessage(envelope, target: target, update: update)
        }
    }

    @inline(never)
    private func holdCrossBoundaryMessage(
        _ envelope: PeerEndpoint.Envelope,
        verified: PeerAuditToken.VerifiedPeer,
        target: ResolvedPeerTarget,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> PeerEndpoint.Receipt {
        guard
            let heldID = peers.enqueueHeld(
                senderPeerID: envelope.senderPeerID,
                verified: verified,
                senderTitle: envelope.senderTitle,
                senderWorkspace: envelope.senderWorkspace,
                targetRun: target.id,
                text: envelope.text
            )
        else {
            return PeerEndpoint.Receipt(
                accepted: false,
                recipientID: target.id,
                recipientTitle: target.title,
                recipientState: target.state,
                delivery: nil,
                refusal: "Recipient session's cross-workspace inbox is full (32 messages / 256 KiB cap)."
            )
        }
        let notice =
            "Held message #\(heldID) from @\(envelope.senderPeerID) (\(envelope.senderWorkspace)) across workspace/sandbox boundary. Run /sessions accept \(heldID) to deliver and trust @\(envelope.senderPeerID), or /sessions drop \(heldID) to discard."
        if target.isMain {
            update(.notice(notice, isError: false))
        } else {
            update(.thread(id: target.id, .notice(notice, isError: false)))
        }
        return PeerEndpoint.Receipt(
            accepted: true,
            recipientID: target.id,
            recipientTitle: target.title,
            recipientState: target.state,
            delivery: .heldForPerson,
            refusal: nil
        )
    }

    @inline(never)
    private func deliverActivePeerMessage(
        _ envelope: PeerEndpoint.Envelope,
        target: ResolvedPeerTarget,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> PeerEndpoint.Receipt {
        let formatted = RunMessage.deliveredFromPeer(
            envelope.text,
            peerID: envelope.senderPeerID,
            peerTitle: envelope.senderTitle,
            workspace: envelope.senderWorkspace,
            isPerson: envelope.isPerson
        )
        let delivery: MessageOutcome.Delivery
        if target.isMain {
            delivery = target.isRunning ? .steered : .woke
            update(.submitPrompt(formatted))
        } else if threads.steer(target.id, with: formatted) {
            delivery = .steered
        } else {
            delivery = .woke
            update(.thread(id: target.id, .systemPrompt(formatted)))
            sendToThread(target.id, text: formatted, update: update)
        }
        return PeerEndpoint.Receipt(
            accepted: true,
            recipientID: target.id,
            recipientTitle: target.title,
            recipientState: target.state,
            delivery: delivery,
            refusal: nil
        )
    }
}
