---
status: accepted
date: 2026-12-08
---

# 0173 — Every skill is named to the model, within a budget of characters

## Context

ADR-0095 listed at most 32 skills, each description cut at 80 characters; a later change listed none at all past 16 skills, and told
the model only to search. With the owner's 25 skills the model was told "25 skills are available" and no name: it searched rarely,
and a skill that applied was not loaded (owner, 2026-12-08). Every other harness read on 2026-12-08 names every skill: Claude Code
(name, description and `when_to_use`, 1,536 characters each), Codex (name, description and path, within 2% of the context or 8,000
characters, shortening descriptions before dropping a skill), opencode (at every step), pi (in the system prompt), and the Agent
Skills guide (the whole catalog at session start). The 80-character cut also took off the "Use when…" clause, the part that says
when a skill applies.

Measured on the owner's catalog (21 skills found, 2026-12-08): names alone 422 characters, whole descriptions 7,489 (about 1,900
tokens), descriptions cut at 80 2,144, paths 1,388 more.

## Decision

- **Every skill offered is named**, whatever their number and the budget. The cut-off at 16 is gone; `skills.maxListed` caps the
  number only when set (it was 32 by default).
- **A budget of characters**, `skills.listBudget`, 8,000 by default (about 2,000 tokens): it holds the owner's catalog whole. Over it,
  every description is cut to one length, the longest that fits, so a long description is cut before a short one; at 0, the lines
  are names only. A description is never longer than 1,024 characters, the spec's longest.
- **A shortened description keeps its "Use when…" clause** (or "Use for", "Use with", "Use before", at a sentence's start), after as
  much of its start as fits, since that clause says when the skill applies.
- **`when_to_use`** (Claude Code's key) is read and listed after the description.
- **No path in the lines**: the `skill` tool says where a skill's files are when it loads it (ADR-0095). It saves about 65
  characters a skill.
- **The `skill` tool searches with AemiSearch**, as `search_session` does: BM25 over each skill's name and what it is for, a name
  split at its dashes and counting three times, a word also finding the words it is part of and its typos (one or two edits,
  anywhere in the word, AemiSearch 0.1.1). A word in most skills ("a", "on") counts for little, where a substring match counted
  it as much as the task's own words. A search shows the 8 best with their whole text and says how many more match; an empty
  query lists every name.
- **A loaded skill stays loaded.** Light compaction (roadmap 0032) leaves the results of `skill` calls whole when it clears the
  outputs around them; a full compaction ends its summary with the names of the skills loaded before it and tells the model to
  load them again before relying on them: a line, not the bodies, most of which the rest of the work does not need. A second load
  of the same skill is not refused: the tool does not see the conversation, and after a compaction it is what is wanted.
- The order stays by name and the bytes stay the same for the same skills on disk, so the block is a cached prefix after the first
  request. The skill files are never changed: this is what ask shows of them.

## Consequences

- A model is told every skill and when it applies, for about 2,000 cached tokens with the owner's catalog, instead of about 60.
- A large catalog costs at most the budget; its descriptions get shorter, its names stay.
- `ask config` shows `skills.listBudget`; `skills.maxListed` shows "every skill" when unset.
