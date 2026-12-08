# Using ask

ask is a terminal coding agent for macOS. What it gives you:

- **Many accounts, one screen.** Claude, ChatGPT (Codex), Antigravity, API keys for many services, any OpenAI-compatible server, and Apple's
  on-device model. `/model` switches between them mid-conversation.
- **A sandbox by default.** Commands and file tools can't touch ask's own files or your secret stores; you can narrow writes and the network
  further.
- **Nothing lost.** Every conversation is saved as it happens (optionally encrypted and compressed); go back to an earlier prompt with `/rewind`, or branch with `/fork`.
- **Tasks and notes.** The model keeps a task list (`tasks`, `/tasks`), and `/notes` saves your own notes as you work without interrupting a turn.
- **Your skills, MCP servers and hooks.** Skills written for other harnesses work as they are; MCP servers add tools and resources; hooks can check a run before it finishes.
- **No setup needed.** `ask config` shows every setting, its default, and where it came from.
- **Fast and light, by number.** A 100 ms cold start, 24 MiB idle, 30 MiB active, 4 ms from a key press to the screen, 8 ms from a tool call to its result: `ask --budgets` prints these budgets,
  and the release build is measured against them.

## The guide

- [Getting started](getting-started.md): install, sign in, first run, one prompt from the shell.
- [The screen and its keys](screen.md): writing prompts, stopping a turn, folding, background jobs, the commands.
- [Sessions](sessions.md): continuing, going back to an earlier prompt, forking, compaction.
- [Configuration](configuration.md): recipes first, then every setting with its default.
- [Providers and accounts](providers.md): signing in, choosing a model, several accounts, your own server.
- [The sandbox](sandbox.md): what the model can reach, and how to change it.
- [Skills and MCP servers](skills-and-mcp.md): giving the model instructions and more tools.
- [ask in an editor](editors.md): `ask serve`, for an editor that speaks the Agent Client Protocol.
- [The gateway](gateway.md): this computer's gateway key, and the browsers it trusts.
- [Wire conformance & replay playbook](wire-conformance-playbook.md): provider wire matrix, isolated proxy capture, and local replay verification.

none of it is needed to use ask.
