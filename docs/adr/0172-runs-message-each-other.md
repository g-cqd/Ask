---
status: accepted
date: 2026-12-07
---

# 0172 — The runs of a conversation message each other

## Context

A conversation runs several models at once: main, the threads the person starts with `/thread`, and the subagents a model starts
with `agent` (ADR-0146). Each worked alone: a thread learnt what its parent did only when the person told it, and a parent heard from
a thread only when it merged. The person talks to any of them in its lane; the models could not talk to each other. The owner asked
that any of them can write to any other (2026-12-07), and that the one written to by main or a parent knows what the thread it
writes to was started for: a thread the person started is a request main's model never saw, while a subagent's parent wrote its
task itself.

## Decision

Every model of an interactive conversation has a `message` tool. Without a recipient it lists the others: main, and each open
thread and subagent with its title, state, parent and the request that started it. With one (`main`, a thread's id or title) and a
text, it delivers the text.

- **What arrives.** The text goes in as the recipient's next message, under a header naming the sender as another model of the
  conversation, not the person, with the request that started the sender unless the recipient started it itself (a subagent's
  parent). The sender's result names the recipient's starting request too, so a model that writes without listing first learns it.
  What a message says is another model's words, which may carry what that model read (ADR-0150): the header says so, and it
  grants nothing. Approvals, tools and the sandbox stay the person's.
- **When it arrives.** A running recipient takes it at its turn's next step, as a message the person steers with. An idle one is
  woken: a run starts with the message (owner, 2026-12-07), as a job's end wakes main. Main receives it through the screen, as
  `submitPrompt`, so the screen shows the run it starts.
- **Bounds.** A run sends at most five messages. A run a message started does not wake anyone: what it sends to an idle recipient
  waits for that recipient's next message, as a merged thread's summary does. So the person's run starts at most five runs
  without them, and those start none.
- **Who can be written to.** Any open run but the sender: not a thread that is merging or merged (read-only, ADR-0146).
- **Subagents in the background.** `agent` takes `background`: the call returns at once with the subagent's id, and the subagent's
  report, when it merges, reaches its parent as a job's end does: into its running turn, or starting a run (owner, 2026-12-07). So
  a parent goes on, and can write to its subagent meanwhile; without `background` the call waits for the report, as before.

## Consequences

- Threads hand findings to each other and to main without the person relaying them; main can ask a thread the person started for
  work, knowing what it was started for.
- A run that wakes others spends tokens the person did not ask for directly; the bounds cap it, and every woken run shows in its
  lane as any run does.
- A parent that waits for its subagent cannot write to it while it runs; one that starts it in the background can.
- The messages are recorded where they arrive (the recipient's session) and where they were sent (the sender's tool call), so a
  resumed session replays both.
