import Testing

@testable import AskTUI

@Suite("Transcript blocks deduplicate redundant exit, line-range, write/edit, job-end, and thread-merge footers")
struct TranscriptDisplayDeduplicationTests {
    @Test func `bash and ! blocks strip trailing [exit 0] and matching [exit N] while preserving real error lines`() {
        var transcript = Transcript()
        transcript.setToolsFoldedByDefault(false)
        transcript.startTool(name: "bash", summary: "", id: "b1", fullInput: "echo hello", command: ToolCommand())
        transcript.finishTool(.succeeded, output: "hello\n[exit 0]", id: "b1")
        #expect(
            transcript.items[0]
                == .tool(name: "bash", summary: "", status: .succeeded, output: "hello", fullInput: "echo hello")
        )

        transcript.startTool(name: "bash", summary: "", id: "b2", fullInput: "false", command: ToolCommand())
        transcript.finishTool(.failed("[exit 2]"), output: "fatal: bad revision\n[exit 2]", id: "b2")
        let rows = ScreenComposer.lines(in: transcript, at: 1, columns: 80)
        #expect(rows.first?.text.contains("[2] ✗") == true)
        #expect(rows.contains { $0.text.contains("fatal: bad revision") })
        #expect(!rows.contains { $0.text.contains("[exit 2]") })
    }

    @Test
    func `read promotes [lines X–Y of Z] into header, drops duplicate right-hand line count, and strips body footer`() {
        var transcript = Transcript()
        transcript.setToolsFoldedByDefault(false)
        transcript.startTool(name: "read", summary: "lines 10–12 · a.swift", id: "r1", path: "a.swift")
        transcript.finishTool(.succeeded, output: "let a = 1\nlet b = 2\nlet c = 3\n[lines 10–12 of 90]", id: "r1")
        let rows = ScreenComposer.lines(in: transcript, at: 0, columns: 80)
        let header = rows.first?.text ?? ""
        #expect(header.contains("read · lines 10–12 of 90 · a.swift"))
        #expect(!header.contains("3 lines") && !header.contains("4 lines"), "no duplicate line count on right")
        #expect(!rows.dropFirst().contains { $0.text.contains("[lines ") })
    }

    @Test func `write and edit suppress 1-line confirmation footers when content or diff is shown, but keep errors`() {
        var transcript = Transcript()
        transcript.setToolsFoldedByDefault(false)
        transcript.startTool(
            name: "write",
            summary: "12 B · a.txt",
            id: "w1",
            fullInput: "hello world\n",
            path: "a.txt"
        )
        transcript.finishTool(.succeeded, output: "Wrote 12 bytes to a.txt.", id: "w1")
        let writeRows = ScreenComposer.lines(in: transcript, at: 0, columns: 80)
        #expect(!writeRows.contains { $0.text.contains("Wrote 12 bytes") })

        transcript.startTool(
            name: "edit",
            summary: "exact replacement · a.txt",
            id: "e1",
            fullInput: "- old\n+ new",
            path: "a.txt"
        )
        transcript.finishTool(.failed("old_text not found"), output: "old_text not found in a.txt.", id: "e1")
        let errRows = ScreenComposer.lines(in: transcript, at: 1, columns: 80)
        #expect(errRows.contains { $0.text.contains("old_text not found") }, "error output is never suppressed")
    }

    @Test func `threadMerged strips leading prompt/title echo and failed jobEnded normalizes redundant failed word`() {
        var transcript = Transcript()
        transcript.setToolsFoldedByDefault(false)
        transcript.addThreadBlock(
            .threadMerged(
                id: "m1",
                name: "thread-1",
                prompt: "Audit Seatbelt rules",
                summary: "# Audit Seatbelt rules\n\nVerified 12 rules and locked down pasteboard."
            )
        )
        if case .tool(_, _, _, let body, _) = transcript.items[0] {
            #expect(body == "Verified 12 rules and locked down pasteboard.")
        } else {
            Issue.record("expected merged thread tool block")
        }

        let now = ContinuousClock.now
        transcript.startTool(name: "bash", summary: "run", id: "j1", fullInput: "make", command: ToolCommand())
        transcript.finishTool(.succeeded, output: "starting", id: "j1", backgroundJob: "job-1")
        transcript.updateJob(
            JobUpdate(
                id: "job-1",
                label: "#7a2f",
                output: "starting\nboom\n[exit 7]",
                status: .failed("[exit 7]"),
                startedAt: now,
                endedAt: now + .seconds(3),
                lines: 2,
                ending: "failed"
            )
        )
        #expect(transcript.items.last == .jobEnded(label: "[#7a2f] ended", status: .failed("[exit 7]"), lines: 2))
    }
}
