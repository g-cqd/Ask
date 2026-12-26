import TerminalKitCodecs
import TerminalKitInput
import Testing

@testable import AskTUI

/// Owner, 2026-11-26: a message sent while the model writes never cuts its reply in two; it shows where the model took it, and where
/// it was queued a gray line says so. One taken before anything came after it stays where it was typed.
@Suite("A queued message never slices a reply, and shows where the model took it")
struct QueuedPlacementTests {
    private func running() -> ScreenController {
        var controller = ScreenController(label: "m", commands: [])
        controller.setScreenRows(30)
        _ = controller.handle(.paste("start"), pageRows: 30)
        _ = controller.handle(.key(KeyEvent(keyCode: Key.enter.rawValue)), pageRows: 30)
        return controller
    }

    private func send(_ text: String, _ controller: inout ScreenController) {
        _ = controller.handle(.paste(text), pageRows: 30)
        _ = controller.handle(.key(KeyEvent(keyCode: Key.enter.rawValue)), pageRows: 30)
    }

    @Test func `the reply goes on in one block above a message queued meanwhile`() {
        var controller = running()
        _ = controller.handle(.assistantText("The first half"))
        send("steer", &controller)
        _ = controller.handle(.assistantText(" and the second half."))
        let items = controller.state.transcript.items
        #expect(items.suffix(2) == [.assistant("The first half and the second half."), .queued("steer")])
    }

    @Test func `taken after more came, it shows at the end, and a gray line stays where it was queued`() {
        var controller = running()
        _ = controller.handle(.assistantText("Working"))
        send("steer", &controller)
        controller.handle(.toolStarted(name: "read", summary: "a.swift", id: "r"))
        controller.handle(.toolFinished(.succeeded, output: "x", id: "r"))
        _ = controller.handle(.promptAccepted(id: 0, text: "steer"))
        let items = controller.state.transcript.items
        #expect(items.last == .user("steer"))
        #expect(items.contains(.notice("Queued here, sent below: steer", isError: false)))
        #expect(!items.contains(.queued("steer")))
    }

    @Test func `taken before anything came after it, it stays where it was typed`() {
        var controller = running()
        _ = controller.handle(.assistantText("Working"))
        send("one", &controller)
        send("two", &controller)
        _ = controller.handle(.promptAccepted(id: 0, text: "one"))
        _ = controller.handle(.promptAccepted(id: 1, text: "two"))
        let items = controller.state.transcript.items
        #expect(items.suffix(3) == [.assistant("Working"), .user("one"), .user("two")])
    }

    @Test func `sending a message while the model is thinking never cuts the chain of thought or drops its clock`() {
        var controller = running()
        _ = controller.handle(.thinkingText("First part of reasoning"))
        let thinkingIndex = controller.state.transcript.items.count - 1
        #expect(controller.state.transcript.progress[thinkingIndex]?.ended == nil)

        send("also check edge cases", &controller)
        #expect(controller.state.transcript.progress[thinkingIndex]?.ended == nil, "queueing must not end thinking")

        _ = controller.handle(.thinkingText(" and the second part."))
        let items = controller.state.transcript.items
        #expect(
            items.suffix(2)
                == [.thinking("First part of reasoning and the second part."), .queued("also check edge cases")]
        )
        #expect(
            controller.state.transcript.progress[thinkingIndex] != nil
                && controller.state.transcript.progress[thinkingIndex]?.ended == nil,
            "streaming above a queued message must keep the thinking block's live clock intact"
        )

        // When the model finishes thinking and starts answering, the thinking block above `.queued` finishes cleanly.
        _ = controller.handle(.assistantText("Here is the answer."))
        #expect(controller.state.transcript.progress[thinkingIndex]?.ended != nil)

        // When the loop accepts the queued prompt at the turn boundary, it moves cleanly below the answer.
        _ = controller.handle(.promptAccepted(id: 0, text: "also check edge cases"))
        #expect(controller.state.transcript.items.last == .user("also check edge cases"))
        #expect(
            controller.state.transcript.items.contains(
                .notice("Queued here, sent below: also check edge cases", isError: false)
            )
        )
    }

    @Test func `empty thinking block above a queued message hides cleanly without shifting queued indices`() {
        var controller = running()
        _ = controller.handle(.thinkingText("   "))
        send("queued while starting", &controller)
        _ = controller.handle(.assistantText("Direct answer."))
        _ = controller.handle(.promptAccepted(id: 0, text: "queued while starting"))

        let items = controller.state.transcript.items
        #expect(!items.contains(where: { if case .thinking = $0 { true } else { false } }))
        #expect(items.last == .user("queued while starting"))
        #expect(!controller.state.transcript.hasLiveProgress)
    }

    @Test func `interrupting while thinking with a queued message below still marks the thinking block interrupted`() {
        var controller = running()
        _ = controller.handle(.thinkingText("Halfway through"))
        send("queued", &controller)
        controller.state.transcript.interruptRunning()

        #expect(
            controller.state.transcript.items.contains(
                .notice(Transcript.stoppedWhileThinking, isError: false)
            )
        )
        #expect(!controller.state.transcript.items.contains(where: { if case .thinking = $0 { true } else { false } }))
    }

    @Test func `sending a message in a running thread lane queues it without cutting the thread's chain of thought`() {
        let runner = RunnerInfo(name: "thread-1", detail: "audit", id: "thread-1", kind: .agent)
        var controller = ScreenController(label: "m", commands: [])
        controller.setScreenRows(30)
        _ = controller.handle(.runners([runner]))
        _ = controller.enterLane(runner)
        _ = controller.handle(.thread(id: "thread-1", .thinkingText("Thread thought 1")))
        send("check tests too", &controller)
        _ = controller.handle(.thread(id: "thread-1", .thinkingText(" + thought 2")))

        #expect(
            controller.state.transcript.items
                == [.thinking("Thread thought 1 + thought 2"), .queued("check tests too")]
        )
        #expect(controller.state.transcript.progress[0]?.ended == nil)

        _ = controller.handle(.thread(id: "thread-1", .assistantText("Thread reply")))
        #expect(controller.state.transcript.progress[0]?.ended != nil)

        _ = controller.handle(.thread(id: "thread-1", .promptAccepted(id: 0, text: "check tests too")))
        #expect(controller.state.transcript.items.last == .user("check tests too"))
        #expect(
            controller.state.transcript.items.contains(
                .notice("Queued here, sent below: check tests too", isError: false)
            )
        )
    }
}
