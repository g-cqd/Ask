internal import Contracts
internal import TerminalKitCodecs
internal import TerminalKitInput

/// A submitted line: a prompt, a command, or a command that does not exist.
extension ScreenController {
    /// A prompt of the session being shown again (a resume): in the conversation, and in the history Up browses (roadmap 0111).
    mutating func replayPrompt(_ text: String, historyText: String? = nil) {
        state.transcript.addUser(text)
        if let clean = historyText {
            recordHistory(clean, inLane: nil)
        }
    }

    /// What a submitted line does while a thread's lane is shown: only an explicit main-session command (`LaneRouting.mainSessionCommands`)
    /// leaves the lane (`LaneRouting.targetLane == 0`); every prompt, `!`/`!!` shell command, screen toggle, thread command, or unknown
    /// `/command` stays inside the thread's lane.
    @Proof(.realizes, .tla("ThreadLaneIsolation!ListIsolation"))
    mutating func threadLaneCommand(_ line: String, followUp: Bool = false) -> [Effect]? {
        guard let lane = state.lane, lane.isThread else { return nil }
        let parsed = SlashInput(line)
        guard LaneRouting.targetLane(currentLane: 1, commandScope: LaneRouting.scope(of: parsed)) != 0 else {
            return nil
        }
        // @dl:disable near-clone -- thread and main dispatch over SlashInput's three cases to their respective lane effects
        switch parsed {
            case .prompt(let text):
                return sendToThread(Self.isContinueWord(text) ? Self.continueText : text, followUp: followUp)
            case .shell(let command, let sends):
                return requireShellCommand(command) ? [.runThreadShell(id: lane.id, command, sends: sends)] : []
            case .command(let name, let arguments):
                return threadSlashCommand(id: lane.id, name: name, arguments: arguments, line: line, followUp: followUp)
        }
        // @dl:enable near-clone
    }

    private mutating func threadSlashCommand(
        id: String,
        name: String,
        arguments: String,
        line: String,
        followUp: Bool
    ) -> [Effect]? {
        switch name {
            case "thread": return [.startThread(from: id, text: arguments)]
            case "rename": return [.renameThread(id: id, title: arguments)]
            case "model":
                if let pickerEffects = openLaneChoices(for: "model", arguments: arguments) { return pickerEffects }
                return [.threadModel(id: id, arguments: arguments)]
            case "thinking":
                if let pickerEffects = openLaneChoices(for: "thinking", arguments: arguments) { return pickerEffects }
                return [.threadCommand(id: id, name: "thinking", arguments: arguments)]
            case "compact", "btw", "search", "sync":
                state.transcript.addUser(line)
                return [.threadCommand(id: id, name: name, arguments: arguments)]
            case "notes", "notes:all", "notes:show", "notes:edit", "notes:add", "notes:delete", "notes:search", "tasks":
                if let pickerEffects = openLaneChoices(for: name, arguments: arguments) { return pickerEffects }
                if let command = SlashCommand.named(name, in: commands), command.echoes(arguments: arguments) {
                    state.transcript.addUser(line)
                }
                return [.threadCommand(id: id, name: name, arguments: arguments)]
            case "merge", "close": return [.mergeThread(id: id)]
            case "continue": return sendToThread(Self.continueText(with: arguments), followUp: followUp)
            case "follow-up": return sendToThread(arguments, followUp: true)
            case "reload": return [.runCommand(name: "reload", arguments: arguments)]
            default:
                guard let command = resolveSlashCommand(name, line: line) else { return [] }
                if let local = builtInCommand(command.name, arguments: arguments, line: line, followUp: followUp) {
                    return local
                }
                if let pickerEffects = openLaneChoices(for: command.name, arguments: arguments) { return pickerEffects }
                if command.echoes(arguments: arguments) { state.transcript.addUser(line) }
                return [.threadCommand(id: id, name: command.name, arguments: arguments)]
        }
    }

    /// Screen-local built-in commands (`/help`, `/quit`, `/jobs`, `/sidebar`, `/verbose`), which act in whichever lane is shown.
    private mutating func builtInCommand(
        _ name: String,
        arguments: String,
        line: String,
        followUp: Bool
    ) -> [Effect]? {
        switch name {
            case "help":
                state.transcript.addUser(line)
                let help = commands.map { "/\($0.name)  \($0.summary)" }.joined(separator: "\n")
                state.transcript.addNotice(help, isError: false)
                return []
            case "quit":
                state.transcript.addUser(line)
                return [.quit]
            case "jobs": return toggleRunners(announcing: true)
            case "sidebar" where arguments == "jobs":
                state.jobsInTree.toggle()
                guard !Sidebar.isShown(state, columns: frame.columns) else { return [] }
                let where_ = state.jobsInTree ? "under the thread that started them" : "in the Jobs section"
                state.transcript.addNotice("Jobs are listed \(where_).", isError: false)
                return []
            case "sidebar": return toggleSidebar(announcing: true)
            case "verbose": return toggleVerbose()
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
        let activeThreadID = state.lane?.isThread == true ? state.lane?.id : nil
        if let activeThreadID, let effects = threadLaneCommand(line, followUp: followUp) {
            recordHistory(line, inLane: activeThreadID)
            return effects
        }
        let wasInLane = state.lane != nil
        leaveLane()
        recordHistory(line, inLane: nil)
        switch SlashInput(line) {
            case .prompt(let text):
                return submitPrompt(Self.isContinueWord(text) ? Self.continueText : text, followUp: followUp)
            case .shell(let command, let sends):
                return requireShellCommand(command) ? [.runShell(command, sends: sends)] : []
            case .command(let name, let arguments):
                if name == "main" {
                    if !wasInLane {
                        state.transcript.addNotice("Already in the main conversation.", isError: false)
                    }
                    return []
                }
                guard let command = resolveSlashCommand(name, line: line) else { return [] }
                if let local = builtInCommand(command.name, arguments: arguments, line: line, followUp: followUp) {
                    return local
                }
                if SlashCommand.named(name, in: Self.builtIn) != nil, !Self.answeredOnScreen.contains(command.name) {
                    state.transcript.addUser(line)
                }
                switch command.name {
                    case "follow-up": return submitPrompt(arguments, followUp: true)
                    case "continue": return submitPrompt(Self.continueText(with: arguments), followUp: followUp)
                    default:
                        if let pickerEffects = openLaneChoices(for: command.name, arguments: arguments) {
                            return pickerEffects
                        }
                        return runCommand(command, arguments: arguments, line: line)
                }
        }
    }

    private mutating func requireShellCommand(_ command: String) -> Bool {
        guard !command.isEmpty else {
            state.transcript.addNotice("Give a command after !, or !! to send its result.", isError: true)
            return false
        }
        return true
    }

    private mutating func resolveSlashCommand(_ name: String, line: String) -> SlashCommand? {
        guard let command = SlashCommand.named(name, in: commands) else {
            state.transcript.addUser(line)
            state.transcript.addNotice("There is no command /\(name); /help lists them.", isError: true)
            return nil
        }
        return command
    }

    /// The screen's commands whose own line is not shown: the sidebar, the job list and the details show their answer, or say it in a
    /// notice (note n28).
    static let answeredOnScreen: Set<String> = ["sidebar", "jobs", "verbose", "main"]
}
