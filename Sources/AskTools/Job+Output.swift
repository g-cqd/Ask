internal import Darwin
internal import Synchronization

/// Reading unread output, status, and cleaning up a `Job`'s output file.
extension Job {
    /// The output the model has not seen yet, which counts as seen from now on.
    func takeOutput() -> String {
        state.withLock { state in
            let text = state.unread.text
            state.unread = OutputBuffer(keeping: keeping)
            return text
        }
    }

    public var status: JobStatus { state.withLock { $0.status } }
    /// When it last wrote output; nil before it has.
    public var lastOutputAt: ContinuousClock.Instant? { state.withLock { $0.lastOutputAt } }

    /// Every byte and line the command printed, for deciding whether its file is worth keeping.
    var printed: (bytes: Int, lines: Int) { state.withLock { ($0.totalBytes, $0.totalLines) } }

    /// Removes the output file: for a command whose result already held all of it.
    func discardFile() {
        guard let outputPath, !state.withLock({ $0.backgrounded }) else { return }
        _ = unlink(outputPath)
    }
}
