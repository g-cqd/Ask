internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskTUI

extension AgentConversation {
    /// Builds the status update for the current live context window occupancy, accounting for post-response `ContextClearing`,
    /// compactions, and mid-session model switches.
    func contextUpdate() -> ConversationUpdate {
        let (model, compactAt) = current.withLock {
            ($0.settings.model, $0.settings.configuration.compactAt.value)
        }
        let window = model.contextWindow
        let activeContext = session.withLock { $0?.tree.context() ?? [] }
        let used: Int?
        if let estimated = ContextOccupancy.estimate(
            activeContext,
            contextWindow: window,
            maxOutputTokens: model.maxOutputTokens,
            requestedCompactAt: compactAt.tokens(window: window)
        ) {
            used = estimated
        } else {
            used = usage.withLock { $0.contextTokens }
        }
        let text = UsageTotals.formatContextStatus(used: used, limit: window)
        return .context(text, used: used, size: window)
    }

    /// Builds the status update for thread `name`'s own live context window occupancy.
    func threadContextUpdate(for name: String, model: ResolvedModel? = nil) async -> ConversationUpdate? {
        guard let thread = threads.thread(name) else { return nil }
        let resolved: ResolvedModel
        if let model {
            resolved = model
        } else {
            resolved = await threadResolvedModel(thread.model)
        }
        let compactAt = current.withLock { $0.settings.configuration.compactAt.value }
        let window = resolved.contextWindow
        let activeContext = thread.recorder?.tree.context() ?? []
        let used = ContextOccupancy.estimate(
            activeContext,
            contextWindow: window,
            maxOutputTokens: resolved.maxOutputTokens,
            requestedCompactAt: compactAt.tokens(window: window)
        )
        let text = UsageTotals.formatContextStatus(used: used, limit: window)
        return .context(text, used: used, size: window)
    }

    /// Keep spend cumulative, but occupancy belongs to one response, never the sum of requests.
    func recordUsage(_ event: AgentEvent) {
        guard let spent = event.usage else { return }
        let compacted: Bool
        if case .compacted = event { compacted = true } else { compacted = false }
        usage.withLock { $0.add(spent, isCompaction: compacted) }
    }
}
