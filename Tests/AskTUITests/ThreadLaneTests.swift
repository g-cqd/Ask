import TerminalKitCodecs
import TerminalKitInput
import Testing

@testable import AskTUI

/// Threads (roadmap 0194): each thread's updates fill its own conversation, never main's; its lane shows that conversation live, and
/// what is typed there goes to the thread, while a command still goes back to main.
@Suite("A thread has a conversation of its own, and its lane talks to it")
struct ThreadLaneTests {
    private let runner = RunnerInfo(name: "thread-1", detail: "look into X", id: "thread-1", kind: .agent)

    private func controller() -> ScreenController {
        var controller = ScreenController(
            label: "m",
            commands: [
                SlashCommand(name: "tasks", summary: "t"),
                SlashCommand(name: "config", summary: "c"),
                SlashCommand(name: "new", summary: "new session"),
                SlashCommand(name: "thinking", summary: "th", takesChoices: true),
                SlashCommand(name: "compact", summary: "cp"),
                SlashCommand(name: "notes", summary: "n", takesChoices: true),
                SlashCommand(name: "btw", summary: "b"),
                SlashCommand(name: "search", summary: "s")
            ],
            options: .legacy
        )
        controller.setScreenRows(30)
        _ = controller.handle(.runners([runner]))
        return controller
    }

    private func texts(_ transcript: Transcript) -> [String] {
        transcript.items.compactMap { item in
            switch item {
                case .assistant(let text), .user(let text), .queued(let text): text
                default: nil
            }
        }
    }

    private func type(_ text: String, _ controller: inout ScreenController) -> [ScreenController.Effect] {
        for scalar in text.unicodeScalars { _ = controller.handle(.key(KeyEvent(keyCode: scalar.value)), pageRows: 30) }
        return controller.handle(.key(KeyEvent(keyCode: Key.enter.rawValue)), pageRows: 30)
    }

    @Test func `a thread's updates fill its own conversation and leave main's alone`() {
        var controller = controller()
        let main = controller.state.transcript.items.count
        _ = controller.handle(.thread(id: "thread-1", .userPrompt("look into X")))
        _ = controller.handle(.thread(id: "thread-1", .assistantText("found it")))
        _ = controller.handle(.thread(id: "thread-1", .runEnded))
        #expect(controller.state.transcript.items.count == main)
        #expect(texts(controller.state.threads["thread-1"]?.transcript ?? Transcript()) == ["look into X", "found it"])
        #expect(!controller.state.running, "a thread's end is not main's")
    }

    @Test func `its lane shows that conversation live, sends what is typed to it, and keeps it when left`() {
        var controller = controller()
        _ = controller.handle(.thread(id: "thread-1", .assistantText("first")))
        _ = controller.enterLane(runner)
        #expect(texts(controller.state.transcript) == ["first"])
        _ = controller.handle(.thread(id: "thread-1", .assistantText(" more")))
        #expect(texts(controller.state.transcript) == ["first more"], "updates reach the lane while it is shown")
        let effects = type("and then?", &controller)
        #expect(effects == [.sendToThread(id: "thread-1", text: "and then?")])
        #expect(controller.state.lane?.id == "thread-1", "a message keeps the lane")
        #expect(texts(controller.state.transcript) == ["first more", "and then?"])
        controller.leaveLane()
        #expect(texts(controller.state.threads["thread-1"]?.transcript ?? Transcript()) == ["first more", "and then?"])
        #expect(!texts(controller.state.transcript).contains("and then?"), "main never saw it")
    }

    @Test func `thread typed in a thread's lane starts one from that thread, and the lane stays`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        let effects = type("/thread go deeper", &controller)
        #expect(effects == [.startThread(from: "thread-1", text: "go deeper")])
        #expect(controller.state.lane?.id == "thread-1")
    }

    @Test func `reload typed in a thread's lane keeps it, and a reload's focus opens it again`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        let effects = type("/reload", &controller)
        #expect(effects == [.runCommand(name: "reload", arguments: "")])
        #expect(controller.state.lane?.id == "thread-1")
        controller.leaveLane()
        _ = controller.handle(.focusThread(id: "thread-1"))
        #expect(controller.state.lane?.id == "thread-1" && controller.state.lane?.isThread == true)
        _ = controller.handle(.focusThread(id: "thread-9"))
        #expect(controller.state.lane?.id == "thread-1", "a thread that is not listed is not shown")
        controller.leaveLane()
        _ = controller.handle(.focusThread(id: "thread-9"))
        #expect(controller.state.lane == nil, "nor is any other thread shown in its place")
    }

    @Test func `rename typed in a thread's lane names that thread, and the lane stays`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        #expect(type("/rename parser work", &controller) == [.renameThread(id: "thread-1", title: "parser work")])
        #expect(controller.state.lane?.id == "thread-1")
    }

    @Test func `in a thread's lane the status mark follows the thread, not main's turn`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        let working = ScreenComposer.status(for: controller.state).line.text
        #expect(!working.hasPrefix("✓"), "the thread works: the mark spins")
        _ = controller.handle(
            .runners([RunnerInfo(name: "thread-1", detail: "x", id: "thread-1", kind: .agent, state: .merged)])
        )
        _ = controller.handle(.userPrompt("main works"))
        controller.state.running = true
        #expect(
            ScreenComposer.status(for: controller.state).line.text.hasPrefix("✓"),
            "main works, the thread does not"
        )
    }

    @Test func `merge or close typed in a thread's lane merges that thread, and the lane stays`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        #expect(type("/merge", &controller) == [.mergeThread(id: "thread-1")])
        #expect(controller.state.lane?.id == "thread-1")
        #expect(type("/close", &controller) == [.mergeThread(id: "thread-1")], "/close is the same command")
    }

    @Test func `only explicit main-session commands (/new, /main) leave the thread lane`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        let newEffects = type("/new", &controller)
        #expect(controller.state.lane == nil)
        #expect(newEffects.contains(.runCommand(name: "new", arguments: "")))

        _ = controller.enterLane(runner)
        let mainEffects = type("/main", &controller)
        #expect(controller.state.lane == nil)
        #expect(mainEffects.isEmpty)
    }

    @Test func `thinking, config, follow-up, shell !/!!, screen toggles and unknown /commands stay in the thread lane`()
    {
        var controller = controller()
        _ = controller.enterLane(runner)

        #expect(
            type("/thinking high", &controller) == [.threadCommand(id: "thread-1", name: "thinking", arguments: "high")]
        )
        #expect(controller.state.lane?.id == "thread-1")

        #expect(type("/config", &controller) == [.threadCommand(id: "thread-1", name: "config", arguments: "")])
        #expect(controller.state.lane?.id == "thread-1")

        #expect(
            type("/follow-up check edge cases", &controller) == [
                .followUpThread(id: "thread-1", text: "check edge cases")
            ]
        )
        #expect(controller.state.lane?.id == "thread-1")

        #expect(type("!git status", &controller) == [.runThreadShell(id: "thread-1", "git status", sends: false)])
        #expect(type("!!git diff", &controller) == [.runThreadShell(id: "thread-1", "git diff", sends: true)])
        #expect(controller.state.lane?.id == "thread-1")

        #expect(type("/verbose", &controller).isEmpty)
        #expect(controller.state.lane?.id == "thread-1")

        #expect(type("/nonexistent", &controller).isEmpty)
        #expect(controller.state.lane?.id == "thread-1", "a typo stays in the thread lane instead of ejecting to main")
    }

    @Test func `notes, compact, tasks, btw and search stay in the thread lane instead of jumping to main`() {
        for (command, name, arguments) in [
            ("/compact", "compact", ""),
            ("/notes remember this", "notes", "remember this"),
            ("/notes:all", "notes:all", ""),
            ("/tasks", "tasks", ""),
            ("/btw quick check", "btw", "quick check"),
            ("/search parser", "search", "parser")
        ] {
            var controller = controller()
            _ = controller.enterLane(runner)
            let effects = type(command, &controller)
            #expect(controller.state.lane?.id == "thread-1", "\(command) keeps the thread lane")
            #expect(
                effects.contains(.threadCommand(id: "thread-1", name: name, arguments: arguments)),
                "\(command) dispatches to thread-1"
            )
            #expect(
                !effects.contains { if case .runCommand = $0 { true } else { false } },
                "\(command) does not run on main"
            )
        }
    }

    @Test func `a thread's compaction updates render inside its lane without touching main's transcript`() {
        var controller = controller()
        let mainBefore = controller.state.transcript.items.count
        _ = controller.enterLane(runner)
        _ = controller.handle(.thread(id: "thread-1", .compacting(true)))
        _ = controller.handle(
            .thread(id: "thread-1", .compactionFinished(.succeeded, text: "summary", tokens: "10k → 1k"))
        )
        #expect(!controller.state.compacting, "a thread's compaction does not flip main's compacting flag")
        #expect(
            controller.state.transcript.items.contains {
                if case .tool(name: "compaction", summary: "10k → 1k", status: .succeeded, output: "summary", _) = $0 {
                    true
                } else {
                    false
                }
            }
        )
        controller.leaveLane()
        #expect(controller.state.transcript.items.count == mainBefore, "main's transcript was untouched")
    }

    @Test func `a picture pasted in its lane goes with the message there, and shows under it (roadmap 0224)`() {
        var controller = controller()
        _ = controller.enterLane(runner)
        let picture = ToolImage(mediaType: "image/png", data: ToolImageTests.png(10, 10))
        _ = controller.handle(.pictureAttached(picture))
        let effects = type(" this", &controller)
        #expect(effects == [.sendToThread(id: "thread-1", text: "[image 1] this")])
        let index = controller.state.transcript.items.count - 1
        #expect(controller.state.transcript.toolImages[index] == [picture])
        #expect(controller.state.pictures.images(in: "[image 1] this") == [picture], "what the session sends with it")
    }
}
