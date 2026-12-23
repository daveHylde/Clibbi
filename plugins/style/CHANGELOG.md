# Changelog

## 0.14.1 - 2026-12-23

- `subagent-dispatch`: wizard runs go on sonnet, not haiku.

## 0.14.0 - 2026-12-23

- `main-thread-writes`: a known target or a handful of filtered reads stays inline (Bash included); an open question
  across many files goes to one `agents:Explore` call. The old "only a single targeted check" never held (#81).
- Every launch target in the rules is named `agents:Explore`; the built-in `Explore` is another type.

## 0.13.0 - 2026-12-21

- `subagent-dispatch` dispatches on the least capable tier that fits: haiku for cheap lookups, sonnet for tickets,
  no override for hard work.
- `main-thread-writes`: a design still being shaped is finished in main, then built once by a fresh agent.
- Waits name the usage limit as a reason to stop polling; retro notes get no Priority.

## 0.12.0 - 2026-12-19

- Retro notes are `needs-triage` issues, the Matt Pocock triage flow's label, told from other untriaged issues by a body starting `**Kind:**`; the `retro-note` label is gone. Issues carry only the triage flow's labels.

## 0.11.0 - 2026-12-19

- `worktree-changes` rule adds cleanup: finished work stops the subagents (idle teammates and background agents too, via TaskStop) and background processes it started, deletes its temp files and removes worktrees whose branch merged or was dropped; an unshipped branch's worktree stays.

## 0.10.2 - 2026-12-19

- Under pi (`AI_AGENT=pi`, passed through the claude-bridge to Claude Code and its hooks) the SessionStart hook prints nothing: Pibbi's core-rules already carry the same rules, so every pi session and subagent paid for both copies (~1,600 tokens).

## 0.10.1 - 2026-12-15

- Retro notes with no issues to write to (outside a repo, issues off, no write access) are local files in `~/.retro-notes/<repo folder or global>/`, shared with Pibbi, instead of issues in `daveHylde/Clibbi`. Flush reads them and deletes one once built or dropped.

## 0.10.0 - 2026-12-15

- Retro notes are `retro-note` GitHub issues in the session's repo (outside one, `daveHylde/Clibbi`), shared with Pibbi and written to be public: no session ids, local paths, secrets, raw commands or another repo's private data. `note` merges into an open issue with the same title (dated comment, `Seen` bumped); flush closes notes through its PRs' `Fixes` lines, drops and duplicates as not planned, and keeps its cutoff in `clibbi-retro-last-flush` in the Claude config dir. `CLIBBI_RETRO_NOTES_DIR` is unused. The `retro-notes` rule now says "never a side PR or another issue".

## 0.9.0 - 2026-12-15

- `/style:retro` with no argument now flushes, scoped to the current repo's open notes and findings; `/style:retro all` flushes every repo; `note` must be named. Each scope keeps its own `.last-flush` (`<dir>/<repo>/.last-flush`, `<dir>/.last-flush` for `all`); a repo's cutoff is the later of the two.

## 0.8.2 - 2026-12-14

- `/style:retro note` never copies raw command detail into a note beyond what the friction summary shows.

## 0.8.1 - 2026-12-14

- `retro-notes` rule is end-only: sweep once with `/retro note` when the goal is done or before a handoff, not any time mid-session. `/style:retro note` says the same.
- `/style:retro note` first runs `retro-summary.sh`: the session's friction summary from the usage-stats file (gate verdicts in order, tool errors, commands failing 3+ times, compactions, handoffs), in the same format as Pibbi's.

## 0.8.0 - 2026-12-14

- Opt-in `retro-notes` rule, injected only with `CLIBBI_RETRO_NOTES=1`: note retro-worthy things with `/retro note`; process improvements go to a retro note, never an issue or a side PR. Rules may carry `optIn: <ENV_VAR>`.
- `/style:retro`: `note` (bare `/retro`) writes one note per item to `<dir>/<repo>/` (`CLIBBI_RETRO_NOTES_DIR`, default `~/.local/share/retro-notes`, synced through git when it is a repo), or merges into an open note with the same title and bumps its `seen`; `flush` (user-invoked only) prunes merged and dropped notes, scans repeated done-gate findings in `clibbi-stats.jsonl`, grills you on the notes ranked by `seen`, and lands one PR per repo. Notes and format are shared with Pibbi.

## 0.7.0 - 2026-12-10

- Ask cards keep question text to one short sentence; structured content (tickets, plans, lists) goes in option previews as multi-line markdown, one item per line; multi-select cards, which show no previews, carry it in the message above the call. Grilling cards drop the `<title>: <body>` question.

## 0.6.1 - 2026-12-09

- Run the repo's checks while working and leave code review to the done gate at task done and ship, replacing the verifier/reviewer rule.

## 0.6.0 - 2026-12-08

- General-purpose subagents may take `/implement-spec` tickets; `/implement-spec`, `/implement` and `/to-tickets` follow the `skills` plugin's `spec-owner` skill.

## 0.5.0 - 2026-12-08

- Ask cards carry everything needed to decide (background, choices, reasoning); the message may be empty. Cards are headed `Q<n>`, never a title.
- Grilling rounds go only in AskUserQuestion: one card per question, recommended answer first with its reasoning, a frontier over 4 questions continuing in the next call, never dropping one.

## 0.4.0 - 2026-12-07

- `➜` is always the agent's own next action, never a step for the user; user-only steps go in `ℹ` or the ask-user call.
- Nothing left for the agent: end with `⚑ All done, delete session`.

## 0.3.1 - 2026-12-07

- Rules are Clibbi's own: the Pibbi parity check (`ci/check-pibbi-parity.sh`) is gone, so they may diverge.

## 0.3.0 - 2026-12-07

- Rules now copy Pibbi main word for word, harness names aside: shorter texts, sitrep rule carries the four-mark-line format, new "Manual steps go in ready-for-human issues" rule, smallest-change marker is "finish every caller, test and fixture the change breaks". CI fails on drift (`ci/check-pibbi-parity.sh`).

## 0.2.0 - 2026-12-07

- Ask-user rule offers `/grill-me` (or `/grill-with-docs`) when a task is unclear, matching Pibbi.

## 0.1.0 - 2026-12-03

- First release: eight compact working rules (worktree per change, wait only on own processes, ask-user tool for all input, sitrep output, no subagent model override, main thread writes with one Explore call for pre-edit orientation, one slice per session, smallest complete change), injected at session start.
- A rule is left out when one of its markers already appears in your CLAUDE.md, AGENTS.md, rules files or a file they import.
