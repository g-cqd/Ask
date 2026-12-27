internal import TerminalKitCodecs
internal import TerminalKitInput
internal import Testing

@testable import AskTUI

/// Regression tests proving scroll position stays pinned across parallel tool updates,
/// streaming above queued messages, multi-block batch appends, updates strictly above
/// the viewport, and focused thread lanes.
@Suite("Scroll position holds across parallel tools, queued streaming, batches, and thread lanes")
struct ViewHoldPreservationTests {
    private static let plainOptions = ScreenOptions(
        foldTools: false,
        markdown: false,
        prompt: "ask> ",
        tint: false,
        separator: false,
        padding: false
    )

    private func makeRig(lines: [String]) -> PointerRig {
        PointerRig(columns: 44, rows: 12, options: Self.plainOptions, lines: lines)
    }

    private func makeScrolledRig(lines: Int = 30) -> PointerRig {
        var rig = makeRig(lines: (1 ... lines).map { "line \($0)" })
        rig.mouse(.scrollUp, .press, row: 3, col: 3)
        return rig
    }

    private func transcript(_ rig: PointerRig) -> [String] {
        (0 ..< rig.controller.frame.transcriptRows).map { rig.text(row: $0) }
    }

    @Test func `parallel earlier tool finishing below the viewport holds the scroll position`() {
        var rig = makeScrolledRig()
        _ = rig.controller.handle(.toolStarted(name: "bash", summary: "first", id: "t1"))
        _ = rig.controller.handle(.toolStarted(name: "bash", summary: "second", id: "t2"))
        _ = rig.controller.handle(.toolStarted(name: "bash", summary: "third", id: "t3"))
        rig.draw()
        let before = transcript(rig)
        let scrollBefore = rig.controller.state.scrollback

        // First tool (not the last item!) finishes and expands by several lines.
        _ = rig.controller.handle(.toolFinished(.succeeded, output: "row 1\nrow 2\nrow 3\nrow 4", id: "t1"))
        rig.draw()

        #expect(transcript(rig) == before)
        #expect(rig.controller.state.scrollback > scrollBefore)
    }

    @Test func `streaming into an assistant or thinking block above a queued message holds the scroll position`() {
        var rig = makeScrolledRig()
        _ = rig.controller.handle(.assistantText("Answer line 1"))
        rig.controller.state.running = true
        rig.controller.state.transcript.addQueued("follow-up prompt")
        rig.draw()
        let before = transcript(rig)
        let scrollBefore = rig.controller.state.scrollback

        _ = rig.controller.handle(.assistantText("\nAnswer line 2\nAnswer line 3\nAnswer line 4"))
        rig.draw()

        #expect(transcript(rig) == before)
        #expect(rig.controller.state.scrollback == scrollBefore + 3)
    }

    @Test func `appending multiple blocks in one batch holds the scroll position`() {
        var rig = makeScrolledRig()
        rig.draw()
        let before = transcript(rig)
        let scrollBefore = rig.controller.state.scrollback

        _ = rig.controller.handle(
            .batch([
                .notice("notice one", isError: false),
                .assistantText("reply line 1\nreply line 2"),
                .toolStarted(name: "read", summary: "Package.swift", id: "r1"),
                .toolFinished(.succeeded, output: "out 1\nout 2", id: "r1")
            ])
        )
        rig.draw()

        #expect(transcript(rig) == before)
        #expect(rig.controller.state.scrollback > scrollBefore)
    }

    @Test func `a focused thread lane preserves its scroll position when blocks or text arrive`() {
        var rig = makeRig(lines: ["main 1", "main 2"])
        let runner = RunnerInfo(name: "thread-1", detail: "work", id: "thread-1", kind: .agent)
        _ = rig.controller.handle(.runners([runner]))
        _ = rig.controller.enterLane(runner)
        for i in 1 ... 25 {
            _ = rig.controller.handle(.thread(id: "thread-1", .notice("t-line \(i)", isError: false)))
        }
        rig.draw()
        rig.mouse(.scrollUp, .press, row: 3, col: 3)
        rig.draw()

        let before = transcript(rig)
        let scrollBefore = rig.controller.state.scrollback
        #expect(scrollBefore > 0)

        _ = rig.controller.handle(.thread(id: "thread-1", .assistantText("stream 1\nstream 2\nstream 3")))
        _ = rig.controller.handle(.thread(id: "thread-1", .toolStarted(name: "bash", summary: "ls", id: "tt1")))
        _ = rig.controller.handle(.thread(id: "thread-1", .toolFinished(.succeeded, output: "a\nb", id: "tt1")))
        rig.draw()

        #expect(transcript(rig) == before)
        #expect(rig.controller.state.scrollback > scrollBefore)
    }

    @Test func `updating an earlier background job strictly above the viewport does not shift the visible rows`() {
        var rig = makeRig(lines: [])
        _ = rig.controller.handle(.toolStarted(name: "bash", summary: "sleep", id: "bg"))
        _ = rig.controller.handle(.toolFinished(.running, output: "", id: "bg", backgroundJob: "job-1"))
        for i in 1 ... 30 {
            _ = rig.controller.handle(.notice("line \(i)", isError: false))
        }
        rig.draw()
        rig.mouse(.scrollUp, .press, row: 3, col: 3)
        rig.draw()

        let before = transcript(rig)
        let scrollBefore = rig.controller.state.scrollback
        #expect(scrollBefore > 0)

        // Job output updates block 0, which is strictly above the visible rows (~lines 18..27).
        let job = JobUpdate(id: "job-1", label: "#1", output: "bg 1\nbg 2\nbg 3", status: .running, startedAt: .now)
        _ = rig.controller.handle(.jobOutput(job))
        rig.draw()

        #expect(transcript(rig) == before)
        #expect(rig.controller.state.scrollback == scrollBefore)
    }

    @Test func `progress, shimmer, and thread-lane gating distinguish idle vs active lanes and frame ticks`() {
        var controller = ScreenController(label: "m", commands: [])
        controller.state.transcript.shimmer = true
        #expect(!controller.hasLiveProgress)
        #expect(!controller.isShimmering)

        // Entering an idle thread lane keeps hasLiveProgress false and ignores updates for another thread.
        let r1 = RunnerInfo(name: "t1", detail: "one", id: "t1", kind: .agent, state: .done)
        let r2 = RunnerInfo(name: "t2", detail: "two", id: "t2", kind: .agent, state: .done)
        _ = controller.handle(.runners([r1, r2]))
        _ = controller.enterLane(r1)
        #expect(!controller.hasLiveProgress)
        _ = controller.handle(.thread(id: "t1", .compacting(false)))
        #expect(controller.state.transcript.items.isEmpty)
        _ = controller.handle(.thread(id: "t2", .assistantText("other thread")))
        #expect(controller.state.transcript.items.isEmpty)
        #expect(controller.state.threads["t2"]?.transcript.items == [.assistant("other thread")])

        // advanceProgress only increments statusFrame when advancingFrames is true.
        let frameBefore = controller.state.statusFrame
        controller.advanceProgress(advancingFrames: false)
        #expect(controller.state.statusFrame == frameBefore)
        controller.advanceProgress(advancingFrames: true)
        #expect(controller.state.statusFrame == frameBefore + 1)
    }
}
