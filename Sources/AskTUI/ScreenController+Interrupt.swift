internal import TerminalKitCodecs
internal import TerminalKitInput

/// Ctrl+C, one step a press (roadmap 0064, ADR-0103): erase what is typed, then stop what is running, then arm the quit, and quit on a second press within
/// the window. A first press never quits, and nothing but Ctrl+C itself ever stops a turn.
extension ScreenController {
    /// How long after the arming press a second Ctrl+C still quits.
    static let quitWindow = Duration.seconds(2)

    /// When a Ctrl+C arrived, and when the quit was armed, if it was.
    struct Interrupt {
        let at: ContinuousClock.Instant
        let armedAt: ContinuousClock.Instant?
    }

    /// The step this press takes. A selection took Ctrl+C before this point, and a pending question has its own.
    mutating func interrupted(_ press: Interrupt) -> [Effect] {
        if !state.editor.text.isEmpty {
            state.editor.clear()
            return []
        }
        // What is shown working stops: main's turn, or in a thread's lane the thread, and main's turn goes on (roadmap 0195), with the
        // same confirmation (owner, 2026-11-26).
        if ScreenComposer.focusedWorks(state), options.interruptKeys.allowsControlC {
            if options.abortTurnRequiresConfirmation {
                if let armed = state.abortArmedAt, press.at - armed <= Self.quitWindow {
                    state.abortArmedAt = nil
                    state.abortArmedAction = nil
                    return stopFocused()
                }
                state.abortArmedAt = press.at
                state.abortArmedAction = "Ctrl+C"
                quitGeneration += 1
                return [.armQuitTimer(generation: quitGeneration)]
            }
            return stopFocused()
        }
        if let armed = press.armedAt, press.at - armed <= Self.quitWindow { return [.quit] }
        state.quitArmedAt = press.at
        quitGeneration += 1
        return [.armQuitTimer(generation: quitGeneration)]
    }

    /// Esc on a running turn, once nothing else wants it (a lane, the strip and a selection have had it). Esc must be allowed to interrupt;
    /// with confirmation (the default) the first press arms and a second inside the window stops the turn, as opencode does.
    mutating func escapeInterrupts(at instant: ContinuousClock.Instant) -> [Effect] {
        if options.escapeInterruptRequiresConfirmation {
            if let armed = state.abortArmedAt, instant - armed <= Self.quitWindow {
                state.abortArmedAt = nil
                state.abortArmedAction = nil
                return stopFocused()
            }
            state.abortArmedAt = instant
            state.abortArmedAction = "Esc"
            quitGeneration += 1
            return [.armQuitTimer(generation: quitGeneration)]
        }
        return stopFocused()
    }

    /// Only consecutive interrupt presses can confirm aborting the current turn.
    mutating func disarmTurnAbort(unlessInterrupt event: InputEvent) {
        switch event {
            case .key(let key):
                if key.keyCode == 0x03 || key.keyCode == 0x1B
                    || (key.modifiers.contains(.ctrl) && (key.keyCode == 0x63 || key.keyCode == 0x43))
                {
                    return
                }
            case .paste: break
            default: return
        }
        state.abortArmedAt = nil
        state.abortArmedAction = nil
        if case .key(let key) = event, key.keyCode == 0x1B { return }
        state.leaveLaneArmedAt = nil
    }

    /// Disarms the idle-lane Escape window on any key other than Escape itself.
    mutating func disarmLeaveLane(unlessEscape key: KeyEvent) {
        if key.keyCode != 0x1B { state.leaveLaneArmedAt = nil }
    }

    /// The quit window ended without a second press: the hint goes. A window that was already replaced or ended is left alone.
    mutating func quitWindowEnded(generation: Int) {
        if generation == quitGeneration {
            state.quitArmedAt = nil
            state.abortArmedAt = nil
            state.abortArmedAction = nil
            state.leaveLaneArmedAt = nil
        }
    }
}
