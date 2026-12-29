internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation

/// The runs of a conversation write to each other (ADR-0172): main, the threads the person started, and the subagents.
extension AgentConversation {
    /// What the model of the calling run (`JobOwner.current`: a thread, or main when nil) writes to the others through.
    var messenger: Messenger {
        Messenger(
            recipients: { [weak self] in self?.messageRecipients(from: JobOwner.current) ?? [] },
            hasReachablePeers: { [weak self] in self?.hasAnyMessageRecipients(from: JobOwner.current) ?? false },
            send: { [weak self] to, text in
                guard let self else { return .refused("ask is closing.") }
                if to.trimmingCharacters(in: .whitespaces).hasPrefix("@") {
                    return self.sendPeerMessage(text, to: to, from: JobOwner.current, isPerson: false)
                }
                guard let update = ApprovalRoute.current?.screen ?? self.approvals.withLock({ $0.ask }) else {
                    return .refused("Nothing can show a message in this run.")
                }
                return self.sendMessage(text, to: to, from: JobOwner.current, update: update)
            }
        )
    }

    /// Main, as a run one writes to.
    private var mainRecipient: MessageRecipient {
        MessageRecipient(
            id: "main",
            title: nil,
            kind: .main,
            state: turnRunning ? "running" : "idle",
            parent: nil,
            startedWith: nil
        )
    }

    /// The runs `sender` (main when nil) can write to: main, every open thread and subagent (not its own), plus live peer sessions.
    func messageRecipients(from sender: String?, includePeers: Bool = true) -> [MessageRecipient] {
        let local = ([mainRecipient] + threads.messageRecipients).filter { $0.id != (sender ?? "main") }
        return includePeers ? local + peerMessageRecipients() : local
    }

    /// Delivers `text` from `sender`'s run (main when nil) to `target`, main or a thread's id or title: into its running turn, or
    /// starting a run of an idle one unless a message started the sender's; `update` is the screen's.
    func sendMessage(
        _ text: String,
        to target: String,
        from sender: String?,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> MessageOutcome {
        let trimmedTarget = target.trimmingCharacters(in: .whitespaces)
        if trimmedTarget.hasPrefix("@") {
            return sendPeerMessage(text, to: trimmedTarget, from: sender, isPerson: false)
        }
        let everyone = [mainRecipient] + threads.messageRecipients
        let wanted = trimmedTarget.lowercased()
        guard let recipient = everyone.first(where: { $0.id == wanted || $0.title?.lowercased() == wanted }) else {
            return .refused(
                "No open run is called \"\(target)\": write to main or a thread's id or title (message without \"to\" lists them). "
                    + "A merged thread is read-only."
            )
        }
        guard let author = everyone.first(where: { $0.id == (sender ?? "main") }), recipient.id != author.id else {
            return .refused("That is this run.")
        }
        let slot = threads.takeMessage(from: sender, to: recipient.id)
        guard slot.allowed else {
            let cap = RunMessage.perRun ?? 0
            return .refused("This run has sent the \(cap) messages one run may send.")
        }
        let delivered = RunMessage.delivered(text, from: author, to: recipient)
        let allowWakeChain = current.withLock { $0.settings.configuration.threads.value.wakesOnMessage }
        let mayWake = allowWakeChain || !slot.woken
        if recipient.kind == .main {
            // The screen starts main's run, or puts the message in at the running turn's next step, as a job's end does.
            if turnRunning {
                update(.submitPrompt(delivered))
                return .delivered(recipient, .steered)
            }
            guard mayWake else {
                threads.addReport("\n\n" + delivered, to: nil)
                update(.systemPrompt(delivered))
                return .delivered(recipient, .waiting)
            }
            update(.submitPrompt(delivered))
            return .delivered(recipient, .woke)
        }
        if threads.steer(recipient.id, with: delivered) {
            return .delivered(recipient, .steered)
        }
        guard mayWake else {
            threads.addReport("\n\n" + delivered, to: recipient.id)
            update(.thread(id: recipient.id, .systemPrompt(delivered)))
            return .delivered(recipient, .waiting)
        }
        update(.thread(id: recipient.id, .systemPrompt(delivered)))
        sendToThread(recipient.id, text: delivered, update: update)
        return .delivered(recipient, .woke)
    }

    /// Automatically delivers a completion notice from thread `name` to `waker` when `name` was woken by a message
    /// and finished (`.done` or `.failed`) without explicitly calling `message(to: waker)`.
    func notifyWakerOfCompletion(
        _ name: String,
        outcome: RunnerInfo.State,
        lastReply: String?,
        to waker: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        let everyone = [mainRecipient] + threads.messageRecipients
        guard let author = everyone.first(where: { $0.id == name }),
            let recipient = everyone.first(where: { $0.id == waker })
        else { return }
        let notice = RunMessage.completionNotice(from: author, outcome: outcome.rawValue, lastReply: lastReply)
        if recipient.kind == .main {
            update(.submitPrompt(notice))
            return
        }
        if threads.steer(recipient.id, with: notice) { return }
        update(.thread(id: recipient.id, .systemPrompt(notice)))
        sendToThread(recipient.id, text: notice, update: update)
    }
}
