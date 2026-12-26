internal import TerminalKitIO
internal import TerminalKitInput
internal import TerminalKitRender

/// The screen's timers and frames.
extension ScreenSession {
    /// Runs the screen until it closes, on a thread of its own (``ScreenExecutor``, note n18): keys, the wheel and every update are
    /// applied there, ahead of whatever else the machine is doing.
    func run(resizes: AsyncStream<Void>, appearances: AsyncStream<Void>) async throws -> ScreenExit {
        let executor = ScreenExecutor()
        defer { executor.stop() }
        return try await withTaskExecutorPreference(executor) {
            // Mirrors are left whole however the screen closes: their terminals are a viewer's (ADR-0170).
            do {
                let exit = try await loop(on: executor, resizes: resizes, appearances: appearances)
                await endMirrors()
                return exit
            } catch {
                await endMirrors()
                throw error
            }
        }
    }

    private func loop(on executor: ScreenExecutor, resizes: AsyncStream<Void>, appearances: AsyncStream<Void>)
        async throws
        -> ScreenExit
    {
        let input = input
        let sink = sink
        let forwarding = Task(executorPreference: executor) {
            for await event in input.events { sink.yield(.input(event)) }
            sink.yield(.inputEnded)
        }
        let resizing = Task(executorPreference: executor) {
            for await _ in resizes { sink.yield(.resize) }
        }
        let watching = conversation.background { sink.yield(.update($0)) }
        input.start()
        mirrors.registry.register(sink, screen: ObjectIdentifier(self))
        let recolouring = SystemAppearance.askAgain(after: appearances) { sink.yield(.askColours) }
        defer { recolouring.cancel() }
        colours?.ask()
        images?.ask()
        defer { images?.clear() }
        defer { giveBackTerminal() }
        defer { mirrors.registry.unregister(screen: ObjectIdentifier(self)) }
        defer {
            forwarding.cancel()
            resizing.cancel()
            watching?.cancel()
            input.stop()
        }
        defer {
            autoscroll.stop()
            progress.stop()
            runnerOutput.stop()
            for task in jobOutput.values { task.cancel() }
        }
        render(full: true)
        syncTitle()
        for await event in events {
            if takeImageAnswer(event) { continue }
            if let taken = colours?.take(event) {
                if case .page(let page) = taken { controller.state.adopt(page) }
                render(full: true)
                continue
            }
            guard await handle(event) else { return exit }
            syncPointer()
            syncTitle()
            // After every event: an update may bring a picture, and a resize or the sidebar opening may leave one too wide.
            if images?.supported == true { placeImages() }
        }
        return exit
    }

    /// Sends the pointer's shape when what is under it changed what it should be.
    func syncPointer() {
        guard controller.state.pointer != pointer else { return }
        pointer = controller.state.pointer
        try? connection.write(pointer.sequence)
    }

    func syncAutoscroll() {
        let sink = sink
        autoscroll.update(wanted: controller.isAutoscrolling) { sink.yield(.tick) }
    }

    /// Hands the render thread the screen as it is now. It draws the newest state it finds, so a burst of events is
    /// one frame, and this never waits for one.
    func render(full: Bool = false) {
        if full { renderer.redraw() }
        renderer.submit(controller.state)
        if !mirrors.shown.isEmpty { renderMirrors(full: full) }
    }

    /// The progress timer as the screen now wants it: off with nothing live, faster while a running header shimmers.
    func syncProgress() {
        progress.update(wanted: controller.hasLiveProgress, shimmering: controller.isShimmering) { [sink] in
            sink.yield(.progressTick(advancesFrames: $0))
        }
    }

    /// Arms the timer an effect asks for, which sends its event back when it fires.
    static func armTimer(_ effect: ScreenController.Effect, _ sink: AsyncStream<ScreenEvent>.Continuation) {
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
