internal import AemiKernel
internal import AskAgentCore

extension Job {
    /// Keep the background job's file available after `job` consumes its model-facing result.
    func markBackgrounded() { state.withLock { $0.backgrounded = true } }

    func snapshot(output: String?) -> JobSnapshot {
        state.withLock { state in
            let slice =
                state.totalBytes > state.recent.count
                ? UTF8Cut.droppingPartialStart(state.recent[...]) : state.recent[...]
            let tail = String(decoding: slice, as: UTF8.self)
            let note = state.totalBytes > state.recent.count ? "… earlier output not shown\n" : ""
            let lines = state.totalLines + (state.recent.last.map { $0 == 0x0A ? 0 : 1 } ?? 0)
            return JobSnapshot(
                id: id,
                output: output ?? note + tail,
                status: state.status,
                startedAt: startedAt,
                endedAt: state.endedAt,
                lines: lines,
                displayID: displayID
            )
        }
    }
}
