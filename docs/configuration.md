# Configuration

ask works without any configuration. When you want to change something, put it in a `config.json`:

- `~/.config/ask/config.json` for you, everywhere (or `$XDG_CONFIG_HOME/ask/config.json`);
- `.ask/config.json` in a project, for that project only.

The file is JSON, or JSON5 if you like comments, unquoted keys and trailing commas. Set only what you want to change; everything else keeps
its default. To see what is in force and where each value came from, run:

```sh
ask config
```

Inside ask, `/config` opens an editor for the same settings, and `/config show` re-reads the files and shows them. A change made
there touches only the setting it sets: your comments, trailing commas and key quotes stay as you wrote them, a new setting is
written in your file's style, and a removed one takes the comment lines above it. ask watches the files while it
runs: a saved change applies at once, to a running turn from its next request, and your draft is left as it is (`/verbose` lists
what changed). A project file is noticed even when its `.ask` folder did not exist when ask started. If an edit is broken, ask
says so and keeps the previous settings.

## Common recipes

Use a particular model by default:

```json5
{ model: "claude-sonnet-5-5" }
```

Think harder by default (the model must support the level; see [Providers and accounts](providers.md#thinking)):

```json5
{ thinking: "high" }
```

Keep tool output and thinking open instead of folded:

```json5
{ ui: { fold: { tools: false, thinking: false } } }
```

A plainer screen, with no tinted blocks, padding or separator:

```json5
{ ui: { tint: false, padding: false, separator: false } }
```

Let the terminal handle the mouse (its own selection and scrolling):

```json5
{ ui: { mouse: false } }
```

Make one Esc enough to stop a running turn, or keep Esc out of it entirely:

```json5
{ ui: { stopTwice: [] } }                               // one Esc stops the turn
{ ui: { stopKeys: "ctrl-c" } }                          // only Ctrl+C stops it
```

Compact the conversation earlier, at half of the model's context window:

```json5
{ compactAt: 0.5 }
```

Keep commands from writing outside the project, and off the network:

```json5
{ sandbox: { write: "workspace", network: "none" } }
```

Let commands read `~/.aws` (hidden by default), in your own file:

```json5
{ sandbox: { readable: ["~/.aws"] } }
```

Run commands with fish instead of bash:

```json5
{ environment: { shell: "fish" } }
```

## Where a value comes from

Layers apply in this order, each one overriding the one before:

1. ask's defaults;
2. your organisation's defaults, on a managed machine (see below);
3. your file, `~/.config/ask/config.json`;
4. the project's file, `.ask/config.json`;
5. environment variables: `ASK_MODEL`, `ASK_PROVIDER`, `ASK_THINKING`, `ASK_MAX_TURNS`, `ASK_COMPACT_AT`;
6. command-line flags: `--model`, `--provider`, `--thinking`, `--max-turns`, `--compact-at`, `--network`, `--write`, `--read`,
   `--no-sandbox`, `--yes`, `--yolo`, `--allow`, `--ask`;
7. your organisation's requirements, on a managed machine.

Inside a section such as `ui`, a layer replaces only the keys it sets. A later file adds to an earlier one and never wipes it:

- a list that protects adds up: `sandbox.hide` and `environment.withhold` keep every layer's entries;
- `sandbox.write`, `sandbox.read` and `sandbox.network` only narrow: you get what every layer allows;
- `mcp` goes by server name: a server the project defines in full replaces yours of that name, and an entry with no `command` or
  `url` changes one of yours (see [`mcp`](#mcp)); servers it does not name are kept;
- the settings marked "Your own file only" come from your file alone, so a project can neither add to nor replace them.

**A project's file is ignored until you trust it.** It comes from a repository, so it could have been written by anyone. Run `ask trust` in
the project, at a terminal (not through ask's `!`, which has none, as the model's commands do not), to trust it as it is now; a
running ask reads it at your next message; if it changes, it is ignored again until you trust it again. `ask untrust` stops
trusting it. Some settings can only come from your own file, as the tables below say.

`docs/config.example.jsonc` holds every setting below with an example value and its default, generated from the code so it never
drifts; copy from it only what you want to change.

### On a machine your organisation manages

An administrator can put two files in `/Library/Application Support/ask` (`/etc/ask` on Linux), each written exactly like your
`config.json`, with every key available:

- `defaults.json` sets where you start: your own file, the project's, variables and flags change it as usual;
- `requirements.json` is applied after everything else, so nothing you set changes it. Each key keeps its rule: a required
  `sandbox.network` or `sandbox.write` can still be narrowed by you but not widened, even by a flag, and a required
  `environment.withhold` keeps its entries while yours are added.

Each may have drop-ins, `defaults.d/*.json` and `requirements.d/*.json`, applied after it in name order. `ask config` shows a key
they set with the file's path and "required by your organisation" or "your organisation's default". ask trusts these files only when
they and their folder belong to root and nobody else may write them; a file that does not, or that is not a valid configuration,
stops ask with a message naming it, rather than being skipped. While ask runs, what is required holds: `/model` and `/thinking`
refuse to change a required model, provider or thinking level, a resumed session's model gives way to the required one, and `/config`
shows a required row as not editable and does not save it.

An MDM can do the same with a configuration profile: a custom settings payload for the preference domain `studio.aemi.ask`
holding a `requirements` dictionary, a `defaults` dictionary, or both, each written with the keys of `config.json`. ask reads the
machine's profile, then the person's, after the files above; `ask config` names them as `…/studio.aemi.ask.plist: requirements`. A
key in the payload other than those two, or the `Payload…` keys macOS adds itself, stops ask, so that a misspelt `requirments` does not
leave the machine unmanaged; so does a date or data value, which `config.json` has no way to write.

ask writes what an administrator needs for this, from its own list of settings, so it always matches the version that wrote it:

```sh
ask config --mdm-schema jamf > ask-jamf.json         # Jamf Pro: Application & Custom Settings, custom schema
ask config --mdm-schema manifest > studio.aemi.ask.plist  # ProfileManifests: iMazing Profile Editor, ProfileCreator
ask config --mdm-profile --requirements requirements.json --defaults defaults.json --organization "Example" > ask.mobileconfig
```

The schemas describe every key with its type, choices, default and help. `--mdm-profile` checks both files as ask would read them
and writes nothing when ask would refuse them. A property list has no `null`, so a "no limit" such as `"maxTurns": null` cannot go in a
profile: it is refused, and belongs in `requirements.json` or `defaults.json`.

`requirements.json` may also hold a `policy` section, which no other file may set:

| Key | What it does | Default |
| --- | --- | --- |
| `allowNoSandbox` | `false` refuses `--no-sandbox` and `--yolo`. | `true` |
| `allowYes` | `false` refuses `--yes` and `--yolo`. | `true` |
| `providers` | The connections ask may use, by the name `/model` takes, such as `["work"]`; `*` matches anything. | any |
| `models` | The models ask may use, by id, such as `["claude-*"]`; `*` matches anything. | any |
| `mcpServers` | The MCP servers ask may use, by what they are rather than their name: a URL such as `"https://mcp.example.com/*"`, or a command and its arguments separated by blanks, such as `"npx -y @example/*"`. A server none matches is switched off, and ask says so when it starts. | any |
| `managedHooksOnly` | `true` lets only the organisation's documents (`requirements.json`, `defaults.json`, their drop-ins and a profile) set a hook command: `hooks.check` set anywhere else is replaced by theirs, or off, and ask says so. | `false` |
| `managedSkillsOnly` | `true` offers only the skills in the organisation's `skills` folder, beside `requirements.json`; the person's and the projects' are not. The folder must belong to root and be writable by nobody else, as the documents must; otherwise no skill is offered, and ask says why. | `false` |
| `gatewayAllowed` | `false` keeps this computer from sharing its sessions with a [gateway](gateway.md), whatever `gateway.enabled` says. | `true` |
| `gatewayApprovals` | `false` leaves approvals to the person at the computer: a controller through the gateway cannot answer them. | `true` |
| `gatewayStart` | `false` keeps a controller through the gateway from starting sessions, even in `gateway.folders`. | `true` |
| `minimumVersion` | The oldest [Semantic Version](https://semver.org) of `ask` allowed to run, such as `"0.1.0-alpha.1"` or `"0.2.0"`. An older binary refuses to start. | none |
| `sessionRetentionDays` | Whole number of days (`1` or more) to keep recorded sessions before purging older session logs and sidecars at launch. Sessions open in a running `ask` are left untouched. | none |

A profile's `requirements` may hold it too. A run, or a `/model` choice, that the policy does not allow stops with a message naming it
and the file. A later drop-in replaces a
policy key an earlier document set, as for every other key.

## Older names

Some settings were renamed on 2026-10-30. A file that uses an old name still loads, as the new name, and ask says so once at the start;
`/config` writes the new names when it saves.

| Old | New |
|---|---|
| `ui.promptRows`, `ui.prompt` | `ui.inputRows`, `ui.inputPrefix` |
| `ui.tools`, `ui.thinking`, `ui.code` (`"folded"`/`"open"`), `ui.codeFoldLines` | `ui.fold.tools`, `ui.fold.thinking`, `ui.fold.code` (`true`/`false`), `ui.fold.codeLines` |
| `ui.localizedDurations` (`"on"`/`"off"`) | `ui.durations` (`"words"`/`"clock"`) |
| `ui.timeout`, `ui.interruptKeys`, `ui.interruptSendsQueued` | `ui.showTimeout`, `ui.stopKeys`, `ui.queuedOnStop` |
| `ui.escapeInterruptRequiresConfirmation`, `ui.abortTurnRequiresConfirmation` | `ui.stopTwice` |
| `ui.jobAutoReturnWhenFocused` | `ui.leaveFinishedJob` |
| `ui.onlyUsefulModels` (`"on"`) | `ui.listAllModels` (`false`) |
| `keepAwake: "system"`, `keepAwake: "display"` | `keepAwake: "working"`, plus `keepDisplayAwake: true` for the display |
| `sandbox.denyRead`, `sandbox.allowRead`, `sandbox.allowWrite` | `sandbox.hide`, `sandbox.readable`, `sandbox.writable` |
| `approvals.scope` (`"narrowing-only"`) | `approvals.remember` (`"narrowing"`) |
| `skills.maxAdvertised` | `skills.maxListed` |

Switches are `true` or `false`; `"on"` and `"off"` are still read.

## Every setting

### Top level

| Key | Default | What it does |
|---|---|---|
| `model` | the provider's default | The model to use. `/model` changes it for the session. |
| `provider` | the first account that can answer | The connection to use: `anthropic`, `codex`, `agy`, `apple`, a named connection, or an entry of `providers.json`. See [Providers and accounts](providers.md). |
| `thinking` | `default` | How much the model thinks: `default` (whatever the provider does), `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`. |
| `maxTurns` | `null` | The most model requests one prompt may make before ask stops it, or `null` for no limit (`ASK_MAX_TURNS=none`). |
| `compactAt` | `0.75` | When the conversation is summarised to make room: a share of the model's window up to `1` (`0.75`, in whole percents), a number of tokens above it (`150000`), or `0` for only when the window is full. Whatever you set, ask compacts before a request would not fit. |
| `keepAwake` | `"working"` | When ask keeps the Mac from sleeping when idle: `"working"` while a prompt runs or a background job does, `"always"` for as long as ask runs, working or not, `"off"` never. Released as soon as there is no reason left, and when ask exits. It keeps the Mac from sleeping, not from restarting: to hold a restart or an update's restart while ask runs, turn on your terminal's own prompt before closing a window that runs a process (Terminal: Settings › Profiles › Shell › Ask before closing). |
| `keepDisplayAwake` | `false` | Whether the display stays on too, whenever `keepAwake` holds the Mac. |
| `sessionEncryption` | asked at first start | Whether new sessions are encrypted (ADR-0138): `"on"`, `"off"`, or `"ask"` when each begins. Encrypted sessions open only with your password or recovery code; ask shows the recovery code once, when it makes the keys. A workspace's file overrides yours either way. `/encrypt on` rewrites the current session encrypted and removes its pictures' unencrypted copies when no other session names them; the drive may still hold the file's old blocks until they are reused, as with any deleted file. |
| `sessionCompression` | `false` | Whether session files are compressed (about half their size). A compressed or encrypted file is no longer readable with `cat`. |
| `sessionCompressAfterDays` | `14` | Automatically compress plain session files older than this many days in the background at `ask` startup (`0` disables it). Resuming an archived session transparently decompresses it when `sessionCompression` is `false`. |
| `sessionPassword` | asked at first start | `"remember"` keeps the key your password opens in the keychain, so no password is asked at start; `"everyStart"` asks it at every start. |
| `codemode` | `true` | Whether the model may run one script over the tools in place of many calls (see [Codemode](sandbox.md#codemode)). `false` (or `"off"`) leaves it only the tools themselves. |
| `taskScope` | `session` | Whose task list the `tasks` tool and `/tasks` use: each session's own (kept beside it, forked with it), or `"workspace"` for one list every session of the project shares. Kept as the session is: plain, compressed or encrypted. |
| `credentials` | `"auto"` | Where your API keys and sign-in tokens are kept: `"keychain"` in the macOS Keychain (only ask can read them without you being asked), `"file"` in `~/.config/ask/credentials.json`, or `"auto"`: the Keychain for a signed build of ask, the file for an unsigned one, whose every rebuild the Keychain would ask about. Emails, expiry dates and account names stay in the file either way. Changing it moves what is stored. Your own file only. |
| `presets` | none | Sets of MCP servers ask knows, added to the file's `mcp`: `["swift"]` connects apple-docs (Apple's documentation, from its public instance) and swift-search (your Swift code; it runs `swift-search mcp`, so it must be on your PATH). A server the file names itself wins, and a change such as `"mcp": {"apple-docs": {"enabled": false}}` applies to the preset's. A project's file may name a preset, as it may name servers: it is read only once you trust the project. |
| `modelScopes` | none | Which providers may serve a repository, by its folder, remote or git identity; the first rule that matches decides. See [`modelScopes`](#modelscopes). Your own file only. |
| `sandbox` | on, see below | What the model's tools may read, write and reach. |
| `ui` | see below | How the screen looks and behaves. |
| `skills` | see below | Which skills are offered to the model. |
| `mcp` | none | MCP servers whose tools are offered to the model. |
| `environment` | see below | What commands inherit from your environment, and which shell runs them. |

### `ui`

Switches take `true` or `false` (the older `"on"` and `"off"` still work).

| Key | Default | What it does |
|---|---|---|
| `mouse` | `true` | ask handles clicks, selection and the wheel. `false` leaves them to the terminal. |
| `copyOnSelect` | `true` | A finished selection is copied at once. |
| `fold` | see below | Which blocks start folded, as an object: `"fold": {"tools": false}`. |
| `fold.tools` | `true` | Tool calls start folded to one line (`false` shows their output). A compaction's summary starts folded either way, like thinking; a click or the fold key opens it. |
| `fold.thinking` | `true` | The model's reasoning starts folded to one line. |
| `fold.code` | `true` | Long code blocks start folded. |
| `fold.codeLines` | `20` | How many lines make a code block long (never more than half the screen). |
| `fold.outputLines` | `200` | A tool's output with more lines than this keeps its head and tail and folds its middle; a click on the marker, or Ctrl+G, shows it. At least 2. |
| `fold.outputBytes` | `32768` | The same, in bytes: each end keeps half. At least 64. |
| `scrollLines` | `3` | Lines per wheel step. |
| `inputRows` | `6` | How many rows the input grows to before it scrolls (at most a third of the screen). |
| `sidebar` | `"closed"` | Whether the runner sidebar starts `"open"` (wide screens only). |
| `sidebarLayout` | `"adaptive"` | Where the open sidebar goes: `"full"` beside the transcript, its whole height; `"bottom"` in a band with the input, six rows or more for many runners (at most a third of the screen), so the transcript keeps the whole width and the status line's counts move to its end; `"adaptive"` the band where the full sidebar would leave the transcript under 100 columns, beside it elsewhere. Screens under 18 rows keep it beside the transcript. |
| `sidebarJobs` | `"tree"` | Where the sidebar lists the jobs a thread started: `"tree"` under the thread, or `"section"` with every job in the Jobs section. `/sidebar jobs` switches it for the run. |
| `inputPrefix` | none | Text the input line starts with, such as `"> "`. By default the input is marked by its tint. |
| `tint` | `true` | Tinted backgrounds for the input, your messages and tool calls. |
| `appearance` | `"auto"` | Where the tints come from. `auto` mixes them, and the grey of secondary text, from your terminal's own colours and follows them when macOS switches between light and dark; `light` or `dark` fixes them and asks the terminal nothing. |
| `separator` | `true` | A box around the input: rounded corners, a border down each side, and the command and file lists above it. `false` draws the input on its tint instead. |
| `sessionTint` | `"both"` | Where the session's colour (`sessionColor`) shows: `"both"`, the status line's background and the input box's border, lighter; `"status"` or `"input"`, only there; `"none"`. Where it does not show, the box is the grey of secondary text. |
| `paths` | `"short"` | Paths in the model's replies and reasoning: `"short"` shows one inside the project relative to it, and one sharing a folder at most `pathAncestors` levels above it from there (`../other/a.md`); `"asWritten"` keeps the text. Either way an absolute or `~/` path is a link, and a relative one is a link when it is a file or folder in the project (nothing outside it is looked for). Copying takes the path as the model wrote it. Your own messages are left as written. |
| `pathAncestors` | `2` | How many folders above the project a path may share one with to be shown from there; `0` for inside the project only, `null` for no limit. |
| `padding` | `true` | A row of padding around each block. |
| `markdown` | `true` | Markdown everywhere it can be: the model's replies and reasoning and your own messages are drawn as Markdown (headings, emphasis, lists, quotes, tables, links), and your draft is coloured as you type, every character kept as typed. A selection still copies what was written. `false` shows all of it as written. |
| `highlight` | `true` | Fenced code coloured by the language its fence names (` ```swift `, ` ```sh `, ` ```c++ `…), the text of a file `read` shows or `write` puts, by the file's extension (or its `#!` line), an open command block's shell and embedded heredoc bodies (coloured by the program reading them, the file they write, or their `#!` line), and a tool's output that is JSON or a unified diff (a diff's rows tinted as an edit's), in your terminal's own palette, so the colours follow its theme. A language ask does not know is drawn plain. `false` draws code in one colour. |
| `durations` | `"words"` | Elapsed times as `1 hr, 40 min` (`"words"`) or `1:40:00` (`"clock"`), and a command's limits as `timeout 2 min` or `timeout 2:00`. |
| `spinner` | `"line"` | The spinner: `line`, `snake`, `braille`, `braillefull`, `braillequarter` or `random`. A file that still says `dot` or `star` loads, and draws `line`. |
| `shimmer` | `true` | A running block's header shimmers: a brighter stretch moves along it with the spinner. `false` keeps it still. It also stays still while the terminal says it is not in focus. |
| `hover` | `true` | What a click acts on brightens under the pointer: a block's header, every row of it, a job's row. Over those and over a link, the pointer becomes a hand where the terminal takes OSC 22 (kitty, Ghostty, foot). The terminal then reports the pointer's moves; `false` asks it not to. Needs `mouse`. |
| `dim` | `"normal"` | How faint secondary text is (headers, tool output, metadata): `"normal"`, ask's own grey; `"faint"` or `"fainter"`, nearer the page. Never below 3:1 contrast with the page: where a level would be, ask's own grey stays. Applies once the terminal's colours are known (`appearance` auto, or light or dark); before that, the terminal's own faint is used. |
| `showTimeout` | `"auto"` | When a command's timeout is written in its header: `"auto"` only when the model chose one other than the 2-minute default, so the usual header is `shell · swift build`; `"always"` whenever the model set one; `"never"`. The time a command is left to run before it moves to the background (`yield`) is written unless this is `"never"`. |
| `timeoutLabel` | `"timeout"` | The word in front of a command's timeout, 1 to 8 characters: `"⏱"` writes `shell · ⏱ 5 min · swift build`. |
| `stopKeys` | `"both"` | Which keys stop a running turn: `"esc"`, `"ctrl-c"` or `"both"`. |
| `stopTwice` | `["esc"]` | The keys that must be pressed twice to stop a turn: `["esc"]`, `["esc", "ctrl-c"]`, `["ctrl-c"]` or `[]`. |
| `queuedOnStop` | `"all"` | What happens to messages you queued when you stop a turn: `"all"` sends them (the first starts a turn, the rest join it), `"next"` sends the first and keeps the rest queued, `"none"` puts them back in the input. |
| `leaveFinishedJob` | `true` | When a background job you are watching ends, go back to the conversation. |
| `listAllModels` | `false` | Model lists also show models ask cannot use (image, audio, completion-only, no tool calls), as `ask models --all` does. |
| `sessionColor` | `"off"` | A colour of the session's own as the status line's background, to tell sessions apart: `"always"`, seeded by the project's path and the session file's name so a session keeps its colour; `"others"`, the same colour only while another ask runs on this Mac; `"off"`. |
| `notify` | `"off"` | How ask tells you a turn has ended, or that it waits for your answer (an approval, the model's questions), while the terminal is not focused: `"bell"`, the terminal's bell; `"notification"`, a desktop notification the terminal shows (OSC 9 in iTerm2, Ghostty and WezTerm, kitty's OSC 99, OSC 777 elsewhere; Terminal.app has none, so it gets the bell); `"off"`. ask asks the terminal for focus reports only while this is on; one that does not report focus is taken as not focused. |
| `statusPath` | `"folder"` | The folder ask works in, on the status line: `"folder"`, its last folder; `"home"`, from your home folder (`~/src/shop`); `"full"`; `"off"`. When the line is narrow it shortens to the last folder, then goes, before the context's use and the model's name. |
| `statusPathSide` | `"leading"` | Where that folder sits on the status line: `"leading"`, right after the mark; `"trailing"`, last. |
| `historyLimit` | `null` | The most blocks (messages, tool calls, notices) the screen keeps, for a leaner footprint on long sessions: past it the oldest leave the screen and its memory, a line says how many, and a block still running stays. Threads' lanes have the same limit, and a resumed session or `/reload` shows only the last ones. The session file keeps everything, so the model and a resume lose nothing. `null` (the default) keeps them all. |

### `sandbox`

See [The sandbox](sandbox.md) for what it protects.

| Key | Default | What it does |
|---|---|---|
| `write` | `"workspace"` | Where tools and commands may write: `"workspace"` (the project, temporary directories, and the caches builds write: `~/Library/Caches`, Xcode's DerivedData, SwiftPM's), `"anywhere"`, or a list of directories. |
| `read` | `"anywhere"` | Where they may read: `"workspace"` (the project, the system and developer tools), `"anywhere"`, or a list of directories. The protected paths stay hidden either way. |
| `network` | `"any"` | How far commands reach: `"none"`, `"localhost"`, `"provider"` (only the model provider in use, through ask's proxy) or `"any"`. |
| `hide` | none | More paths to hide. |
| `readable` | none | Protected paths to make readable again, such as `"~/.aws"` or `"~/.config/gh"`. Your own file only. |
| `writable` | none | Protected paths to make writable again, such as `"~/.zshrc"`, or `".git/config"` for every repository (a relative entry is relative to the project). Your own file only. |

Any file can make `write`, `read` and `network` stricter; only the `--write`, `--read` and `--network` flags widen them.

### `skills`

See [Skills and MCP servers](skills-and-mcp.md).

| Key | Default | What it does |
|---|---|---|
| `enabled` | `true` | Whether skills are offered at all. |
| `maxListed` | every skill | How many skills are listed to the model; the rest can still be found and loaded by name. Your own file only. |
| `listBudget` | `8000` | The most characters the list of skills takes in the model's instructions, about a quarter as many tokens. Every listed skill is named whatever it is; descriptions are shortened, all to the same length, keeping their "Use when…" part. Your own file only. |
| `sources` | every harness | Where to look, by harness: `agents`, `ask`, `claude`, `codex`, `pi`, `opencode`, `vibe`, `copilot`, and `user`, `project` or `bundled`. Your own file only. |

### `mcp`

Each member names a server. Put servers in your own file; a project's file can name one only once you have trusted it.

| Key | What it does |
|---|---|
| `command`, `args`, `env`, `cwd` | A program ask starts, its arguments, extra variables (a value may be `${NAME}` for one of yours), and where it runs. |
| `url`, `headers` | A server at an address instead, and header fields to send (`"Authorization": "Bearer ${TOKEN}"`). |
| `tools` | Only these of its tools, by the server's names. |
| `enabled` | `false` keeps the entry without connecting. |
| `mode` | `"direct"` offers its tools directly, `"search"` through a search tool. By default, a server with more than 16 tools is searched. |
| `maxDirectTools` | Changes that threshold of 16 for this server. |
| `sandbox` | `true` runs a server ask starts inside ask's sandbox, with the network open: it reads what the model's commands may and writes only where they may. On by default for a server a project's file names, which that file cannot turn off; off by default for yours, since a server that keeps a cache in your home would stop working. |
| `oauth` | `{"clientId": "…"}`: the client id to sign in with, for a server whose authorization server does not let ask register itself; register `http://127.0.0.1:33418/callback` as its redirect address there. |

A server at an address that answers it needs a sign-in (OAuth, as the MCP specification says) is not counted as failed: when the turn
that connected it ends, ask asks whether to sign in, and **Sign in** opens your browser to approve it there. `/mcp login NAME` does the
same at any time. ask registers itself with the server's authorization server when it can, keeps the tokens with your other sign-ins
(`credentials` says where), renews them before they run out, and connects the server. Over SSH, or with `ASK_NO_BROWSER` set, no browser
opens: the address is only shown, to open where you are.

In a project's file, an entry with no `command` and no `url` changes the server of that name in your file instead of replacing it, and may
set only `enabled`, `tools`, `mode` and `maxDirectTools`. `{"mcp": {"xcode": {"enabled": false}}}` turns your `xcode` server off in that
project and leaves your others alone. It cannot change what runs or what it is given (`args`, `env`, `cwd`, `headers`); an entry naming no
server of yours is ignored, with a notice. `ask trust` lists what such an entry changes.

### `approvals`

Before a call that changes things runs, ask asks you: a command, writing or editing a file, typing into a job, fetching a web
address (an address can carry what was read elsewhere out), running a `codemode` script (asked once, with the script shown: what
the script then calls is not asked about again, and stays inside the sandbox). Reading, searching and
listing never ask, and MCP tools ask unless their server says they are read-only. You answer **Allow this time**, **Allow for the
session** (for a command: the same subcommand, `git status`; or the program, `git`; for a file: that file; for a web address: its
host), or **Deny**. `ask -p` asks
nothing: running it was the consent. `--allow commands` (every command), `--allow all` (every call, the same as `--yes`) or `--allow
write` add to `allow` for one run; `--ask NAME` adds to `ask`, and `--ask all` asks before every call that changes things, even what
this section allows (it was `--ask-always`); `--yolo` is `--no-sandbox` and `--yes` together; the sandbox
still asks about anything beyond it either way. Your own file only.

| Key | Default | What it does |
|---|---|---|
| `default` | `"ask"` | What a call no list names does: `"ask"`, or `"allow"` to run it. |
| `allow` | none | Tools that run without asking: `["bash", "mcp__docs__*"]`; `"commands"` allows every command, `"all"` every tool call. A name ending in `*` covers every tool that starts with the rest. |
| `ask` | none | Tools that always ask, read-only ones included: `["read"]`. Wins over `allow`. |
| `remember` | `"none"` | What an "always" answer could write back to this file: `"anything"`, `"narrowing"` or `"none"`. No answer writes the file yet. |

### `hooks`

Hooks are code that sees what a run does (roadmap 0192). When a run would end, a hook can send the model a message and keep it going,
to have it fix the tests it broke, for example. The message is recorded as yours, labelled `[hook name]`, and the transcript says when a
hook continued a run or a limit stopped it. A trusted project's file may set `check` and `checkTimeout`, since the right command is
the repository's.

| Key | Default | What it does |
|---|---|---|
| `maxContinues` | `null` | How many times hooks may continue one run that would have ended, or `null` for no limit; `0` never lets them. Each also counts against `maxTurns`. Your own file only. |
| `check` | none | A command, such as `"swift test"`, run when a run that wrote, edited or ran a command would end. It runs in the session's sandbox without asking you, shown as a `check` block while it runs, and when it fails its output's end goes back to the model to fix. A pass, or a run that only read, ends the run. |
| `checkTimeout` | `600` | How many seconds the check may take, from 1 to 600; past it the check is stopped and the run simply ends. |

### `threads`

Threads are copies of the conversation that work beside it (`/thread`, roadmap 0195). These keys limit them and say how they are
named; a project's file may set them too, since they only ever limit what runs.

| Key | Default | What it does |
|---|---|---|
| `max` | `null` | How many threads may work at once, or `null` for no limit; `/thread` past an explicit limit is refused until one finishes or is stopped. |
| `depth` | `null` | How deep threads may nest, or `null` for no limit; `/thread` in a thread that deep is refused. |
| `model` | the conversation's model | The model threads work with and write their summaries with, written as `/model` takes it: `"provider/model"` or a model, such as a cheaper or faster one. A model that does not resolve fails the thread, saying why. |
| `summaryInstructions` | none | What every thread's summary should also hold, added after the standard merge instruction, such as `"List every file you changed."` |
| `mergedShownFor` | `"always"` | How long a merged thread stays in the sidebar: `"30m"`, `"2h"`, `"1d"`, or `"always"`. After it, `/threads` still lists it; the list below the input never shows merged threads. |
| `questions` | `"focus"` | Where a thread's approval or question appears while you are elsewhere: `"focus"` at once where you are, named for the thread (answering it there answers the thread); `"after"`, the same once it has waited `questionsAfter`; or `"lane"`, only in its lane. Your own conversation's questions come first. |
| `questionsAfter` | `"30s"` | How long `"after"` waits: seconds, minutes or hours, such as `"30s"` or `"2m"`. |
| `wakeOnMessage` | `true` | Whether a message from a woken run wakes an idle thread, subagent, parent, child or `main` in this conversation (`false` holds replies from woken runs until the recipient's next run). |
| `acceptPeerMessages` | `false` | Whether incoming inter-session messages from any other local `ask` process (authenticated by kernel `LOCAL_PEERTOKEN` + code signature) are accepted automatically across workspaces and sandboxes without holding them in `/sessions`. Your own file only; encryption-downgrade and 1-hop wake-storm protections still apply. |
| `names` | `"onDevice"` | How threads, and the conversation (so the tab's title), are named: `"onDevice"`, by Apple's on-device model, where it is available (`thread-N` elsewhere, and the conversation unnamed), `"model"`, by a provider's model (`namesModel`), or `"numbered"` (the conversation unnamed). `/rename` in a thread's lane names it yourself. |
| `namesModel` | the conversation's model | The model `names` `"model"` asks for a thread's or the conversation's name, written as `/model` takes it: `"provider/model"` or a model. Empty, the conversation's own model. A name that does not come in 15 seconds is not waited for. |

### `agents`

Subagents (roadmap 0063, ADR-0146): the model may start a thread of its own with the `agent` tool, giving it a task, what it needs
to know and what counts as done; it sees nothing else of the conversation, and its summary is the call's result. Off unless your
own file turns it on: a project's may turn it off, never on, and may not let subagents write.

| Key | Default | What it does |
|---|---|---|
| `enabled` | `false` | Whether the model has the `agent` tool. Off, no request carries it and nothing on screen names one. Your own file only. |
| `allowWrites` | `false` | Whether subagents may change files; read-only otherwise, whatever the parent may do. Your own file only. |
| `maxTurns` | `null` | The most turns one subagent may take, or `null` for no limit. |
| `resolveWithModel` | `true` | Whether a definition's model words that no listed model matches (`fable`, say) are classified by the connection's cheapest listed model (`haiku`, `mini`, `flash`, `lite`, `nano` in its id): it is given the word and the listed ids only, its answer counts only when it is one of them, and each answer is kept in `agent-model-words.json` beside your config so a word is asked once. A project's file may turn it off, not on. |
| `otherHarnesses` | `false` | Whether other tools' agent definitions are read too: `~/.claude/agents/*.md`, `~/.codex/agents/*.toml` and `~/.copilot/agents/*.agent.md`, and a project's `.claude/agents`, `.codex/agents` and `.github/agents` once trusted. Their `tools` only narrow, their `model` is a preference. Your own file only. |

Agent definitions are Markdown files in `~/.config/ask/agents` (`NAME.md`), and in a project's `.agents/agents` once you trust them
there: run `ask trust --agents` at a terminal (it shows each file and what it is for; a later change to a file untrusts it, and
`ask untrust --agents` forgets them). Each has a head with `description`, and optionally `name`, `tools` and `model`, then the
instructions; your own win a name the project also uses. The `agent` tool lists them, and a call may name one: the subagent is told its instructions before
its task, and keeps only the tools it names (none named, it keeps all of a subagent's). `model` is a preference, matched against what the
connection lists: an id, a display name written any way (`Claude Opus 5.5`), or a family word (`haiku`, the first such model listed),
in the file's order; when none matches, the subagent uses the model it would have had.

### `jobs`

The commands the model sends to the background (the shell tool's jobs). Every finished job is kept by default, with the output the
model has not read yet, so it can still ask for it later.

| Key | Default | What it does |
|---|---|---|
| `keepFinished` | `null` | The most finished jobs kept, the oldest let go first; `null` keeps them all, `0` none. A running job is never let go, and the job tools say when one asked for was. |

### `gateway`

Sharing this computer's sessions with a [gateway](gateway.md) (ADR-0170). Your own file only: a project's file that sets it is
refused. The gateway is not available yet; these keys are read and checked, so a file written for it opens.

| Key | Default | What it does |
|---|---|---|
| `enabled` | `false` | `true` offers every session of this computer to the gateway, as long as it is on. The organisation's `policy.gatewayAllowed` can keep it off. |
| `address` | none | The gateway on your local network, as `host:port`, such as `"192.168.1.20:7443"`; an IPv6 address in brackets. |
| `key` | none | The gateway's public key, 32 bytes in base64. A gateway holding another key is refused, so a machine pretending to be it learns nothing. |
| `folders` | none | The folders a controller may start a new session in, absolute or under `~/`. None allows none. |

### `basalt`

In-process local GGUF / MLX inference on Apple Silicon via Basalt (no HTTP server, no network, no API key). Weights load lazily on the first request and stay unloaded while ask is idle. Your own file only: a project's file that sets `basalt` is refused.

| Key | Default | What it does |
|---|---|---|
| `modelsDir` | `"~/.cache/basalt/models"` | Directory scanned for local `.gguf` files and MLX directories (symlinks escaping the directory are ignored). |
| `models` | none | Named local models mapped to `.gguf` files or MLX directories (absolute or under `~/`), offered under the `basalt` provider. |
| `defaultModel` | first configured or discovered model | Default local model id when using `--provider basalt` without an explicit `--model`. |
| `maxLoadedModels` | `1` | Maximum number of local Basalt models kept resident in RAM at once (1 to 8; LRU eviction). |
| `idleUnloadSeconds` | `300` | Seconds of inactivity before an idle local model is unloaded from RAM (`0` disables idle unload). |
| `kvCache` | `"q4"` | KV-cache precision for in-process Basalt sessions: `"fp16"`, `"q8"`, `"q4"`, or `"tq4"`. |
| `accelerator` | `"metal"` | Hardware accelerator backend for in-process Basalt sessions: `"metal"` (AGX GPU), `"coreml"` (public SIP-safe CoreML ANE + Metal co-processor), or `"cpu"`. |
| `threadNames` | none | Local Basalt model id (optionally `"model:profile"`, e.g. `"qwen3-4b:fast"`) handed thread and conversation naming. |
| `threadSummaries` | none | Local Basalt model id handed thread merge summaries (and automatic fallback when a cloud summary fails). |
| `goalJudge` | none | Local Basalt model id handed `/goal` evaluation instead of calling a cloud model. |
| `compaction` | none | Local Basalt model id handed context compaction summaries. |

### `openers`

What a link you click opens with (roadmap 0216, ADR-0148). Your own file only: a project's file that sets `openers` is refused. With
none, a click opens a page in your browser, a file or folder in its app, and shows a file that would run in the Finder instead.

A script (a `.sh`, a `.command`, a file starting with `#!`) opens in the app you set, as any document does, without being run. An app, an
installer or a compiled program is still only shown in the Finder, whatever you set: opening an app launches it, and the path may be
one the model wrote. An app that is not on this Mac is said on the status line, and the link opens as it would without it.

| Key | Default | What it does |
|---|---|---|
| `file` | the system's choice | The app a clicked file opens in: a name (`"Xcode"`) or a bundle identifier. |
| `folder` | the system's choice | The app a clicked folder opens in. |
| `web` | the system's choice | The app a clicked web link opens in. |
| `rules` | none | Rules matching a clicked link to an `app` or a `command`, the first that matches winning, before the three above. A rule's `match` takes `kind` (`"file"`, `"folder"`, `"web"`), `extensions` (`["md"]`, without case), `host` (`"github.com"`, also matching its subdomains) and `pattern` (an AemiRegex over a file's path or a web link's address); each one given must hold. |

A `command` is a list of arguments, run without a shell: `["code", "--goto", "{path}:{line}"]`. `{path}`, `{line}`, `{column}` and
`{url}` are filled inside the argument they are written in, and never read again; a path with no line or column gets `1`. A link
whose value would start an argument with `-` is not run. The program, the first argument, is yours alone: it may hold no placeholder.

A command asks before it runs, showing its arguments: **this time**, **always**, or **deny**. "Always" is kept (in
`~/.local/state/ask/openers.json`) until you change the command or what its rule matches, and then it asks again. `/config openers` lists
what you allowed always, and `/config openers revoke 2` (or `revoke all`) takes it back. With `--yes`, or
approvals that allow by default, a command runs unasked; with `--ask all` it asks every time. A command, like an app, is offered
what a plain click would open, and scripts; an app, an installer or a compiled program is still only shown in the Finder, and a file
that is not there is not opened. It runs as you would run it, outside the sandbox the model's commands get, without the variables ask withholds from
commands, and is left running if it stays open.

### `modelScopes`

A list of rules that limit which providers serve a repository: work repositories only through the work account, say. Each rule names
one or more of `path` (the project's folder and everything beneath it; `~` is your home folder), `remote` (any of the repository's
remote URLs) and `identity` (the `user.email` or `user.name` the repository commits as, from its own git config, then
`~/.gitconfig`, then `~/.config/git/config`), and `providers`, the connections and providers allowed there. Every matcher a rule
names must match, and the first rule that matches decides; when none does, every provider may serve. Patterns ignore case; `*`
stands for any run of characters, `/` included, and `?` for one.

```jsonc
"modelScopes": [
  {"path": "~/work", "providers": ["work", "codex"]},
  {"remote": "*github.com?acme/*", "identity": "*@acme.com", "providers": ["acme"]}
]
```

Where a rule applies, `/model`, `ask models` and the choice of a default model leave out the other providers, and `--provider`,
`--model` or `/model` naming one of them is refused with the rule's number: the rules are a policy, not a preference, so no flag
overrides them. Edit or remove the rule instead. Git's files are read directly, without starting git; a folder outside any
repository has no remote, and `include` lines in a git config are not followed. Your own file only: a project's file cannot set it.

### `environment`

| Key | Default | What it does |
|---|---|---|
| `withhold` | ask's and well-known credential variables | More variables to keep from commands, by name or with `*` (`"AWS_*"`). A project's file may add to it. |
| `pass` | none | Variables ask withholds that commands should get anyway. Your own file only. |
| `shell` | the first bash on your PATH, else `/bin/bash`, else ksh, sh or dash, else your login shell | The shell commands run in: a name, or an absolute path from `/etc/shells`. Your own file only. Each command is parsed by that shell before it runs, and not run when it does not parse; with bash or sh, shellcheck's findings (when it is installed) come with a failed command's result. A command neither had anything to say about is not checked again in the session. |

Commands get your environment except the credentials ask knows of: its own, `ANTHROPIC_*` and `ASK_*`, and well-known credential
variables of other tools and services, such as `GITHUB_TOKEN`, `GH_TOKEN`, `AWS_SECRET_ACCESS_KEY`, `OPENAI_API_KEY` and `NPM_TOKEN`.
A tool's other settings (`AWS_REGION`, `AWS_PROFILE`) still reach it. If `gh` or `aws` should use the token in your environment,
pass it: `"pass": ["GH_TOKEN"]`. A secret ask does not know of is passed on unless you withhold it. `/config` shows the policy, never
the values.
