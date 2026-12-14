import TerminalKitCodecs
import TerminalKitInput
import Testing

@testable import AskTUI

/// A thread's lane is a conversation as main is (owner, 2026-11-26): while its thread works, Esc and Ctrl+C interrupt it with main's
/// confirmation, Ctrl+B sends what it waits on to the background, and Esc goes back to main once it is idle or main waits for an answer.
@Suite("Esc, Ctrl+C and Ctrl+B act on a working thread in its lane as on main's turn")
struct ThreadLaneKeysTests {
    private func runner(_ state: RunnerInfo.State) -> RunnerInfo {
        RunnerInfo(name: "thread-1", detail: "look", id: "thread-1", kind: .agent, state: state)
    }

    private func inLane(_ state: RunnerInfo.State = .running) -> ScreenController {
        var options = ScreenOptions.legacy
        options.threadQuestions = .lane
        options.abortTurnRequiresConfirmation = true
        options.escapeInterruptRequiresConfirmation = true
        var controller = ScreenController(label: "m", options: options)
        controller.setScreenRows(30)
        _ = controller.handle(.runners([runner(state)]))
        _ = controller.enterLane(runner(state))
        return controller
    }

    private func press(_ code: UInt32, _ controller: inout ScreenController) -> [ScreenController.Effect] {
        controller.handle(.key(KeyEvent(keyCode: code)), pageRows: 30)
    }

    @Test func `Esc twice stops the working thread and keeps its lane`() {
        var controller = inLane()
        #expect(press(0x1B, &controller).contains { if case .armQuitTimer = $0 { true } else { false } })
        #expect(controller.state.lane?.id == "thread-1")
        #expect(press(0x1B, &controller) == [.stopThread(id: "thread-1")])
    }

    @Test func `Ctrl+C asks for the same confirmation as main's turn`() {
        var controller = inLane()
        #expect(!press(0x03, &controller).contains(.stopThread(id: "thread-1")))
        #expect(press(0x03, &controller) == [.stopThread(id: "thread-1")])
    }

    @Test
    func `Esc in an idle thread's lane arms leaving on the first press, disarms on typing, and leaves on the second`() {
        var controller = inLane(.done)
        let first = press(0x1B, &controller)
        #expect(controller.state.lane?.id == "thread-1", "first Esc stays in the thread lane")
        #expect(first.contains { if case .armQuitTimer = $0 { true } else { false } })
        #expect(ScreenComposer.status(for: controller.state).line.text.contains("Esc again"))

        _ = press(0x61, &controller)
        #expect(controller.state.leaveLaneArmedAt == nil, "typing disarms the leave window")
        #expect(controller.state.lane?.id == "thread-1")

        _ = press(0x1B, &controller)
        _ = press(0x1B, &controller)
        #expect(controller.state.lane == nil, "confirming second Esc leaves to main")
    }

    @Test func `Esc goes back to main when main waits for an answer`() {
        var controller = inLane()
        _ = controller.onMain { $0.ask(id: 3, question: "main asks. Allow it?") }
        _ = press(0x1B, &controller)
        #expect(controller.state.lane == nil && controller.state.pendingApproval?.id == 3)
    }

    @Test func `Ctrl+B sends the thread's running command to the background`() {
        var controller = inLane()
        _ = controller.handle(
            .thread(id: "thread-1", .toolStarted(name: "bash", summary: "sleep", id: "c", command: ToolCommand()))
        )
        #expect(press(0x02, &controller) == [.sendThreadCommandToBackground(id: "thread-1")])
    }

    @Test func `Ctrl+B ends main's wait on a job`() {
        var controller = ScreenController(label: "m", commands: [])
        _ = controller.handle(.paste("go"), pageRows: 10)
        _ = controller.handle(.key(KeyEvent(keyCode: Key.enter.rawValue)), pageRows: 10)
        controller.handle(.toolStarted(name: "job", summary: "wait job-1", id: "w"))
        #expect(press(0x02, &controller) == [.sendCommandToBackground])
    }

    @Test func `Esc from a job owned by a thread returns to the parent thread, then to main`() {
        let thread = RunnerInfo(name: "thread-1", detail: "work", id: "thread-1", kind: .agent, state: .done)
        let job = RunnerInfo(
            name: "job-1",
            detail: "swift test",
            id: "job-1",
            parentID: "thread-1",
            kind: .job,
            state: .running
        )
        var controller = ScreenController(label: "m", options: .legacy)
        controller.setScreenRows(30)
        _ = controller.handle(.runners([thread, job]))
        _ = controller.enterLane(thread)
        _ = controller.enterLane(job)
        #expect(controller.state.lane?.id == "job-1")
        _ = press(0x1B, &controller)
        #expect(controller.state.lane?.id == "thread-1", "Esc from a thread's job returns to the parent thread")
        _ = press(0x1B, &controller)
        #expect(controller.state.lane?.id == "thread-1", "first Esc in idle parent thread arms leaving")
        _ = press(0x1B, &controller)
        #expect(controller.state.lane == nil, "confirming second Esc leaves the idle thread back to main")
    }

    @Test func `auto-return when a thread's focused job ends goes back to the parent thread`() {
        let thread = RunnerInfo(name: "thread-1", detail: "work", id: "thread-1", kind: .agent, state: .running)
        let job = RunnerInfo(
            name: "job-1",
            detail: "swift test",
            id: "job-1",
            parentID: "thread-1",
            kind: .job,
            state: .running
        )
        var controller = ScreenController(label: "m", options: .legacy)
        controller.setScreenRows(30)
        _ = controller.handle(.runners([thread, job]))
        _ = controller.enterLane(job)
        #expect(controller.state.lane?.id == "job-1")
        _ = controller.handle(.runners([thread]))
        #expect(controller.state.lane?.id == "thread-1")
    }
}
