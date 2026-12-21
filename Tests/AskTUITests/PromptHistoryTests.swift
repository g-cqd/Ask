internal import TerminalKitCodecs
internal import TerminalKitInput
internal import Testing

@testable import AskTUI

/// Up and Down browse what was sent (roadmap 0111): prompts and `/` commands, the newest first; the draft being typed comes back at the
/// newest end; once a recalled prompt is edited, Down goes no further, and the edited text is the draft from then on.
@Suite("Prompt history with Up and Down")
struct PromptHistoryTests {
    private let up = InputEvent.key(KeyEvent(keyCode: Key.up.rawValue))
    private let down = InputEvent.key(KeyEvent(keyCode: Key.down.rawValue))

    private func controller(sent: [String]) -> ScreenController {
        var controller = ScreenController(label: "m", options: .legacy)
        for line in sent { controller.handle(.userPrompt(line)) }
        return controller
    }

    private mutating func type(_ text: String, into controller: inout ScreenController) {
        for character in text {
            _ = controller.handle(
                .key(KeyEvent(keyCode: character.unicodeScalars.first!.value)),
                pageRows: 10,
                columns: 60
            )
        }
    }

    private func press(_ event: InputEvent, _ controller: inout ScreenController, times: Int = 1) {
        for _ in 0 ..< times { _ = controller.handle(event, pageRows: 10, columns: 60) }
    }

    @Test func `a key the input ignores recalls nothing, only a plain Up or Down does`() {
        var screen = controller(sent: ["first", "second"])
        press(up, &screen, times: 2)
        #expect(screen.state.editor.text == "first")
        press(.key(KeyEvent(keyCode: 0xE000)), &screen)
        #expect(screen.state.editor.text == "first", "a private-use key, which the input ignores, is not Down")
    }

    @Test func `Up recalls the newest first, and Down comes back to the draft`() {
        var screen = controller(sent: ["first", "second"])
        var copy = self
        copy.type("draft", into: &screen)
        press(up, &screen)
        #expect(screen.state.editor.text == "second")
        press(up, &screen)
        #expect(screen.state.editor.text == "first")
        press(up, &screen)
        #expect(screen.state.editor.text == "first", "nothing older")
        press(down, &screen, times: 2)
        #expect(screen.state.editor.text == "draft")
        press(down, &screen)
        #expect(screen.state.editor.text == "draft", "nothing newer than the draft")
    }

    @Test func `what was sent from the editor is recalled, commands included`() {
        var screen = controller(sent: [])
        var copy = self
        copy.type("/help", into: &screen)
        press(.key(KeyEvent(keyCode: 0x0D)), &screen)
        copy.type("hello", into: &screen)
        press(.key(KeyEvent(keyCode: 0x0D)), &screen)
        press(up, &screen)
        #expect(screen.state.editor.text == "hello")
        press(up, &screen)
        #expect(screen.state.editor.text == "/help")
    }

    @Test func `after an edit, Down goes no further, and the edit is kept as the draft`() {
        var screen = controller(sent: ["one", "two", "three"])
        press(up, &screen, times: 2)
        #expect(screen.state.editor.text == "two")
        var copy = self
        copy.type("!", into: &screen)
        press(down, &screen)
        #expect(screen.state.editor.text == "two!", "no newer entry once edited")
        press(up, &screen)
        #expect(screen.state.editor.text == "one")
        press(down, &screen, times: 2)
        #expect(screen.state.editor.text == "three", "unedited entries go on to newer ones")
        press(down, &screen)
        #expect(screen.state.editor.text == "two!", "the edited text came back as the draft, at the newest end")
    }

    @Test func `in a multi-line input the arrows move between its lines first`() {
        var screen = controller(sent: ["old"])
        screen.state.editor.restore("line one\nline two")
        press(up, &screen)
        #expect(screen.state.editor.text == "line one\nline two", "the cursor went up a line")
        press(up, &screen)
        #expect(screen.state.editor.text == "old", "from the first line, Up recalls")
    }

    @Test func `a recalled command does not open the picker in the way of the next Up`() {
        var screen = controller(sent: ["older", "/model", "/he"])
        press(up, &screen)
        #expect(screen.state.editor.text == "/he")
        press(up, &screen)
        #expect(screen.state.editor.text == "/model")
        press(up, &screen)
        #expect(screen.state.editor.text == "older")
    }

    @Test func `the history skips empty lines and a repeat of the last entry`() {
        var history = PromptHistory()
        for line in ["a", "  ", "a", "b"] { history.record(line) }
        #expect(history.entries == ["a", "b"])
    }

    @Test func `Down while browsing history returns to the draft instead of entering the runner sidebar`() {
        var rig = PointerRig(columns: 120, rows: 20, lines: ["one"])
        rig.controller.state.sidebarOpen = true
        rig.controller.handle(.runners([RunnerInfo(name: "thread-1", detail: "work", id: "thread-1", kind: .agent)]))
        rig.controller.handle(.userPrompt("earlier"))
        rig.controller.state.editor.restore("my draft")
        rig.draw()
        #expect(!rig.controller.frame.sidebarIDs.isEmpty, "sidebar is shown")
        _ = rig.controller.handle(up, pageRows: 17, columns: 120)
        #expect(rig.controller.state.editor.text == "earlier")
        _ = rig.controller.handle(down, pageRows: 17, columns: 120)
        #expect(rig.controller.state.editor.text == "my draft", "Down restored the draft instead of jumping to sidebar")
        #expect(rig.controller.state.stripSelection == nil)
        _ = rig.controller.handle(down, pageRows: 17, columns: 120)
        #expect(
            rig.controller.state.stripSelection == "thread-1",
            "a further Down once back at the draft enters the sidebar"
        )
    }

    @Test
    func
        `each lane (main, thread-N, subagent) owns its own Up/Down history and automatic submitPrompts never pollute it`()
    {
        var screen = controller(sent: ["main-first"])
        // Automatic background job endings, `!!` shell reports, and peer/thread messages arrive via `.submitPrompt` or `.systemPrompt`:
        _ = screen.handle(.submitPrompt("[#7a2f] (make build): exited 0\nall good"))
        _ = screen.handle(.runEnded)
        _ = screen.handle(.submitPrompt("$ git status\nOn branch main\n[exit 0]"))
        _ = screen.handle(.runEnded)
        _ = screen.handle(.submitPrompt("[message from thread-1: audit]\nfound 0 issues"))
        _ = screen.handle(.runEnded)
        _ = screen.handle(.systemPrompt("[message from @peer: build]\ndone"))

        // Register thread-1 and a subagent, with initial forked tasks as `.systemPrompt`:
        let t1 = RunnerInfo(name: "thread-1", detail: "refactor", id: "thread-1", kind: .agent)
        let sub = RunnerInfo(name: "subagent-1", detail: "verify", id: "subagent-1", kind: .agent)
        screen.handle(.runners([t1, sub]))
        screen.handle(.thread(id: "thread-1", .systemPrompt("forked task for thread-1")))
        screen.handle(.thread(id: "subagent-1", .systemPrompt("forked task for subagent-1")))

        // Focus thread-1: Up recalls NOTHING yet (neither main-first nor the forked task!), then type inside thread-1:
        _ = screen.enterLane(t1)
        press(up, &screen)
        #expect(screen.state.editor.text.isEmpty, "thread-1 starts with clean empty Up/Down history")
        var copy = self
        copy.type("thread-one-msg", into: &screen)
        press(.key(KeyEvent(keyCode: 0x0D)), &screen)
        press(up, &screen)
        #expect(screen.state.editor.text == "thread-one-msg")
        screen.state.editor.clear()

        // Focus subagent-1: isolated from both main and thread-1!
        _ = screen.enterLane(sub)
        press(up, &screen)
        #expect(screen.state.editor.text.isEmpty, "subagent-1 does not recall main or thread-1 prompts")
        copy.type("subagent-msg", into: &screen)
        press(.key(KeyEvent(keyCode: 0x0D)), &screen)
        press(up, &screen)
        #expect(screen.state.editor.text == "subagent-msg")
        screen.state.editor.clear()

        // Leave back to main: Up recalls ONLY `main-first`, never `thread-one-msg`, `subagent-msg`, or automatic submitPrompts!
        screen.leaveLane()
        // Even if a thread message or sync marker arrives via `.userPrompt`, PromptHistory refuses to record it.
        screen.handle(.userPrompt("[message from thread-1: audit]\nfinished"))
        screen.handle(.userPrompt("--- thread-1 started here, on «audit»: it works beside this conversation. ---"))
        screen.handle(.userPrompt("--- thread thread-1 ---\nsummary\n--- end of thread ---"))
        press(up, &screen)
        #expect(screen.state.editor.text == "main-first")
        press(up, &screen)
        #expect(screen.state.editor.text == "main-first", "no system or thread prompt leaked into main history")
    }
}
