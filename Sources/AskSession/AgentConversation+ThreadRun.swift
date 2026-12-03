internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Synchronization

/// Running one turn inside a thread or subagent (roadmaps 0194, 0195, 0063): separated from `AgentConversation+Threads.swift` to
/// keep each file under the 250-line ceiling.
extension AgentConversation {
    /// Runs `text` in thread `name`, its events drawn in its conversation, then settles (and drains any steering that landed
    /// right as the loop exited so messages are never silently dropped).
    func runThread(
        _ name: String,
        _ text: String,
        images: [ImagePart] = [],
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        guard let thread = threads.thread(name) else { return }
        // Keep a fallback screen channel so subagents started by a thread work even after a resume before main runs.
        approvals.withLock { if $0.ask == nil { $0.ask = update } }
        let threads = threads
        let queue = PromptQueue { [self] queuedText in
            await self.prepareThreadPrompt(queuedText, for: name, update: update)
        }
        let task = Task {
            self.keepAwake.turnStarted()
            defer { self.keepAwake.turnEnded() }
            let outcome = await self.driveThread(
                name,
                thread: thread,
                text: text,
                images: images,
                queue: queue,
                update: update
            )
            guard threads.owns(name, thread.recorder) else { return }
            update(.thread(id: name, .runEnded))
            let leftover = threads.ended(name, as: outcome)
            update(.runners(threads.runners))
            if outcome != .stopped, !threads.isQuitting, !threads.isHeldTogether(name), let next = leftover.first {
                self.runThread(name, next.text, images: next.images, update: update)
                for extra in leftover.dropFirst() { _ = threads.steer(name, with: extra.text, images: extra.images) }
                return
            }
            await self.settle(name, update: update)
        }
        threads.run(name, task: task, queue: queue)
        update(.runners(threads.runners))
    }

    /// Prepares one prompt for thread `name` through the same resource, skill-trust, task/note, forge and report pipeline as main.
    private func prepareThreadPrompt(
        _ text: String,
        for name: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async -> String {
        let laneUpdate: @Sendable (ConversationUpdate) -> Void = { update(.thread(id: name, $0)) }
        let trusted = attachingNewlyTrustedSkills(text, update: laneUpdate)
        let withResources = await mcp.attachResources(trusted)
        let withLists = lists.attachReferences(withResources)
        let withForge = await attachingForgeReferences(withLists, update: laneUpdate)
        return threads.attachReports(withForge, for: name)
    }

    /// Executes one turn of `thread` and returns its runner outcome.
    private func driveThread(
        _ name: String,
        thread: ThreadTable.Thread,
        text: String,
        images: [ImagePart],
        queue: PromptQueue,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async -> RunnerInfo.State {
        let isSubagent = threads.isSubagent(name)
        let laneUpdate: @Sendable (ConversationUpdate) -> Void = { update(.thread(id: name, $0)) }
        do {
            if !isSubagent {
                await refreshSettings(update: update)
                noticeUntrustedSkills(update: laneUpdate)
            }
            try await connectMCP(update: update)
            let prompt = await prepareThreadPrompt(text, for: name, update: update)
            let own = threads.thread(name)?.model
            let loop: AgentLoop
            if isSubagent {
                let built = try await subagentLoop(for: threads.subagentDefinition(name), parentModel: own)
                loop = built.loop
                laneUpdate(.labelVariants(built.model.statusLabelForms))
            } else {
                loop = try await threadLoop(model: own)
                try await routeThread(name, own: own, update: update)
            }
            let route = ApprovalRoute(
                send: laneUpdate,
                screen: update,
                waiting: { began in
                    self.threads.asking(name, began: began)
                    update(.runners(self.threads.runners))
                },
                session: thread.recorder
            )
            try await JobOwner.$current.withValue(name) {
                try await ApprovalRoute.$current.withValue(route) {
                    try await loop.run(prompt, images: images, in: thread.recorder, input: queue) { event in
                        if let spent = event.usage {
                            self.usage.withLock { $0.addBeside(spent) }
                            update(.status(self.usage.withLock { $0.compact }))
                        }
                        for shown in Self.updates(for: event) { laneUpdate(shown) }
                    }
                }
            }
            return .done
        } catch AgentError.cancelled {
            return .stopped
        } catch AgentError.promptBlocked(let reason) {
            laneUpdate(.notice(reason, isError: true))
            return .stopped
        } catch {
            laneUpdate(.notice("\(name) stopped: \(error)", isError: true))
            return .failed
        }
    }
}
