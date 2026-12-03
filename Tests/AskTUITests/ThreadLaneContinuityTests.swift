import TerminalKitCodecs
import TerminalKitInput
import Testing

@testable import AskTUI

/// Regression tests for thread lane prompt submission, approval Ctrl+C routing, and session switch cleanup.
@Suite("Thread lanes expand continue words, open /model picker, route approval Ctrl+C, and clear on session switch")
struct ThreadLaneContinuityTests {
    private let thread = RunnerInfo(name: "thread-1", detail: "look", id: "thread-1", kind: .agent)

    private func controller() -> ScreenController {
        var controller = ScreenController(
            label: "main-model",
            commands: [
                SlashCommand(name: "model", summary: "Choose a model.", takesChoices: true),
                SlashCommand(name: "continue", summary: "Continue where stopped.")
            ],
            options: .legacy
        )
        controller.setScreenRows(30)
        _ = controller.handle(.runners([thread]))
        return controller
    }

    private func type(_ text: String, into controller: inout ScreenController) -> [ScreenController.Effect] {
        var effects: [ScreenController.Effect] = []
        for scalar in text.unicodeScalars {
            effects += controller.handle(.key(KeyEvent(keyCode: scalar.value)), pageRows: 30)
        }
        return effects + controller.handle(.key(KeyEvent(keyCode: Key.enter.rawValue)), pageRows: 30)
    }

    @Test func `bare continue words and /continue in a thread lane expand and stay in the thread`() {
        for word in ["resume", "continue", "go ahead", "go", "/continue"] {
            var screen = controller()
            _ = screen.enterLane(thread)
            let effects = type(word, into: &screen)
            #expect(effects.contains(.sendToThread(id: "thread-1", text: ScreenController.continueText)), "\(word)")
            #expect(screen.state.lane?.id == "thread-1", "\(word) must keep the thread lane")
        }
        var withExtra = controller()
        _ = withExtra.enterLane(thread)
        let extraEffects = type("/continue check tests", into: &withExtra)
        #expect(
            extraEffects.contains(
                .sendToThread(id: "thread-1", text: ScreenController.continueText + " check tests")
            )
        )
        #expect(withExtra.state.lane?.id == "thread-1")
    }

    @Test func `bare /model in a thread lane opens the model picker instead of bypassing it`() {
        var screen = controller()
        _ = screen.enterLane(thread)
        _ = screen.handle(
            .choices(command: "model", rows: [ChoiceRow(label: "claude-a", arguments: "claude-a")])
        )
        let effects = type("/model", into: &screen)
        #expect(screen.state.lane?.id == "thread-1")
        #expect(screen.state.editor.text == "/model ")
        #expect(screen.state.picker != nil)
        #expect(!effects.contains { if case .threadModel = $0 { true } else { false } })
    }

    @Test func `Ctrl+C on a thread's approval denies it and stops that thread, never main`() {
        var inLane = controller()
        _ = inLane.enterLane(thread)
        _ = inLane.handle(.thread(id: "thread-1", .askApproval(id: 9, question: "write asks. Allow it?")))
        let laneEffects = inLane.handle(.key(KeyEvent(keyCode: 0x03)), pageRows: 30)
        #expect(laneEffects == [.answerApproval(id: 9, .deny), .stopThread(id: "thread-1")])
        #expect(!laneEffects.contains(.cancelRun))

        var poppedOptions = ScreenOptions.legacy
        poppedOptions.threadQuestions = .focus
        var inMain = ScreenController(label: "main-model", options: poppedOptions)
        inMain.setScreenRows(30)
        _ = inMain.handle(.runners([thread]))
        _ = inMain.handle(.thread(id: "thread-1", .askApproval(id: 11, question: "write asks. Allow it?")))
        let poppedEffects = inMain.handle(.key(KeyEvent(keyCode: 0x03)), pageRows: 30)
        #expect(poppedEffects == [.answerApproval(id: 11, .deny), .stopThread(id: "thread-1")])
        #expect(!poppedEffects.contains(.cancelRun))
    }

    @Test
    func `clearConversation clears thread transcripts and labels so a resumed session with thread-1 starts fresh`() {
        var screen = controller()
        _ = screen.handle(.thread(id: "thread-1", .label("old-model")))
        _ = screen.handle(.thread(id: "thread-1", .userPrompt("old session task")))

        _ = screen.handle(
            .batch([
                .clearConversation,
                .runners([thread]),
                .thread(id: "thread-1", .label("new-model")),
                .thread(id: "thread-1", .userPrompt("resumed session task"))
            ])
        )
        #expect(screen.state.threadLabels["thread-1"] == ["new-model"])
        let prompts = (screen.state.threads["thread-1"]?.transcript.items ?? [])
            .compactMap { item -> String? in
                if case .user(let text) = item { text } else { nil }
            }
        #expect(
            prompts == ["resumed session task"],
            "old session thread transcript must not leak into resumed thread-1"
        )
    }
}
