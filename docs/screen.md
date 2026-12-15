# The screen and its keys

The conversation fills the screen, the input sits at the bottom in a box with rounded corners, and a status line below it shows the
model, what is running, and the background jobs. The box and the status line take the session's colour once the session has one (`ui.sessionColor`); `ui.sessionTint` says where:
both, one of them, or neither, the box then grey. `ui.separator` `false` draws the input on its tint instead. The lists of commands and files, the model's
questions and approvals open just above the box.

In a git repository the status line ends with its state: `main ↑2 ↓1 · 3 changed · #42` (the branch, commits ahead of and behind its
upstream, files changed, and the branch's open pull request on GitHub), shorter as the window narrows. ask reads it itself, at the
start, after each tool call and when a run ends, in a way that runs nothing the repository's own configuration names. What it
asks GitHub (the pull request, and the list `#` offers) is asked by a short-lived `ask forge` process, at the start and at most
every five minutes after a run, so an ask you have not spoken to yet keeps no network code in memory.

While the screen is open, anything written to ask's standard error (by a library it uses, never by ask itself) goes to
`~/.local/state/ask/stderr.log` and not onto the screen; when you quit, ask says so if something was written.

The status line starts with a spinner while ask works. It reads `Compacting...` in purple while the conversation is being summarised, and
`Reconnecting...` in yellow while ask waits to try again after the connection dropped; neither adds anything to the conversation.
Right after its mark it names the folder ask works in, by its last folder (`ui.statusPath`: `"home"` or `"full"` for more, `"off"`
for none; `ui.statusPathSide` `"trailing"` puts it last). When the line is narrow the folder shortens to its last part, then goes
first.

After the session's tokens (`↑2.5k ↓15`: sent, cached or not, and received) the status line says what the last turn cost, until the
next one starts: `last turn 4 requests, 6 tools · ↑45k ↓3.1k · 1:12, tools 0:30`, its requests to the model, its tool calls, its
tokens, how long it took, and how much of that went to tools (and to waiting for your approval). It is the first thing to shorten
when the line is narrow, then to go. A figure the provider did not report is left out rather than shown as zero.

When the model marks a task done, a line says what was spent from when it went in progress to then, such as
`t3 done: 4 requests, 6 tools · ↑45k ↓3.1k · 1:12, tools 0:30`, and `/tasks all` shows the same after its line. Everything spent
meanwhile counts, so two tasks in progress at once both count it. A task marked done without going in progress first has nothing to
show.

After a compaction, a line compares the work it summarised with the stretch before it:
`Worked since the previous compaction: 40 requests, 12 tools · ↑2.1M ↓45k · 1:12:00; the stretch before: 32 requests, 9 tools · ↑1.8M
↓40k · 58:00`. Its time is the time spent waiting for the model and the tools, not the clock: the time between a reply and your next
message is yours, and a stretch can span a night. The first compaction of a session says its own stretch only.

## Writing a prompt

- **Enter** sends. **Shift+Enter** or **Ctrl+J** starts a new line; a paste keeps its line breaks.
- **A picture** goes with your message: copy one and paste it with Ctrl+V or Command+V (when the terminal passes the key on), or drop
  an image file on the window, or paste its path. It shows as `[image 1]` where it was pasted, with its kind and size above the
  input; one Backspace removes it. It is sent after your text, made smaller first when it is past 2000 pixels, and shows under your
  message, as a tool's pictures do. A model that takes no images refuses it, and says so. Pictures are drawn in kitty, Ghostty and
  Sunset 0.1.0 or later, not through tmux or ssh; elsewhere each shows as its kind and size.
- **A copied file** that is not a picture pastes as its full path with Ctrl+V or Command+V (when the terminal passes the key on), quoted
  when it holds a blank; several files paste as their paths, separated by a blank. A terminal that pastes the key itself decides what is
  pasted: some paste only the file's name.
- **`/`** at the start lists the commands, narrowed as you type. Up and Down choose; Enter or Tab inserts the choice without sending it, so
  a second Enter runs it. A click on a row runs it at once.
- **`@`** at the start of a word lists the project's files (`.gitignore` applies, and only what the sandbox lets ask read). Enter inserts `@path`;
  add `:12-30` for a line range. The model then reads the file itself.
- **`/continue`**, or just `continue`, `resume`, `go ahead` or `go` as the whole message, or **Right pressed twice** on an empty input while nothing
  runs, tells the model to carry on where it stopped. A sentence that merely starts with one of those words is sent as written.
- **`!command`** runs the command in your shell (`$SHELL`), at once, even while the model is working, and shows its output and status
  in an open block. It asks nothing, and runs under the session's sandbox. The model sees the command and its output with your next
  message. **`!!command`** sends them to the model at once, which answers (during a turn they wait behind it, like a message you type).
  Still running after 5 seconds, a command goes on as a background job, which you can watch and stop like the model's. A message
  that must start with `!` begins `\!`.

While the model is working, **Enter** queues your message as steering: it is sent after the model's current step. `/follow-up TEXT` (or
**Alt+Enter**, where the terminal reports it) queues a message for when the turn is over. **Option+Up**, with an empty input, takes the newest
queued message back into the input to edit, as long as the model has not taken it yet; Enter queues it again, last.

## Stopping and leaving

| Key | What it does |
|---|---|
| **Esc** | Goes back one step: closes a list, clears a selection, leaves a job's output. With nothing left to close and a turn running, it stops the turn: press it twice within two seconds. |
| **Ctrl+C** | One step per press: copies a selection; otherwise erases the input; otherwise stops a running turn; otherwise asks "press Ctrl+C again to quit", and a second press within two seconds quits. |
| **Ctrl+D** | Quits when the input is empty and nothing is running. |
| `/quit` | Quits, stopping a running turn first. |

When you stop a turn, nothing is added to the conversation: what was still going (a command, the reasoning, a compaction) turns orange
and ends with `⊘`, apart from a failure's red `✗`, and whatever it had already returned is kept. The messages you queued are sent by default; `ui.queuedOnStop` changes that. `ui.stopKeys` and `ui.stopTwice` choose which keys stop a turn and how many presses it takes (see [Configuration](configuration.md#ui)).

## Editing

| Key | What it does |
|---|---|
| Up, Down | Move between lines of the input. From its first line, Up brings back what you sent before, commands included, and Down goes forward again to what you were typing. Once you change a message you brought back, Down goes no further. |
| Home, End, Ctrl+A, Ctrl+E | Start and end of the line. |
| Ctrl+U, Ctrl+K | Delete to the start or end of the line. |
| Ctrl+W, Option+Backspace | Delete the previous word. Option+Delete deletes the next one. |
| Ctrl+X | Cuts the selection, or clears the whole input when nothing is selected. |
| Command+C, X, V | Copy, cut and paste, as Ctrl+C, X and V do. |
| Shift+arrow, Home, End | Select from the keyboard. Typing replaces a selection. |

With the mouse, a click puts the cursor, a drag selects, a double click takes a word and a triple click a line. A selection in the
conversation copies what is shown, as soon as you let go.

The input wraps between words; only a word wider than the input is cut. Wrapping adds no line break and removes no space from what
you send or copy.

## Reading the conversation

- In the model's replies and reasoning, and in ask's own notices, a path inside the project is shown relative to it
  (`Sources/a.swift:12`), and one near it from the folder they share (`../other/notes.md`; `ui.paths`, `ui.pathAncestors`). A relative
  path is a link when it names a file or folder in the project that ask may read; one reached through a symbolic link stays text.
  Copying takes the full path: a shortened one as it was written, and a relative one, selected whole, with the project's folder
  before it. Paths in code, in Markdown links, in your own messages and in tool output are copied as written.
- File paths, web addresses and email addresses anywhere in the conversation are links: a click opens a file or folder in its app, a
  page in your browser, an address in Mail. A file that would run (an app, a script, a program) is shown in the Finder instead.
  With [openers](configuration.md) set, a click opens in the app you chose (a script too), or runs your command after asking; a
  path's `:12` goes with it as the line, even when the path wraps onto the next row.
- Tool calls, the model's thinking and long code blocks start **folded** to one line. Click a block to open it in place; **Ctrl+O** opens or
  folds the tool output, **Ctrl+T** the thinking and **Ctrl+G** the code blocks.
- Tool blocks are headed by their modifiers first, then their target: `read · lines 10–45 · path`, `write · 2 B · path`, `write · exact replacement · path`, `job · stop · #abcd`, and for commands `shell · timeout 5 min · swift build`; a timeout equal to the default is not
  written (`ui.showTimeout`, `ui.timeoutLabel`). Folded, a long command is cut with `…`
  before the status; opened, the command is shown in full and brighter, with its output below.
- A command's own colours show in its output: the colours, bold, dim, italic, underline and strikethrough it asks for, and the links
  it writes (OSC 8) to web pages, files and email addresses. Everything else a program writes to steer a terminal is removed: cursor
  moves, clears, title changes, clipboard writes and the rest. No escape reaches your terminal from a tool, and copying the output copies
  its plain text. A background colour is not drawn, so the block's own shows.
- A compaction is a block of its own, folded by default, headed by what it did: `compaction · 182k → 3.1k tokens`, the tokens it read into the tokens
  of its summary, with its duration and status. Opened, it shows the summary, drawn as Markdown.
- A `write` block that changes part of a file, opened, shows the change as lines: `- ` before each line it removes, on a red tint, `+ ` before each line it adds, on
  a green one, and the lines it keeps between them. With `ui.highlight` on, the code is coloured by the file's language. Copying the
  block copies those lines.
- Scroll with the wheel or **Page Up**. The view stays on what you were reading while new text arrives, and the status line counts the lines
  below (`12 lines below`). Click that count, press **Page Down**, or **End** with an empty input, to return to the end.

## When the model asks you

The model can ask you up to sixteen questions at once, each with choices and room for a note. They appear above the input, as a
command's approval does, with a tab per question when there are several. When the headers don't fit on the row, the question shown
keeps its header and the others show their initial; with more still, the row shows those around the current one, and `‹` or `›` where
some are left out. A choice is marked `( )` when you pick one, `[ ]` when you may
check several. The note is the row after the last choice.

- **Tab** and **Shift+Tab** move between the tabs, the choices and the note.
- On the choices, **Up** and **Down** highlight one, and **Space** or its number selects it.
- On the tabs, **Left** and **Right** change question.
- On the note, you type as in the input; nothing you type reaches the note unless it has the focus.
- **Enter** goes to the next question and, after the last, to a review of every answer, which Enter sends and Esc leaves.
- **Esc** on a question declines them all, and the model carries on with its own judgement.

A click picks a choice, focuses the note, or opens a tab. The input below keeps what you had typed. `ask -p` never offers the model
this tool.

## Background jobs and threads

The model can run commands in the background, and `/thread` starts threads. The status line counts what is running (`· 1 thread · 2
jobs`). Click the count, or type `/jobs`, to list them below the input: Up and Down choose one, Enter shows its output (a thread's
conversation) in place of the conversation, and Esc, or a click on the list's first row, `main`, goes back. Jobs never outlive ask.

A job the model left running tells it when it ends, so the model need not wait for it: it goes on with something else, and the
job's end, with what it printed, reaches it as a message at its next step. If the model had finished meanwhile, the end starts its
next turn, in main or in the thread that started the job. An end the model already saw (it waited for it, stopped the job, or read
its status) is not told again, nor is the end of your own `!` command. The model can ask not to be told of a job with the `job`
tool's `quiet` action.

One list shows at a time: while the sidebar is shown, the list below the input is not. Below the input, jobs alone are a flat list; once a thread exists it is the same tree as the sidebar's. On a wide screen, `/sidebar`, **Ctrl+\\**, or a click on `«` in the top-right corner shows them beside the conversation, one row
each:

```
                                   »
◆ main
├ ⠋ thread-1 look into the parser   12s
│ └ ✓ thread-3 the lexer too
└ ✓ thread-2 check the pins

Jobs
⠋ #26a7 swift build -c release      3m
✓ #078c npm test

1 thread, 1 job running
```

The first row holds only the toggle: `»` closes the sidebar, and the `«` it leaves in the corner opens it again. `◆ main` is always
listed, so the panel does not move as threads and jobs come and go, and the last row says what is running and what waits for you.
Threads are a tree under the main conversation: `/thread` typed in a thread's lane starts one from that thread, under it. Each
row is a state mark (a spinner while it works; once it has done nothing for three seconds, its kind: `◇` a thread, `$` a job;
`?` waiting for you, `◌` waiting on its threads, `✓` done, `✗` failed, `■` stopped), the name, what it is doing, and how long an active one has run. Ended rows are dim, the one shown is bold, and
the one Up and Down chose is inverse; a click opens it, and `main` goes back.

Where the sidebar goes is `ui.sidebarLayout`. `"full"` puts it beside the transcript, its whole height, as above. `"bottom"` puts it
in a band with the input: six rows, more when it lists more (at most a third of the screen), the input on the left and the sidebar
on the right behind the same divider, so the transcript keeps the whole width; the status line's counts then sit at its trailing
edge, under the sidebar, instead of the sidebar's last row. `"adaptive"`, the default, takes the band where the full sidebar would
leave the transcript under 100 columns (a 120-column terminal), and the full sidebar on wider ones. Screens under 18 rows keep it
beside the transcript.

While a command the model ran is still running, **Ctrl+B** (or **Ctrl+Enter**, where the terminal reports it) sends it to the
background: the model gets what it printed so far and carries on, or your queued message is sent next, and the job tells the model
when it ends. With no command running, Ctrl+B moves the cursor as usual.

## Commands

| Command | What it does |
|---|---|
| `/model` | Choose the model, from every account you are signed in to. `/model NAME` sets it directly; `/model reset` undoes it. |
| `/thinking` | Choose how much the model thinks, among the levels it accepts. |
| `/login`, `/logout` | Sign in to or out of an account without leaving. |
| `/new` | Start a new conversation; the old one stays saved. |
| `/resume` | Switch to another saved conversation. |
| `/rewind`, `/fork` | Go back to an earlier prompt (also `/tree`), or continue in a copy. See [Sessions](sessions.md). |
| `/encrypt` | Encrypt this session's file (`/encrypt on`), or write it back in clear (`/encrypt off`). See [Sessions](sessions.md#encrypted-sessions). |
| `/tasks` | Show the session's task list, which the model keeps with its `tasks` tool: `/tasks all` with the done ones, `/tasks t3` for one task. A done task shows what was spent while it was in progress. |
| `#t3`, `#n2` | In a message, point at a task or a note: the model gets its text with the message. Type `#` at the start of a word to pick one. |
| `#123` | In a message, in a repository whose `origin` is on GitHub: the pull request's or issue's state, title and text go with the message (at most five; the text cut at 4,000 characters), marked as written by others. The `#` picker lists the open ones. Public repositories need nothing; for a private one, start ask with `GITHUB_TOKEN` set. |
| `/goal` | `/goal CONDITION` sets a goal and starts working toward it. Each time a run would end, a small model of the same provider reads what the run showed and answers met, not yet (the run goes on with what is missing) or impossible. After 10 judged turns or an hour ask asks whether to keep going, and stops if you do not answer within two minutes. `/goal` shows it; `/goal clear` drops it. It allows nothing by itself: approvals ask as usual. |
| `/loop` | `/loop 10m TASK` sends TASK as your message every 10 minutes (`s`, `m`, `h`, `d`; at least a minute), while ask is open: at most 24 times, for 7 days at most. Due while a turn runs, it is skipped, not queued. `/loop` lists them; `/loop stop 2` or `/loop stop all` ends them. |
| `/search` | `/search WORDS` searches this session's whole history, what a compaction folded away included; typos and parts of names are found. The model has the same search as a tool. The index is kept beside the session, encrypted when the session is. |
| `/notes` | `/notes TEXT` (or `/notes:add TEXT`) keeps a note as typed, with the time. `/notes` opens the picker to choose one and show it in the transcript; `/notes:all` (or `/notes all`) lists every note; `/notes:show n3` shows one; `/notes:edit n3` edits one in the input; `/notes:delete n3` removes one; `/notes:search TEXT` searches through all of them. The model reads them with its `notes` tool when you ask, or when it finishes a piece of work, and marks them acknowledged, fulfilled or dismissed; it never writes or edits one. |
| `/btw` | `/btw QUESTION` asks beside the conversation, even while a turn runs: the model answers from the conversation so far, without tools, in a cyan block, and the question and its answer do not join the conversation. |
| `/thread` | `/thread TEXT` starts a thread: a copy of the conversation as it stands (in a thread's lane, of that thread's, listed under it), marked by a block where it started, working on TEXT beside it with the same tools and sandbox. Its model is told, with TEXT, that the conversation before it is background from the conversation it was started from, and that its task is TEXT and what you send it there. It is listed with the jobs (`/jobs`, then Down and Enter, or the sidebar); its lane shows its conversation, and what you type there goes to it. When it ends it stays as it is, idle, until you run `/merge` in its lane: ask never merges a thread on its own, nor asks to. Merging writes a summary of what it did from its task on (not the conversation it was started with) with one more request, shown in the conversation it was started from as a folded block, which goes to the model with your next message; the threads under it merge first, into it. A merged thread is read-only. A subagent alone merges on its own when it ends, since the call that started it waits for its report. Threads are kept with the session: after `ask --continue` or `/resume`, merged ones come back read-only and unfinished ones stopped, continuing when you type in their lane; `/resume` lists conversations, not threads. What it asks you (an approval, the model's questions) is marked `?` in the sidebar, and main's turn ending does not decline it. By default (`threads.questions` `"focus"`) it shows at once wherever you are, named for its thread (`thread-1: …`), after your own conversation's questions; answering it there answers the thread. `"after"` waits `threads.questionsAfter` first; `"lane"` keeps it in its lane. In a thread's lane, Ctrl+C stops the thread and the threads under it (main's turn goes on) and asks once whether to merge them back in. `threads.max` and `threads.depth` limit how many work at once and how deep they nest. Switching sessions with threads at work asks first. Threads stop when ask quits. |
| `/threads` | Lists this session's threads, merged or not, by name, state and task; choosing one, or `/threads NAME`, shows its lane. |
| `/main` | Return to the main conversation from a thread's or job's lane (or press Esc twice in an idle thread lane). |
| `/sessions` | Lists live `ask` sessions on this Mac (discovered via kernel-leased `peers/`), and accepts or drops held cross-workspace messages (`/sessions accept ID`, `/sessions drop ID`). |
| `/tell` | Sends a direct message to another live `ask` session on this Mac: `/tell @session TEXT` or `/tell @session/thread-1 TEXT`. |
| Messages between models | Main, each open thread and each subagent can write to the others with the `message` tool: it lists them with the request that started each, so main knows what a thread you started was asked to do. A running one reads the message at its next step; an idle one is woken and starts working on it, in its lane. A message arrives as another model's, not yours, and grants nothing: approvals stay yours. A run sends at most five, and a run a message started wakes no one: what it sends to an idle one waits for that one's next message. A model can start a subagent in the background: its call returns at once, and the subagent's report reaches it as a message when the subagent is done. |
| `/rename` | In a thread's lane, `/rename TITLE` names the thread. A thread is otherwise named by Apple's on-device model from its task, where it is available (`threads.names`), or numbered. |
| `/model` and `/thinking` in a thread's lane | Says the model or thinking effort the thread works with; `/model [CONNECTION] MODEL` and `/thinking LEVEL` set that thread's own model or thinking effort from its next run (or next message), and `/model reset` or `/thinking reset` returns it to the conversation's. Main keeps its model and thinking. In a thread's lane, `/tasks`, `/notes`, `!` and `!!` also stay in that thread. |
| `/sync` | In a thread's lane, shares without merging; the thread goes on. `/sync` (or `/sync up`) has the thread write a report of its work since its task, or since its last report, which goes to the conversation it was started from with what that one is sent next (into its turn when it is working), and is shown there in a folded block. `/sync down` has that conversation tell the thread what happened there since the thread started or was last told, which goes to the thread the same way. `/sync both` does both. Each side's conversation keeps a line where it was last synced, so the next sync starts after it, and a merge summarises only what came after the last report. Not for subagents, which report when they are done. |
| `/merge` | In a thread's lane, merges the thread back with a summary, and the threads under it: the only way a thread merges (a subagent aside). Refused while it works. `/close` is the same. |
| `/compact` | Summarise the conversation now to free room in the context window. |
| `/config` | Open the settings editor (`/config user` or `/config project`), or `/config show` to re-read the files and show them. `/config openers` lists the opener commands you allowed always, and revokes them. |
| `/mcp` | Show the MCP servers and their tools. |
| `/reload` | Switch to a newer build of ask that appeared beside the running one, keeping the session; `/reload now` stops running jobs first. The new build must start (`--self-check`) and, when the running build is signed with a team's identity, be signed the same way: `Scripts/build-release.sh` builds and signs. |
| `/skill:NAME` | Ask for a skill by name. |
| `/jobs`, `/sidebar` | Show the background jobs. |
| `/verbose` | Show or hide details: the sandbox in force, the files read. |
| `/help` | List the commands. |
| `/quit` | Leave. |

While the model works, commands still work:

- `/model`, `/thinking`, `/config` and `/mcp` at once: a new model, effort or setting applies from the very next request, even in the
  middle of a run of tool calls, and a retry waiting on a busy model goes to the new one at once.
- `/login` and `/logout` at once; signing out of the account the turn uses waits for the turn to end.
- `/notes`, `/tasks`, `/search`, `/goal` and `/loop` at once, without reaching the model; `/btw` and `/thread` at once, beside the turn.
- `/fork` at once: the copy holds what the turn has written so far, and you stay with the turn; `/resume` switches to the copy.
- `/compact`, `/new`, `/resume`, `/rewind`, `/encrypt` and `/reload` wait for the turn to end, shown as waiting, then run in the order you typed
  them. If you stop the turn, they follow `ui.queuedOnStop` like queued messages: with `none` they come back to the input.
- `/skill:NAME` is a message, so it joins the turn like any other.
