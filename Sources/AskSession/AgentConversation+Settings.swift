internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import AskTools

/// The settings in force, read again when they may have changed.
extension AgentConversation {
    /// Reads the configuration again and, when it changed, tells the screen what changed. The loop is rebuilt on the next use, and
    /// a turn running takes it on its next request (roadmap 0113).
    func refreshSettings(
        update: @Sendable (ConversationUpdate) -> Void,
        noticeUpdate: (@Sendable (ConversationUpdate) -> Void)? = nil
    ) async {
        let fresh: RunSettings
        do {
            fresh = try await source.load()
        } catch {
            let text = "Configuration not reloaded: \(error). Keeping the previous settings."
            let isNew: Bool = current.withLock { current in
                defer { current.shownError = text }
                return current.shownError != text
            }
            if isNew {
                let notice = ConversationUpdate.notice(text, isError: true)
                if let noticeUpdate { noticeUpdate(notice) } else { update(notice) }
            }
            return
        }
        let (effective, updates, handOver): (RunSettings, [ConversationUpdate], Bool) = current.withLock { current in
            current.shownError = nil
            let effective = fresh.preservingKnownLimits(from: current.settings)
            let updates = effective.updates(replacing: current.settings)
            let changed = effective.differs(from: current.settings)
            if changed {
                current.loop = nil
                current.threadLoop = nil
                current.subagentLoops = [:]
            }
            current.settings = effective
            return (effective, updates, changed && current.turnRunning)
        }
        keepAwake.use(effective.configuration.keepAwake.value, display: effective.configuration.keepDisplayAwake.value)
        jobs.keepFinished = effective.configuration.jobs.value.limit
        for item in updates { update(item) }
        // A turn running takes the change on its next request (roadmap 0113).
        if handOver {
            do { handover.offer(try agentLoop()) } catch { report(error, to: update) }
        }
        update(contextUpdate())
        if !updates.isEmpty { publishPeerMetadata() }
    }
}
