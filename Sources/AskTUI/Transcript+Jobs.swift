extension Transcript {
    /// Replace only the originating tool, never the newest unrelated tool. Fold choices remain keyed to its index.
    mutating func updateJob(_ job: JobUpdate, at instant: ContinuousClock.Instant = .now) {
        guard let index = jobBlocks[job.id], !completedJobs.contains(job.id),
            case .tool(let name, let summary, _, _, let input) = items[index]
        else { return }
        let prefix = "[\(job.label)] "
        let title = summary.hasPrefix(prefix) ? summary : prefix + summary
        let cleaned = TranscriptDisplayDeduplication.sanitize(
            toolName: name,
            summary: title,
            status: job.status,
            input: input,
            keptOutput: keep(job.output, at: index)
        )
        items[index] = .tool(
            name: name,
            summary: cleaned.updatedSummary ?? title,
            status: job.status,
            output: cleaned.output,
            fullInput: input
        )
        var clock = BlockProgress(at: job.startedAt, spinner: progress[index]?.spinner ?? spinnerStyle)
        clock.sampled = instant
        clock.ended = job.endedAt
        clock.frame = progress[index]?.frame ?? 0
        progress[index] = clock
        revisions[index] = bump()
        guard job.status != .running else { return }
        clock.ended = job.endedAt ?? instant
        progress[index] = clock
        completedJobs.insert(job.id)
        let label = Self.jobEndingLabel(job)
        append(.jobEnded(label: label, status: job.status, lines: job.lines))
        progress[items.count - 1] = clock
    }

    private static func jobEndingLabel(_ job: JobUpdate) -> String {
        // When `job.ending` is `"failed"` and the right-hand status badge already renders `[N] ✗` or `✗`,
        // normalize to `"[#id] ended"` instead of repeating failure on both sides.
        if job.ending == "failed", case .failed(let reason) = job.status,
            reason.hasPrefix("[exit ") && reason.hasSuffix("]")
        {
            return "[\(job.label)] ended"
        }
        return "[\(job.label)] \(job.ending)"
    }
}
