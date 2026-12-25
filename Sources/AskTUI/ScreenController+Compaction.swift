/// A compaction as a block of the conversation (roadmap 0105): a tool-style block, so it has the spinner, the time, the status, the fold and
/// the text it opens onto without a second implementation.
extension ScreenController {
    static let compactionBlock = "compaction"

    /// What the status bar and the conversation say about work that is not a turn: a compaction under way or ended, and a lost connection.
    mutating func applyBackgroundWork(_ update: ConversationUpdate) {
        let now = ContinuousClock.now
        state.statusNow = now
        switch update {
            case .compacting(let active):
                state.compacting = active
                if active { startCompactionBlock() }
            case .compactionFinished(let status, let text, let tokens):
                finishCompactionBlock(status, text: text, tokens: tokens)
            case .reconnecting(let waiting):
                state.reconnecting = waiting
                if waiting {
                    state.waitingForNetwork = false
                    state.connectionPhase = .idle
                } else if case .retrying = state.connectionPhase {
                    state.connectionPhase = .idle
                }
            case .waitingForNetwork:
                state.waitingForNetwork = true
                if case .offline = state.connectionPhase { break }
                state.connectionPhase = .idle
            case .connectionStatus(let status):
                applyConnectionStatus(status, at: now)
            case .connectingMCP(let waiting): state.connectingMCP = waiting
            default: break
        }
    }

    /// Updates the structured connection phase and legacy boolean flags (`reconnecting` / `waitingForNetwork`).
    mutating func applyConnectionStatus(_ status: ConnectionStatusUpdate, at now: ContinuousClock.Instant = .now) {
        state.statusNow = now
        switch status {
            case .connecting(let attempt, let total, let reason):
                state.waitingForNetwork = false
                state.reconnecting = attempt > 1
                state.connectionPhase = .connecting(attempt: attempt, of: total, since: now, reason: reason)
            case .active:
                state.reconnecting = false
                state.waitingForNetwork = false
                state.connectionPhase = .streaming(lastActivity: now)
            case .retrying(let attempt, let total, let delay, let reason):
                state.reconnecting = true
                state.waitingForNetwork = false
                state.connectionPhase = .retrying(
                    attempt: attempt,
                    of: total,
                    retryAt: now.advanced(by: delay),
                    delay: delay,
                    reason: reason
                )
            case .offline(let reason):
                state.waitingForNetwork = true
                state.reconnecting = false
                state.connectionPhase = .offline(since: now, reason: reason)
            case .networkRestored(let attempt, let total):
                state.waitingForNetwork = false
                state.reconnecting = true
                state.connectionPhase = .networkRestored(attempt: attempt, of: total, since: now)
        }
    }

    /// The model answers again: whatever the status bar said about waiting for it is over.
    mutating func modelIsBack() {
        let now = ContinuousClock.now
        state.statusNow = now
        state.reconnecting = false
        state.waitingForNetwork = false
        state.connectionPhase = state.running ? .streaming(lastActivity: now) : .idle
    }

    mutating func startCompactionBlock() {
        state.transcript.startTool(name: "compaction", summary: "earlier messages", id: Self.compactionBlock)
        state.transcript.markSummary(id: Self.compactionBlock)
    }

    /// Ends the running compaction block with `text`, the summary or the reason; when none was started, adds one that is already done.
    /// `tokens`, when given, takes the header's place: what was summarised into what (roadmap 0176).
    mutating func finishCompactionBlock(_ status: Transcript.ToolStatus, text: String, tokens: String? = nil) {
        if !state.compacting { startCompactionBlock() }
        state.compacting = false
        if let tokens { state.transcript.renameTool(summary: tokens, id: Self.compactionBlock) }
        state.transcript.finishTool(status, output: text, id: Self.compactionBlock)
    }
}
