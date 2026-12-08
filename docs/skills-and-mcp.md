# Skills and MCP servers

## Skills

A skill is a directory with a `SKILL.md`: instructions the model loads when a task matches them. ask reads the skills of every harness you
use, so the ones you wrote for Claude Code, Codex, pi, opencode, Mistral Vibe or Copilot work here too, along with `~/.config/ask/skills`,
`.agents/skills` and `.ask/skills`.

- `ask skills` lists what was found, and anything odd about a skill.
- The model sees every skill's name and what it is for, within `skills.listBudget` characters (8,000, about 2,000 tokens): over it,
  descriptions are shortened, all to one length, keeping their "Use when…" part, and names are never dropped. A `when_to_use`
  key, as Claude Code writes it, is listed after the description. The `skill` tool also searches them by name or topic.
- `/skill:NAME request` asks for one yourself, and `/` lists them. A `/skill:NAME` later in a message attaches that skill too, drawn
  like a link so you can see it will be: type `/` at the start of any word to pick one. Each skill named is attached once; a name ask
  does not know stays text.
- A skill the model loaded stays in the conversation when ask clears old tool output to save room; after a compaction, the
  summary names the skills that were loaded, so the model loads them again when it still needs them.
- A skill only gives instructions; it grants no permission.
- **A project's skills load only once you trust them**: run `ask trust --skills` at a terminal, another one than ask's (its `!`
  commands have no terminal, as the model's do not, so `ask trust` refuses there). A running ask offers the skills you trusted at
  your next message, naming them to the model once, with no restart. Trust covers the `SKILL.md` file: when it changes, it needs
  trusting again. The files beside it (scripts, references) are not covered; the model reads
  or runs them only as it would any file in the repository, under the sandbox and your approvals.

On a managed machine, skills an organisation puts in `/Library/Application Support/ask/skills` (`/etc/ask/skills` on Linux) are offered
too, as the source `organisation`. With `policy.managedSkillsOnly` they are the only ones (see [configuration](configuration.md)).

`skills` in [configuration](configuration.md#skills) turns them off, changes the count, or limits where ask looks.

## MCP servers

An MCP server offers the model more tools: a program ask starts, or a service at a URL. Name it under `mcp` in your own
`~/.config/ask/config.json`:

```json5
{
  mcp: {
    github: { command: "github-mcp-server", args: ["stdio"], env: { GITHUB_TOKEN: "${GITHUB_TOKEN}" } },
    docs: { url: "https://example.com/mcp", headers: { Authorization: "Bearer ${DOCS_TOKEN}" } },
  },
}
```

`${NAME}` takes the value from your environment, so a token need not be written in the file.

- Its tools reach the model as `mcp__github__<tool>`. The servers connect when you send your first message, not when ask starts, so an idle ask holds none of them; that message
  waits for them, ten seconds at most, and a slower one joins when it is ready. One block then says how many connected and why any failed;
  `/mcp` shows each server, how many tools it offers, and how to choose them.
- A server you name runs **outside** ask's sandbox, so naming it is your consent; `"sandbox": true` puts it inside, with the network
  open. A project's file can name one only once you have trusted it (`ask trust`), and that one runs inside ask's sandbox. It can also turn one of yours off, or narrow its tools, for that project alone: `{"mcp": {"xcode": {"enabled": false}}}`
  changes your `xcode` server without replacing it ([Configuration](configuration.md#mcp)).
- A server with many tools (more than 16) is offered through a search, to keep the model's prompt short. `tools: [...]` keeps only the ones
  you name, and `mode` and `maxDirectTools` change how they are offered ([Configuration](configuration.md#mcp)).
- A tool the server marks as destructive is asked about before its first use in a session.
- While a server's tool runs, what the server says of how far it has got shows on the block's header, such as `50% · indexing`, and
  goes when the call ends. `ask -p` asks servers for none.
- A server that has **resources** (documents it serves by URI, such as apple-docs' pages) offers the model one more tool,
  `server_resource`, while it is connected: the server alone lists its resources and URI templates, and a URI reads one. It is refused
  in a narrowed session, as the server's tools are.
- You can attach a resource yourself: type `@server:` and the list shows that server's resources and URI templates (typing narrows it; choosing a template inserts its fixed prefix so you can fill in the rest), then send. Each
  `@server:uri` in your message (including messages queued during a turn) is read when the turn takes it and given to the model after your text, up to 64 KB each. When the server supports resource subscriptions, ask subscribes to the resources you attach and shows a notice in the screen when one changes or when the server's resource list changes. Files keep `@path`
  and `@file:12-30`.
- Built-in MCP server presets can be enabled with `"presets": ["swift"]` in your configuration, which connects `apple-docs` and `swift-search` (see [Configuration](configuration.md)).
