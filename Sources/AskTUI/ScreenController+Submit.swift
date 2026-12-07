internal import TerminalKitCodecs
internal import TerminalKitInput

/// A submitted line: a prompt, a command, or a command that does not exist.
extension ScreenController {
    /// A prompt of the session being shown again (a resume): in the conversation, and in the history Up browses (roadmap 0111).
    mutating func replayPrompt(_ text: String) {
        state.transcript.addUser(text)
        history.record(text)
    }

    /// The commands that are a thread's lane's own (roadmap 0195), keeping the lane: `/thread` starts one from that thread, under it;
    /// `/rename TITLE` names it; `/model` shows or chooses its own model; `/merge` (or `/close`) merges it now; `/continue` tells it
    /// to carry on; `/compact`, `/btw`, `/search`, `/notes` and `/tasks` stay in the lane; `/reload` comes back to it. Nil for anything
    /// else, or outside a thread's lane.
    mutating func threadLaneCommand(_ line: String) -> [Effect]? {
        guard let lane = state.lane, lane.isThread, case .command(let name, let arguments) = SlashInput(line) else {
            return nil
        }
        switch name {
            case "thread": return [.startThread(from: lane.id, text: arguments)]
            case "rename": return [.renameThread(id: lane.id, title: arguments)]
            case "model":
                if let pickerEffects = openLaneChoices(for: "model", arguments: arguments) { return pickerEffects }
                return [.threadModel(id: lane.id, arguments: arguments)]
            case "compact", "btw", "search", "sync":
                state.transcript.addUser(line)
                return [.threadCommand(id: lane.id, name: name, arguments: arguments)]
            case "notes", "notes:all", "notes:show", "notes:edit", "notes:add", "notes:delete", "notes:search", "tasks":
                if let pickerEffects = openLaneChoices(for: name, arguments: arguments) { return pickerEffects }
                if let command = SlashCommand.named(name, in: commands), command.echoes(arguments: arguments) {
                    state.transcript.addUser(line)
                }
                return [.threadCommand(id: lane.id, name: name, arguments: arguments)]
            case "merge", "close": return [.mergeThread(id: lane.id)]
            case "continue": return sendToThread(Self.continueText(with: arguments))
            case "reload": return [.runCommand(name: "reload", arguments: arguments)]
            default: return nil
        }
    }

    /// Opens `name`'s choice picker in place when bare and not known to be empty; nil when the command should run directly.
    private mutating func openLaneChoices(for name: String, arguments: String) -> [Effect]? {
        let knownEmpty = state.choices[name].map { $0.rows.isEmpty && !$0.stale } ?? false
        guard arguments.isEmpty, !knownEmpty, SlashCommand.named(name, in: commands)?.takesChoices == true else {
            return nil
        }
        state.editor.paste("/\(name) ")
        pickerScreenRows = Swift.max(pickerScreenRows, Self.pickerMinimumRows)
        return refreshPicker(screenRows: pickerScreenRows, at: .now)
    }

    mutating func submit(_ line: String, followUp: Bool) -> [Effect] {
        // In a thread's lane a message is the thread's (roadmap 0194), with the same continue-word expansion as main;
        // a command that is not a thread-lane command still goes back to main.
        if case .prompt(let text) = SlashInput(line),
            let effects = sendToThread(Self.isContinueWord(text) ? Self.continueText : text)
        {
            history.record(line)
            return effects
        }
        if let effects = threadLaneCommand(line) {
            history.record(line)
            return effects
        }
        leaveLane()
        history.record(line)
        switch SlashInput(line) {
            case .prompt(let text):
                return submitPrompt(Self.isContinueWord(text) ? Self.continueText : text, followUp: followUp)
            case .shell(let command, let sends):
                guard !command.isEmpty else {
                    state.transcript.addNotice("Give a command after !, or !! to send its result.", isError: true)
                    return []
                }
                // The command's block shows it; it runs now, beside any turn (the owner, 2026-11-11).
                return [.runShell(command, sends: sends)]
            case .command(let name, let arguments):
                guard let command = SlashCommand.named(name, in: commands) else {
                    state.transcript.addUser(line)
                    state.transcript.addNotice("There is no command /\(name); /help lists them.", isError: true)
                    return []
                }
                // The conversation's commands decide below how their line is shown (roadmap 0113); the screen's own show it now,
                // except those whose answer the screen shows by itself, or says in a notice (note n28).
                if SlashCommand.named(name, in: Self.builtIn) != nil, !Self.answeredOnScreen.contains(command.name) {
                    state.transcript.addUser(line)
                }
                switch command.name {
                    case "help":
                        let help = commands.map { "/\($0.name)  \($0.summary)" }.joined(separator: "\n")
                        state.transcript.addNotice(help, isError: false)
                        return []
                    case "quit": return [.quit]
                    case "jobs": return toggleRunners(announcing: true)
                    case "sidebar" where arguments == "jobs":
                        // Where a thread's jobs are listed, for this run (roadmap 0195; `ui.sidebarJobs` sets where it starts).
                        state.jobsInTree.toggle()
                        // Said only when the sidebar is closed: open, the jobs moving is the answer.
                        guard !Sidebar.isShown(state, columns: frame.columns) else { return [] }
                        let where_ = state.jobsInTree ? "under the thread that started them" : "in the Jobs section"
                        state.transcript.addNotice("Jobs are listed \(where_).", isError: false)
                        return []
                    case "sidebar": return toggleSidebar(announcing: true)
                    case "verbose": return toggleVerbose()
                    case "follow-up": return submitPrompt(arguments, followUp: true)
                    case "continue": return submitPrompt(Self.continueText(with: arguments), followUp: followUp)
                    default:
                        // A list known to be empty has nothing to open: the bare command runs and says why.
                        let knownEmpty = state.choices[command.name].map { $0.rows.isEmpty && !$0.stale } ?? false
                        // A list opening leaves no line: the line chosen from it, and its answer, are what stay (note n28).
                        if command.takesChoices, arguments.isEmpty, !knownEmpty {
                            state.editor.paste("/\(command.name) ")
                            pickerScreenRows = Swift.max(pickerScreenRows, Self.pickerMinimumRows)
                            return refreshPicker(screenRows: pickerScreenRows, at: .now)
                        }
                        return runCommand(command, arguments: arguments, line: line)
                }
        }
    }

    /// The screen's commands whose own line is not shown: the sidebar, the job list and the details show their answer, or say it in a
    /// notice (note n28).
    static let answeredOnScreen: Set<String> = ["sidebar", "jobs", "verbose"]
}
