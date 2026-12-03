internal import TerminalKitCodecs
internal import TerminalKitInput

/// The approval question (roadmaps 0019 and 0116): a section of checkboxes above the input. The arrows move, Space checks, a number or a
/// letter checks its row, Enter confirms; Esc denies at once; Ctrl+C stops the turn; Ctrl+O unfolds the command. Once answered, the
/// question leaves nothing behind: the tool's own block says what happened (roadmap 0157).
extension ScreenController {
    /// - Returns: the answer to an opener's question this one takes the place of: denied, since no run waits on it to cancel it, and
    ///   its command would otherwise wait for an answer nobody can give.
    @discardableResult
    mutating func ask(id: Int, question: String, kind: ApprovalKind = .grant, detail: String? = nil) -> [Effect] {
        var displaced: [Effect] = []
        if let waiting = state.pendingApproval, waiting.id != id, case .opener = waiting.kind {
            displaced = [.answerApproval(id: waiting.id, .deny)]
        }
        defer { state.scrollback = 0 }
        let question = HomePath.abbreviate(question, home: options.home)
        state.pendingApproval = PendingApproval(id: id, question: question, kind: kind, detail: detail)
        return displaced + notifyingAway("waiting for your answer")
    }

    /// Other keys are ignored, so a stray key neither answers nor types into the prompt.
    mutating func answer(_ key: KeyEvent) -> [Effect] {
        guard var pending = state.pendingApproval else { return [] }
        // Ctrl-C keeps its meaning: abort the turn that owns the approval. Cancelling it answers the question no.
        if key.keyCode == 0x03 || (key.modifiers.contains(.ctrl) && (key.keyCode == 0x63 || key.keyCode == 0x43)) {
            let poppedThread = state.popped
            settle(pending, saying: "denied")
            // An opener's question is a click's, not the turn's (ADR-0148): it is denied, and the model goes on.
            if case .opener = pending.kind { return [.answerApproval(id: pending.id, .deny)] }
            if let id = poppedThread { return [.answerApproval(id: pending.id, .deny), .stopThread(id: id)] }
            if let lane = state.lane, lane.isThread {
                return [.answerApproval(id: pending.id, .deny)] + stopFocused()
            }
            return abort()
        }
        let options = pending.options
        switch key.keyCode {
            case 0x1B:
                // The last option is always the refusal; an approval with none has nothing to answer.
                guard let deny = options.last else { return [] }
                settle(pending, saying: deny.said)
                return [.answerApproval(id: pending.id, deny.choice)]
            case 0x0D:
                let chosen = options[pending.checked]
                settle(pending, saying: chosen.said)
                return [.answerApproval(id: pending.id, chosen.choice)]
            case Key.up.rawValue: pending.cursor = Swift.max(0, pending.cursor - 1)
            case Key.down.rawValue: pending.cursor = Swift.min(options.count - 1, pending.cursor + 1)
            case 0x20: pending.checked = pending.cursor
            case 0x0F: pending.showsWholeDetail.toggle()
            default:
                guard let row = Self.shortcut(key, in: options) else { return [] }
                pending.cursor = row
                pending.checked = row
        }
        state.pendingApproval = pending
        return []
    }

    /// A click on answer `index`: it is checked and the cursor goes there, as Space would; Enter still confirms.
    mutating func checkApproval(answer index: Int) {
        guard var pending = state.pendingApproval, pending.options.indices.contains(index) else { return }
        pending.cursor = index
        pending.checked = index
        state.pendingApproval = pending
    }

    /// The row a number (from 1) or a letter names, if any.
    private static func shortcut(_ key: KeyEvent, in options: [ApprovalOption]) -> Int? {
        guard key.modifiers.isEmpty, let scalar = Unicode.Scalar(key.keyCode) else { return nil }
        let character = Character(scalar)
        if let number = character.wholeNumberValue, (1 ... options.count).contains(number) { return number - 1 }
        return options.firstIndex { $0.letter == Character(character.lowercased()) }
    }

    /// Ends the question. Nothing is added to the conversation: the tool's block shows whether it ran (roadmap 0157).
    private mutating func settle(_ pending: PendingApproval, saying _: String) {
        state.pendingApproval = nil
        questionSettled()
    }

    /// A click on the command: unfolds it, or folds it again.
    mutating func toggleApprovalDetail() {
        state.pendingApproval?.showsWholeDetail.toggle()
    }
}
