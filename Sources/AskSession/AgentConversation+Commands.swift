internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation

/// The commands the screen offers beyond its own `/help` and `/quit`.
extension AgentConversation {
    var commands: [SlashCommand] {
        // @dl:accept -- a table of command names and summaries; the entries are the data, and they read alike because every command has a name and a sentence
        // @dl:accept -- a table of command names and summaries; the entries are the data, and they read alike because every command has a name and a sentence
        // @dl:accept -- screen and conversation command tables match only because tables of data read alike
        [
            // @dl:accept -- this table's head matches the built-in table's head; the entries are the data
            SlashCommand(
                name: "config",
                summary:
                    "Edit settings, /config show to read them with their sources, /config openers for the commands allowed always.",
                // @dl:accept -- a test's command table reads like this one: names, sentences and categories are the data
                takesChoices: true,
                // @dl:accept -- a test's command table reads like this one: names, sentences and categories are the data
                category: .configuration,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "compact",
                summary: "Summarise the conversation now, keeping the recent messages.",
                duringTurn: .afterTurn
            ),
            SlashCommand(
                name: "new",
                summary: "Start a new session; the previous session stays saved.",
                duringTurn: .afterTurn
            ),
            SlashCommand(
                name: "model",
                summary:
                    "Choose a model from every account you are signed in to, or /model [CONNECTION] MODEL, or /model reset.",
                takesChoices: true,
                category: .model,
                duringTurn: .atOnce,
                summarises: true
            ),
            SlashCommand(
                name: "thinking",
                summary: "Choose how hard the model thinks: the efforts it takes, or /thinking LEVEL.",
                takesChoices: true,
                category: .model,
                duringTurn: .atOnce,
                summarises: true
            ),
            SlashCommand(
                name: "login",
                summary: "Sign in to a provider with an account or an API key, without leaving: /login PROVIDER.",
                takesChoices: true,
                category: .model,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "logout",
                summary: "Sign out of one account, or /logout all, without leaving.",
                takesChoices: true,
                // @dl:accept -- the command list is a table: each entry a name, a sentence and when it runs
                category: .model,
                duringTurn: .atOnce
            ),
            // @dl:accept -- a resume entry belongs to both command tables; the conversation's sentence names its own arguments
            // @dl:accept -- a resume entry beside the screen's built-ins shares a table's shape; the sentences are the data
            SlashCommand(
                name: "resume",
                summary: "Choose a session, or /resume NAME, PREFIX or PATH.",
                takesChoices: true,
                duringTurn: .afterTurn
            ),
            // @dl:accept -- the conversation's list reads alike entry to entry because every entry is a name and a sentence
            // @dl:accept -- a tree entry beside the screen's follow-up shares a command table's shape; the sentences are the data
            SlashCommand(
                name: "rewind",
                summary: "Go back to before a prompt: choose it, or /rewind N. Also /tree.",
                // @dl:accept -- the command list is a table: each entry a name, a sentence and when it runs
                takesChoices: true,
                duringTurn: .afterTurn
            ),
            // @dl:disable near-clone -- a table of commands is data: each entry a name, a sentence and when it runs
            // @dl:disable structural-clone -- SlashCommand rows match threadCommands by constructor shape
            // @dl:accept -- a table of commands: each entry a name, a sentence and when it runs, as the threads' table
            SlashCommand(
                name: "encrypt",
                summary: "Encrypt this session's file, or /encrypt off (ADR-0138).",
                takesChoices: true,
                // @dl:accept -- the conversation's list reads alike entry to entry because every entry is a name and a sentence
                duringTurn: .afterTurn
            ),
            SlashCommand(
                name: "fork",
                // @dl:accept -- the conversation's list: every entry is a name and a sentence
                summary: "Continue in a new session: /fork, or /fork N from before prompt N. The original stays.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "tasks",
                summary: "Tasks: /tasks [all|ready|search TEXT|t3|link t3 n1|unlink t3 n1|verify t3].",
                // @dl:accept -- the command list is a table: each entry a name, a sentence and when it runs
                takesChoices: true,
                duringTurn: .atOnce
                    // @dl:accept -- the conversation's list reads alike entry to entry because every entry is a name and a sentence
            ),
            SlashCommand(
                name: "btw",
                summary:
                    "Ask beside the conversation, even during a turn: /btw QUESTION. The answer does not join the conversation.",
                category: .model,
                duringTurn: .atOnce
            )
            // @dl:enable structural-clone
            // @dl:enable near-clone
        ] + threadCommands + [
            SlashCommand(
                name: "notes",
                summary:
                    "Notes: /notes TEXT adds one, /notes picks one, /notes:all, :show, :edit, :delete, :search, :link, :unlink, :promote.",
                takesChoices: true,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "ideas",
                summary: "Ideas: /ideas lists ideas, /ideas TEXT adds one, /ideas:all, :search, :promote.",
                takesChoices: true,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "mcp",
                summary:
                    "Show the MCP servers: which are connected and how many tools each offers; /mcp login NAME signs in to one.",
                category: .tools,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "reload",
                summary: "Switch to a newly built ask, keeping this session. /reload now stops jobs.",
                category: .tools,
                duringTurn: .afterTurn
            )
        ] + workCommands
    }

    func command(
        _ name: String,
        arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> Task<Void, Never> {
        Task {
            switch name {
                case "config":
                    let scope = arguments.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if scope == "user" || scope == "project" {
                        await self.openConfigEditor(ConfigEditor.Scope(rawValue: scope) ?? .user, update: update)
                    } else if scope.hasPrefix("openers") {
                        self.openersCommand(arguments, update: update)
                    } else {
                        await self.showConfiguration(update: update)
                    }
                case "compact":
                    self.keepAwake.turnStarted()
                    await self.compact(update: update)
                    self.keepAwake.turnEnded()
                case "new": await self.newSession(arguments: arguments, update: update)
                case "resume": await self.resumeSession(arguments: arguments, update: update)
                // @dl:accept -- a dispatch table: each case hands one command name to its handler; the names are the data
                case "rewind", "tree": self.tree(arguments: arguments, update: update)
                // @dl:accept -- a dispatch table: each case hands one command name to its handler
                case "fork": await self.forkSession(arguments: arguments, update: update)
                case "encrypt": await self.encrypt(arguments: arguments, update: update)
                case "model": await self.model(arguments: arguments, update: update)
                case "thinking": await self.thinking(arguments: arguments, update: update)
                case "login": await self.login(arguments: arguments, update: update)
                case "logout": await self.logout(arguments: arguments, update: update)
                case _ where Self.isNotesOrIdeasCommand(name):
                    self.notes(command: name, arguments: arguments, update: update)
                case "tasks":
                    let tree = session.withLock { $0?.tree }
                    await self.runTasksCommand(arguments: arguments, tree: tree, update: update)
                case "btw": await self.aside(arguments, update: update)
                case "thread": await self.startThread(arguments, update: update)
                case "threads": self.showThreads(arguments, update: update)
                case "sessions": self.sessionsCommand(arguments, update: update)
                case "tell": self.tellCommand(arguments, update: update)
                case "merge", "close":
                    update(.notice("/\(name) merges a thread back: type it in the thread's lane.", isError: false))
                case "rename":
                    update(.notice("/rename TITLE names a thread: type it in the thread's lane.", isError: false))
                case "sync":
                    update(
                        .notice(
                            "/sync shares a thread's work with its parent: type it in the thread's lane.",
                            isError: false
                        )
                    )
                case "mcp": self.mcpCommand(arguments, update: update)
                case "reload": await self.reload(arguments: arguments, update: update)
                default:
                    if await !self.workCommand(name, arguments: arguments, update: update) {
                        update(.notice("There is no command /\(name).", isError: true))
                    }
            }
            update(.runEnded)
        }
    }

    /// Reads the configuration again, so a change is announced here as it would be before a prompt, then shows it.
    func showConfiguration(
        update: @Sendable (ConversationUpdate) -> Void,
        noticeUpdate: (@Sendable (ConversationUpdate) -> Void)? = nil
    ) async {
        await refreshSettings(update: update, noticeUpdate: noticeUpdate)
        let settings = current.withLock { $0.settings }
        let lines = settings.report(userFile: source.loader.userPath, projectFile: source.loader.projectPath)
        let report = ConversationUpdate.notice(lines.joined(separator: "\n"), isError: false)
        if let noticeUpdate { noticeUpdate(report) } else { update(report) }
    }

    /// Compacts at the user's request, whatever the context's size. Nothing is made up: with nothing recorded, or
    /// nothing before the recent messages, it says so.
    private func compact(update: @escaping @Sendable (ConversationUpdate) -> Void) async {
        guard recordedSession(orSay: "Nothing to compact yet.", update: update) != nil else { return }
        do {
            await refreshSettings(update: update)
            let checked = try self.recorder()
            try await agentLoop().compactNow(in: checked) { self.deliver($0, to: update) }
        } catch {
            report(error, to: update)
        }
    }
}
