internal import TerminalKitCodecs
internal import TerminalKitInput

/// The runner strip as keys use it (roadmap 0062, step 2): Down from an empty or finished draft enters it; Up and Down move; Right and Left open and close a
/// parent; Enter focuses the runner; Esc goes back one step. Every click has one of these keys (ADR-0044).
extension ScreenController {
    /// The keys of the strip, or nil when the key is the editor's. Any other key hands the keys back to the input and is typed there.
    mutating func stripKey(_ key: KeyEvent) -> [Effect]? {
        guard state.runnersOpen || !frame.sidebarIDs.isEmpty, !state.runnerTree.rows.isEmpty, key.modifiers.isEmpty
        else {
            return nil
        }
        // The keys move through what the list shown draws: the one under the input leaves merged threads out.
        let rows = state.listedRows(hidingMerged: !Sidebar.isShown(state, columns: frame.columns))
        guard let id = state.stripSelection else {
            // Entering: at the end of the draft, where Down would go nowhere else; while browsing prompt history, Down goes to the newer entry first.
            guard key.keyCode == Key.down.rawValue, state.editor.cursor == state.editor.text.count,
                !history.isShowing(state.editor.text)
            else { return nil }
            state.stripSelection = rows.first?.row.runner.id
            return []
        }
        guard let index = rows.firstIndex(where: { $0.row.runner.id == id }) else {
            state.stripSelection = nil
            return nil
        }
        switch key.keyCode {
            case Key.up.rawValue: state.stripSelection = rows[Swift.max(0, index - 1)].row.runner.id
            case Key.down.rawValue: state.stripSelection = rows[Swift.min(rows.count - 1, index + 1)].row.runner.id
            case Key.right.rawValue: state.collapsedRunners.remove(id)
            case Key.left.rawValue: collapseOrAscend(rows, at: index)
            case Key.enter.rawValue: return enterLane(rows[index].row.runner)
            case 0x1B: state.stripSelection = nil
            default:
                state.stripSelection = nil
                return nil
        }
        return []
    }

    /// Left: closes an open parent, otherwise goes to the parent.
    private mutating func collapseOrAscend(_ rows: [RunnerTree.Visible], at index: Int) {
        let item = rows[index]
        if item.hasChildren, item.hidden == 0 {
            state.collapsedRunners.insert(item.row.runner.id)
        } else if let parent = rows[..<index].last(where: { $0.row.depth < item.row.depth }) {
            state.stripSelection = parent.row.runner.id
        }
    }

    /// A click on the strip's row `index` as drawn: the same as selecting it and pressing Enter.
    mutating func clickStrip(row index: Int) -> [Effect] {
        guard state.pendingApproval == nil, frame.stripIDs.indices.contains(index) else { return [] }
        return clickRunner(frame.stripIDs[index])
    }

    /// A click on the list's row for `id`: the main row goes back to the conversation, a runner's row shows its output.
    private mutating func clickRunner(_ id: String) -> [Effect] {
        if id == RunnerStrip.mainID {
            leaveLane()
            return []
        }
        if id == Sidebar.toggleID { return toggleSidebar() }
        guard let runner = state.runners.first(where: { $0.id == id }) else { return [] }
        return enterLane(runner)
    }

    /// A click on the sidebar's row `index`: the same as a click on the strip's row, Enter on that runner.
    mutating func clickSidebar(row index: Int) -> [Effect] {
        // Closed, the sidebar is only its corner toggle (note n24).
        if frame.sidebarCorner != nil { return toggleSidebar(announcing: true) }
        guard state.pendingApproval == nil, frame.sidebarIDs.indices.contains(index) else { return [] }
        return clickRunner(frame.sidebarIDs[index])
    }

    /// Ctrl+\\, and the keyboard's way to the sidebar when the mouse is off.
    func isToggleSidebar(_ key: KeyEvent) -> Bool {
        key.keyCode == 0x1C || (key.modifiers.contains(.ctrl) && key.keyCode == 0x5C)
    }

    /// Opens or closes the sidebar. A screen too narrow for it says so instead of seeming to ignore the command.
    mutating func toggleSidebar(announcing: Bool = false) -> [Effect] {
        state.sidebarOpen.toggle()
        if announcing, state.sidebarOpen, frame.columns > 0, frame.columns < Sidebar.minimumColumns {
            state.transcript.addNotice(
                "The sidebar needs \(Sidebar.minimumColumns) columns; this screen has \(frame.columns).",
                isError: false
            )
        }
        return []
    }

    /// Esc, once the selection and a picker have had it. One step back, never the draft: the strip's selection returns to the input,
    /// a job lane returns to its parent thread or main, a thread lane returns at once only when main waits for an answer or on a
    /// confirming second Esc within two seconds while idle, an open strip closes, and a working turn/thread is interrupted.
    mutating func escapePressed(at instant: ContinuousClock.Instant = .now) -> [Effect] {
        let laneKind = state.lane.map { $0.isThread ? 2 : 1 } ?? 0
        let stripSelected = state.stripSelection != nil ? 1 : 0
        let works = ScreenComposer.focusedWorks(state) ? 1 : 0
        let waits = state.lane.map { mainWaits($0) ? 1 : 0 } ?? 0
        let armed: Int
        if let since = state.leaveLaneArmedAt, instant - since <= Self.quitWindow {
            armed = 1
        } else {
            armed = 0
        }
        switch LaneRouting.escapeAction(
            laneKind: laneKind,
            stripSelected: stripSelected,
            focusedWorks: works,
            mainWaits: waits,
            leaveArmed: armed
        ) {
            case 0:
                if state.stripSelection != nil {
                    state.stripSelection = nil
                } else if state.lane == nil, state.runnersOpen {
                    state.runnersOpen = false
                }
                return []
            case 1:
                leaveLaneToParent()
                return []
            case 2, 4:
                leaveLane()
                return []
            case 3:
                if state.runnersOpen {
                    state.runnersOpen = false
                    return []
                }
                state.leaveLaneArmedAt = instant
                quitGeneration += 1
                return [.armQuitTimer(generation: quitGeneration)]
            case 5:
                guard options.interruptKeys.allowsEscape else { return [] }
                return escapeInterrupts(at: instant)
            default:
                return []
        }
    }

    /// Whether main waits for an answer while `lane` is shown: then Esc goes back to it.
    private func mainWaits(_ lane: LaneView) -> Bool { lane.stashedApproval != nil || lane.stashedQuestions != nil }
}
