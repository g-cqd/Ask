internal import TerminalKitCodecs
internal import TerminalKitInput
internal import TerminalKitText

// What each conversation update does to the screen; apart from ScreenController.swift to keep each file
// under the 250-line ceiling and the type body under 200 lines.
extension ScreenController {
    /// Applies an initial batch of updates (such as session resume replay) and settles any
    /// thinking clock left open if the screen is idle.
    mutating func applyOpening(_ updates: [ConversationUpdate]) {
        for update in updates { handle(update) }
        if !state.running { state.transcript.finishThinking() }
    }

    mutating func apply(_ update: ConversationUpdate) -> [Effect] {
        if update.showsTheModelIsBack { modelIsBack() }
        switch update {
            case .batch(let updates): return updates.flatMap { apply($0) }
            case .userPrompt(let text): replayPrompt(text, historyText: text)
            case .systemPrompt(let text): state.transcript.addPromptOrMessage(text)
            case .submitPrompt(let text): return submitPrompt(text, followUp: false)
            case .pictureAttached, .promptPictures: applyPicture(update)
            case .assistantText(let text): state.transcript.addAssistantText(text)
            case .thinkingText(let text): state.transcript.addThinkingText(text)
            case .thinkingFinished: state.transcript.finishThinking()
            case .toolStarted, .toolFinished: return applyTool(update)
            case .jobOutput(let job): state.transcript.updateJob(job)
            case .toolProgress(let id, let text): state.transcript.noteProgress(text, id: id)
            case .notice(let text, let isError):
                state.transcript.addNotice(HomePath.abbreviate(text, home: options.home), isError: isError)
            case .choiceSummary(let text):
                state.transcript.addChoiceSummary(HomePath.abbreviate(text, home: options.home))
            case .detail(let text): receive(detail: HomePath.abbreviate(text, home: options.home))
            case .requestExit(let exit): state.exitRequest = exit
            case .label, .labelVariants, .sandboxActive, .sessionIdentity, .conversationName, .status, .turnSpent,
                .context, .gitStatus, .branchPullRequest, .referencesResolved:
                applyStatusLine(update)
            case .runners(let list): setRunners(list)
            case .runnerActivity(let seen): state.runnerActivity.merge(seen) { Swift.max($0, $1) }
            case .runnerOutput: break
            case .files(let list): return receive(files: list)
            case .skills(let list): receive(skills: list)
            case .choices(let command, let rows): return receive(command: command, choices: rows)
            case .choicesStale(let command): staleChoices(command)
            case .configEditor(let snapshot): return receive(config: snapshot)
            case .askInput(let id, let prompt, let secret, let transient):
                askInput(id: id, prompt: prompt, secret: secret, transient: transient)
            case .editDraft(let text):
                fill(draft: text)
                // Closed as if the person had closed it on this word, so typing in the draft does not open it again.
                state.picker = nil
                state.pickerDismissedAt = choiceTrigger()?.trigger.range.lowerBound
            case .fillDraft(let text):
                fill(draft: text)
                // A draft that is a command with a list opens it, without waiting for a key.
                return refreshPicker(screenRows: pickerScreenRows, at: .now)
            case .promptAccepted(let id, let text):
                replaceQueuedPrompt(id: id, text: text)
            case .returnQueuedPrompts: returningInput = true
            case .clearConversation: clearConversation()
            case .askApproval(let id, let question, let kind, let detail):
                return ask(id: id, question: question, kind: kind, detail: detail)
            case .askQuestions(let id, let questions): return askQuestions(id: id, questions: questions)
            case .asideStarted, .asideFinished: applyAside(update)
            case .threadStarted, .threadMerged: state.transcript.addThreadBlock(update)
            case .focusThread: break  // the lane's own: see ``deliver(_:)``
            case .compacting, .compactionFinished, .reconnecting, .connectingMCP, .waitingForNetwork, .connectionStatus:
                applyBackgroundWork(update)
            case .thread(let id, let inner): return applyThread(id, inner)
            case .runEnded: return runEnded()
            case .besideEnded: besideEnded()
            case .promptRefused(let id): refuseQueuedPrompt(id: id)
            case .promptWithdrawn(let id, let withdrawn): promptWithdrawn(id: id, withdrawn: withdrawn)
        }
        return []
    }

    private mutating func applyAside(_ update: ConversationUpdate) {
        if case .asideStarted(let id, let question, let name) = update {
            state.transcript.startTool(name: name, summary: question, id: id)
            state.transcript.markAside(id: id)
        } else if case .asideFinished(let id, let status, let answer) = update {
            state.transcript.finishTool(status, output: answer, id: id)
        }
    }

    /// A tool's start or end. Called with those two updates only.
    private mutating func applyTool(_ update: ConversationUpdate) -> [Effect] {
        if case .toolStarted(let name, let summary, let id, let input, let command, let path, _) = update {
            state.transcript.startTool(
                name: name,
                summary: summary,
                id: id,
                fullInput: input,
                command: command,
                path: path
            )
            // A tool the model calls is named as an identifier; `!` is only ever the person's own command (note n56).
            if name == "!", let id, let index = state.transcript.toolBlocks[id] {
                state.transcript.personCommandBlocks.insert(index)
            }
        } else if case .toolFinished(let status, let output, let id, let job, let replacements, let images) = update {
            state.transcript.finishTool(
                status,
                output: output,
                id: id,
                backgroundJob: job,
                replacements: replacements,
                images: images
            )
            if let job { return [.watchJob(id: job)] }
        }
        return []
    }

    /// What the status line shows: the label, the sandbox, the session's colour, the detail and the context. Called with those
    /// updates only.
    /// The `#123` of a sent message that resolved: drawn as tokens from now on (roadmap 0186).
    private mutating func addResolved(_ names: [String]) {
        state.resolvedReferences.formUnion(names)
        refreshTokens()
    }

    private mutating func applyStatusLine(_ update: ConversationUpdate) {
        switch update {
            case .label(let text):
                state.label = text
                state.labelVariants = []
            case .labelVariants(let forms):
                guard let first = forms.first else { break }
                state.label = first
                state.labelVariants = forms
            case .sandboxActive(let active): state.sandboxed = active
            case .sessionIdentity(let seed): state.sessionIdentity = seed
            case .conversationName(let name): state.conversationName = name
            case .status(let text): state.detail = text
            case .turnSpent(let spend): state.turnSpend = spend
            case .context(let text, _, _): state.context = text
            case .gitStatus(let forms): state.gitStatus = forms
            case .branchPullRequest(let number): state.branchPullRequest = number
            case .referencesResolved(let names): addResolved(names)
            default: break
        }
    }

    /// The list `command` showed is out of date: kept, marked so, and asked for again when it is next opened.
    private mutating func staleChoices(_ command: String) {
        state.choices[command]?.stale = true
        asking.remove(command)
    }

    /// The terminal tab's title as the screen now has it (note n60).
    var tabTitle: String { tabTitle(spinner: nil) }

    /// The tab's title with `spinner`'s frame leading it, while a long action runs (note n61).
    func tabTitle(spinner: String?) -> String {
        TabTitle.text(name: state.conversationName, workspace: options.workspace, spinner: spinner)
    }

    private mutating func clearConversation() {
        state.transcript.removeAll()
        state.conversationName = nil
        clearSelection()
        state.detail = ""
        state.context = ""
        // The last turn's spend was the previous conversation's (roadmap 0239): /new and /resume start without it.
        state.turnSpend = nil
        state.scrollback = 0
        state.reconnecting = false
        state.waitingForNetwork = false
        state.connectionPhase = .idle
        // Another session's threads may reuse the same ids (`thread-1`, ...); clear per-session thread views and metadata so
        // restored history is never appended onto the previous session's thread transcript or stale label.
        history = PromptHistory()
        threadHistories.removeAll()
        threadSawInitialTask.removeAll()
        state.threads.removeAll()
        state.threadLabels.removeAll()
        state.threadContexts.removeAll()
        state.mergedAt.removeAll()
        state.expiredMerged.removeAll()
        state.threadAskedAt.removeAll()
        state.popped = nil
    }
}
