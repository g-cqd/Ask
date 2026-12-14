import TerminalKitCodecs
import TerminalKitInput
import Testing

@testable import AskTUI

/// Owner, 2026-11-26: `/model` in a thread's lane is the thread's, and its lane's status line names the model that answers there,
/// while main's keeps its own.
@Suite("A thread's lane chooses and names its own model")
struct ThreadModelLaneTests {
    private let thread = RunnerInfo(name: "thread-1", detail: "look", id: "thread-1", kind: .agent)

    private func controller() -> ScreenController {
        var controller = ScreenController(label: "main-model", options: .legacy)
        controller.setScreenRows(30)
        _ = controller.handle(.runners([thread]))
        return controller
    }

    @Test func `/model in a thread's lane goes to the thread`() {
        var controller = controller()
        _ = controller.enterLane(thread)
        _ = controller.handle(.paste("/model fast-model"), pageRows: 30)
        let effects = controller.handle(.key(KeyEvent(keyCode: Key.enter.rawValue)), pageRows: 30)
        #expect(effects == [.threadModel(id: "thread-1", arguments: "fast-model")])
        #expect(controller.state.lane?.id == "thread-1", "the lane stays")
    }

    @Test func `the thread's model is named in its lane, and main's outside it`() {
        var controller = controller()
        _ = controller.handle(.thread(id: "thread-1", .label("fast-model")))
        #expect(controller.state.label == "main-model")
        let main = ScreenComposer.segments(for: controller.state, input: "").flatMap(\.forms)
        #expect(main.contains("main-model") && !main.contains("fast-model"))
        _ = controller.enterLane(thread)
        let lane = ScreenComposer.segments(for: controller.state, input: "").flatMap(\.forms)
        #expect(lane.contains("fast-model") && !lane.contains("main-model"))
    }

    @Test func `a job lane opened from or owned by a thread shows the parent thread's model and context, not main's`() {
        var controller = ScreenController(label: "main-model", options: .legacy)
        controller.setScreenRows(30)
        let childJob = RunnerInfo(
            name: "job-1",
            detail: "swift test",
            id: "job-1",
            parentID: "thread-1"
        )
        let mainJob = RunnerInfo(name: "job-2", detail: "ls", id: "job-2")
        _ = controller.handle(.runners([thread, childJob, mainJob]))
        _ = controller.handle(.context("80%/1.0M", used: 800_000, size: 1_000_000))
        _ = controller.handle(.thread(id: "thread-1", .label("thread-fast-model")))
        _ = controller.handle(.thread(id: "thread-1", .context("12%/200k", used: 24_000, size: 200_000)))

        // Entering childJob directly from main still resolves parentID == "thread-1"
        _ = controller.enterLane(childJob)
        let jobFromMain = ScreenComposer.segments(for: controller.state, input: "").flatMap(\.forms)
        #expect(jobFromMain.contains("thread-fast-model") && !jobFromMain.contains("main-model"))
        #expect(jobFromMain.contains("12%/200k") && !jobFromMain.contains("80%/1.0M"))

        // Entering thread-1 shows thread-1's own context (never main's 80%/1.0M)
        _ = controller.enterLane(thread)
        let inThread = ScreenComposer.segments(for: controller.state, input: "").flatMap(\.forms)
        #expect(inThread.contains("12%/200k") && !inThread.contains("80%/1.0M"))

        // Entering main's own job shows main's model & context
        controller.leaveLane()
        _ = controller.enterLane(mainJob)
        let inMainJob = ScreenComposer.segments(for: controller.state, input: "").flatMap(\.forms)
        #expect(inMainJob.contains("main-model") && !inMainJob.contains("thread-fast-model"))
        #expect(inMainJob.contains("80%/1.0M"))
    }
}
