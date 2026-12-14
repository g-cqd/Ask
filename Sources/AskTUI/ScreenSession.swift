internal import Foundation
internal import TerminalKitIO
internal import TerminalKitInput
internal import TerminalKitRender

/// One open screen: the controller that owns its state, the render thread that draws it, and the loop that applies every event.
final class ScreenSession {
    private let terminal: TerminalSession
    let renderer: RenderLoop<ScreenComposer>
    let connection: any TerminalConnection
    let input: InputSource
    let conversation: any Conversation
    var controller: ScreenController
    let frames: FrameBox
    private var clipboard: ScreenClipboard
    /// The screen's height, for paging; the render loop knows its own.
    var rows: Int
    var columns: Int
    var run: Task<Void, Never>?
    var runnerOutput = RunnerOutputWatch()
    /// The lane the conversation was last told is shown.
    private var shownLane: String?
    var jobOutput: [String: Task<Void, Never>] = [:]
    /// Ticks while a drag is held at an edge, because a held button reports no motion.
    var autoscroll = AutoscrollTimer()
    var progress = BlockProgressTimer()
    let events: AsyncStream<ScreenEvent>
    let sink: AsyncStream<ScreenEvent>.Continuation
    var exit = ScreenExit.quit
    /// The terminal's colours, when the tints follow them (`ui.appearance` auto); nil when they are fixed or off.
    var colours: TerminalColours?
    /// The pictures drawn as pixels (roadmap 0208); nil where the terminal is not one that may draw them.
    var images: ScreenImages?
    /// The pointer's shape last sent to the terminal (OSC 22, note n13).
    var pointer = PointerShape.default
    /// The tab's title last sent (note n60); nil before the first, when the terminal's own is saved.
    var title: String?
    let titles: TabTitleWriter
    /// Whether OSC 9;4 is sent (note n59), and whether its busy mark is up.
    let readsProgress: Bool
    let notification: TerminalNotification
    var progressShown = false
    var longAction = LongAction()
    /// The gateway viewers' terminals showing this screen (ADR-0170), and where they attach.
    var mirrors: ScreenMirrorSet

    init(
        _ screen: ScreenTerminal,
        conversation: any Conversation,
        label: String,
        options: ScreenOptions,
        opening: consuming [ConversationUpdate],
        mirrors: ScreenMirrors = .process
    ) {
        self.mirrors = ScreenMirrorSet(registry: mirrors)
        terminal = screen.session
        renderer = screen.renderer
        connection = screen.connection
        titles = TabTitleWriter(connection: screen.connection)
        readsProgress = screen.readsProgress
        notification = screen.notification
        input = InputSource(connection: screen.connection, escapeIsUnambiguous: screen.session.escapeIsUnambiguous)
        self.conversation = conversation
        let size = try? screen.connection.getSize()
        rows = size?.rows ?? 24
        columns = Swift.max(1, size?.columns ?? 80)
        frames = screen.frames
        clipboard = screen.clipboard
        controller = ScreenController(label: label, commands: conversation.commands, options: options)
        controller.state.blocks.paths?.exists = { path in
            conversation.replyPathExists(path)
        }
        controller.state.nativeSelectionHint = options.mouse ? screen.clipboard.nativeSelectionHint : ""
        controller.setScreenRows(rows)
        colours = TerminalColours(following: options, connection: screen.connection)
        images = ScreenImages(connection: screen.connection, mayDraw: screen.mayDrawImages)
        for update in opening { controller.handle(update) }
        (events, sink) = AsyncStream<ScreenEvent>.makeStream()
    }

    /// The terminal's size now, in cells and pixels; nil when it cannot be read.
    func terminalSize() -> TerminalSize? { try? connection.getSize() }

    /// Applies one event and renders. Returns false when the screen should close.
    func handle(_ event: ScreenEvent) async -> Bool {
        var effects: [ScreenController.Effect] = []
        switch event {
            case .input(let inputEvent) where terminal.observe(inputEvent):
                // The terminal's answer to the keyboard probe, not a key. Here, between frames, so the flags it
                // pushes never land inside one.
                input.escapeIsUnambiguous = terminal.escapeIsUnambiguous
                return true
            case .input(let inputEvent):
                // A click means what was drawn, and a Page key scrolls through the rows drawn, so every input is resolved against
                // the newest frame: a key that came first after a resume met an empty one and PageUp did not move.
                controller.frame = frames.load()
                effects = controller.handle(inputEvent, pageRows: Swift.max(1, rows - 3), columns: columns)
            case .update(let update):
                effects = controller.handle(update)
                if case .jobOutput(let job) = update, job.status != .running { jobOutput[job.id] = nil }
                if update == .clearConversation || update.clears {
                    for task in jobOutput.values { task.cancel() }
                    jobOutput.removeAll()
                }
                if update == .runEnded {
                    run = nil
                    if let requested = controller.state.exitRequest {
                        exit = requested
                        return false
                    }
                }
            case .progressTick(let advancesFrames):
                controller.advanceProgress(advancingFrames: advancesFrames)
            case .tick:
                controller.frame = frames.load()
                guard controller.tick() else {
                    syncAutoscroll()
                    return true
                }
            case .resize:
                if let size = try? connection.getSize() {
                    rows = size.rows
                    controller.setScreenRows(size.rows)
                    columns = Swift.max(1, size.columns)
                    renderer.resize(columns: size.columns, rows: size.rows)
                    render(full: true)
                    return true
                }
            case .copied(let notice, let failed, let generation):
                controller.finishCopy(notice, failed: failed, generation: generation)
            case .pasteRefused, .pastedPicture: pasted(event)
            case .quitWindowEnded(let generation):
                controller.quitWindowEnded(generation: generation)
            case .threadQuestionDelayEnded: controller.threadQuestionDelayEnded()
            case .sandboxNoteEnded(let generation): controller.sandboxNoteEnded(generation: generation)
            case .inputEnded:
                effects = [.quit]
            case .askColours:
                return true
            case .mirrorAttached, .mirrorInput, .mirrorResized, .mirrorEnded:
                effects = await handleMirror(event) ?? []
        }
        return await settle(effects)
    }

    /// The shown lane's output is watched, and the conversation told which lane is shown, for `/reload` (roadmap 0195).
    func syncLane() {
        runnerOutput.sync(lane: controller.state.lane?.id)
        guard controller.state.lane?.id != shownLane else { return }
        shownLane = controller.state.lane?.id
        conversation.laneShown(shownLane)
    }

    /// Carries out one effect of the controller. Returns false when the screen should close.
    func perform(_ effect: ScreenController.Effect) async -> Bool {
        let sink = sink
        switch effect {
            case .startRun, .queuePrompt, .sendToThread, .followUpThread: send(effect)
            case .withdrawPrompt(let id):
                sink.yield(.update(.promptWithdrawn(id: id, withdrawn: conversation.withdraw(id))))
            case .runCommand(let name, let arguments):
                run = conversation.command(name, arguments: arguments) { sink.yield(.update($0)) }
            case .notify(let text): titles.send(notification.sequence(text))
            case .focus(let focused): ProcessRole.become(focused: focused)
            case .runShell(let command, let sends):
                // Not the screen's run: the person's command goes on beside the turn, and Ctrl+C stops the turn, not it.
                _ = conversation.shell(command, sends: sends) { sink.yield(.update($0)) }
            case .runCommandBeside(let name, let arguments):
                // Not the screen's run: the turn's task stays the one Ctrl+C stops, and no end of run is sent.
                _ = conversation.command(name, arguments: arguments, beside: true) { sink.yield(.update($0)) }
            case .answerApproval(let id, let choice): conversation.answer(approval: id, with: choice)
            case .answerQuestions(let id, let answers): conversation.answer(questions: id, with: answers)
            case .indexFiles:
                let conversation = conversation
                Task { sink.yield(.update(.files(await conversation.projectFiles()))) }
            case .armThreadQuestionTimer, .armQuitTimer, .armSandboxNoteTimer: Self.armTimer(effect, sink)
            case .readRunnerOutput(let id):
                runnerOutput.watch(id, in: conversation, sink: sink)
            case .startThread, .stopThread, .renameThread, .threadModel, .threadCommand, .runThreadShell, .mergeThread:
                Self.performThread(effect, conversation, sink)
            case .watchJob(let id):
                jobOutput[id]?.cancel()
                jobOutput[id] = conversation.watchJob(id) { sink.yield(.update(.jobOutput($0))) }
            case .listSkills:
                let conversation = conversation
                Task { sink.yield(.update(.skills(await conversation.skillCommands()))) }
            case .listChoices(let command):
                let conversation = conversation
                let lane = controller.state.lane.flatMap { $0.isThread ? $0.id : nil }
                Task {
                    let rows = await conversation.choices(for: command, inLane: lane)
                    sink.yield(.update(.choices(command: command, rows: rows)))
                }
            case .commitConfig(let scope, let path, let value):
                await conversation.commitConfig(scope: scope, path: path, value: value) { sink.yield(.update($0)) }
            case .answerInput(let id, let text):
                conversation.answer(input: id, with: text)
            case .sendCommandToBackground: Self.sendCommandToBackground(conversation, thread: nil, sink)
            case .sendThreadCommandToBackground(let id): Self.sendCommandToBackground(conversation, thread: id, sink)
            case .cancelRun:
                run?.cancel()
            case .pasteFromClipboard:
                clipboard.paste(into: sink)
            case .attachPicture(let path): attach { FileManager.default.contents(atPath: path).map { [UInt8]($0) } }
            case .copy(let text):
                let generation = controller.beginCopy()
                controller.state.clipboardNotice = clipboard.copy(text) {
                    sink.yield(.copied(notice: $0, failed: $1, generation: generation))
                }
            case .openLink(let uri): open(uri)
            case .quit:
                run?.cancel()
                // A cancelled run stops its tools' processes before it ends; wait for that.
                await run?.value
                return false
        }
        return true
    }

    /// Arms the timer an effect asks for, which sends its event back when it fires.
    private static func armTimer(_ effect: ScreenController.Effect, _ sink: AsyncStream<ScreenEvent>.Continuation) {
        switch effect {
            case .armThreadQuestionTimer(let delay): ScreenTimer.after(delay, send: .threadQuestionDelayEnded, to: sink)
            case .armQuitTimer(let generation):
                ScreenTimer.after(ScreenController.quitWindow, send: .quitWindowEnded(generation: generation), to: sink)
            case .armSandboxNoteTimer(let generation):
                ScreenTimer.after(
                    ScreenController.sandboxNoteWindow,
                    send: .sandboxNoteEnded(generation: generation),
                    to: sink
                )
            default: break
        }
    }
}
