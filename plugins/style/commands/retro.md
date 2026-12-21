---
description: "Retro notes as `needs-triage` issues. `/style:retro note`: once, when the goal is done or before a handoff, note this session's retro-worthy things, cheaply. `/style:retro` (or `flush`): the real retro, user-invoked only, on this repo's open notes — grill them and land one PR; `/style:retro all`: the same for every open note under you and your orgs."
argument-hint: "[flush|all|note] [context]"
---

Mode and context: "$ARGUMENTS". The first word picks the mode: `note`; `all` (flush every repo); or `flush`
for this `<repo>` only (also when it is empty or any other word; then the whole text is context).

Notes are shared with Pi's Pibbi `/retro`; keep their label, body format and list filter exactly as below.

## Note format

- A note is a GitHub issue in `<repo>` labelled `needs-triage`, the Matt Pocock triage flow's role for an issue a
  maintainer still has to evaluate, its body starting `**Kind:**`, which tells a note from other untriaged issues. `<repo>`: the origin remote's `owner/name`
  (`gh repo view "$(git remote get-url origin)" --json nameWithOwner,hasIssuesEnabled,viewerPermission`, never gh's
  default repo, which in a fork is upstream). Stats lines' `repo` is the `name` part alone. Create the label once if missing:
  `gh label create needs-triage -R <repo> --color FBCA04 --description "Maintainer needs to evaluate this issue" 2>/dev/null || true`.
  A note gets no other label and no Priority: issues carry only the triage flow's labels, never a `retro-note` label.
- No issues to write to (outside a repo, issues off, or `viewerPermission` not `WRITE`, `MAINTAIN` or `ADMIN`, as
  on a machine with no repo of its own): the note is a local file instead, `~/.retro-notes/<folder>/<slug>.md`,
  `<folder>` `<repo>`'s `name` part, else the main checkout's folder name
  (`basename "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")"`, the same from every worktree),
  or `global` outside a repo, shared with Pibbi. It starts `# <title>`, then the
  same body; a merge appends a `## <YYYY-MM-DD>` section instead of a comment. Every `gh issue` step below acts on
  the file: list = the folder's `# ` lines, close or drop = delete the file.
- Notes are public. Write every note as a proper issue anyone may read, whatever the repo's visibility: never a
  session id, transcript, log or home path, hostname, username, token, secret, raw command line or output beyond
  the friction summary, nor another repo's private code or data. Evidence is public-safe: `path:line` in `<repo>`,
  PR and issue URLs, a short quoted error message with any secret, path or private name cut. Generalise what a
  private session taught ("a .NET test project", not its name).
- Title: one line naming the snag. Body, in this order:
  - `**Kind:** check` (`check` | `rule` | `doc` | `tool`)
  - `**Seen:** 1` (how many times it came up)
  - `**Big:** no` (`yes`: too large for a flush to build in passing)
  - what went wrong or cost time, and the change that would prevent it
  - `## Evidence`, a list of public-safe evidence

## note

Run once per session, when its goal is done or before a handoff. First run
`bash "${CLAUDE_PLUGIN_ROOT}/retro-summary.sh" "${CLAUDE_SESSION_ID}"`: about 10 lines of this session's friction from
the usage-stats file (gate verdicts in order, tool errors, commands failing 3+ times, compactions, handoffs).
From that summary and your own memory, note the retro-worthy items: friction, mistakes an automated check could have
caught, a missing rule or doc, a tool that misbehaved. Two or more verdicts mean extra review rounds; "not verified"
means a timeout or similar. Never copy raw command detail into a note beyond what the summary shows. Do not reread
the transcript and use no subagent. Write no code, open no PR and no other issue, show no card.

First list the open notes, one line each:
`gh issue list -R <repo> --label needs-triage --state open --limit 1000 --json number,title,body --jq '.[] | select(.body // "" | startswith("**Kind:**")) | "\(.number) \(.title)"'`, and per snag the other
open issues: `gh issue list -R <repo> --state open --search "<two or three key words> in:title" --json number,title`.
That is all you read, apart from the one issue you merge into:

- A note's title already covers the snag: comment `## <YYYY-MM-DD>` with the new public-safe evidence, then
  re-read the body and raise its `**Seen:**` by one (`gh issue edit <n> -R <repo> --body-file …`).
- Another open issue covers it: comment the evidence there; open no note.
- Otherwise: `gh issue create -R <repo> --label needs-triage --title "<title>" --body-file …`.

Reply with one line per note opened or merged into (its URL), or that there was nothing to note.

## flush

Flush is user-invoked only. If you invoked this command yourself rather than the user typing it
(a rule, a hook, an orchestrator or another agent asked), stop and say so: nothing flushes automatically.

Scope: `flush` covers only `<repo>`'s open notes and findings; `all` covers every open note
`gh search issues --label needs-triage --state open --limit 1000 --json repository,number,title,body` finds, its body
starting `**Kind:**`, with `--owner` for you and each org in
`gh org list`, plus every local note under `~/.retro-notes/`, and every repo's findings; `flush` also takes its own
`<folder>`'s local notes.
Every step stays inside the scope. The cutoff file is `${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-retro-last-flush`
(the stats are per machine, so it is too), lines `<owner/name> <ISO-8601>` and `all <ISO-8601>`. Each repo's cutoff
is the later of its line and the `all` line; no line in either: all.

1. Repeated reviewer findings, from Claude Code's stats only: `${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-stats.jsonl`.
   Its `"kind": "findings"` lines are done-gate code-review rounds whose reviewers found problems: `repo` names it,
   `findings` lists `{reviewer, text}`, `ts` dates it. Read only in-scope repos' lines after their repo's cutoff.
   Group findings that describe the same mistake in 2 or more gate runs (same kind of problem, not the same
   wording); a repeat within one run is not a repeat. Each group becomes a `check` note, opened or merged as in
   `note`: one deterministic check (lint rule, test, script in the repo's check command or CI) that would have
   caught all of it, citing reviewer, count, first and last date and two or three findings rewritten public-safe.
   A finding that is a reviewer's own timeout or throttle report is no code mistake: when it repeats, propose
   raising the reviewer budget or splitting the diff, never a check.
2. Read the `pb` plugin's `retro` skill (the newest
   `${CLAUDE_CONFIG_DIR:-~/.claude}/plugins/cache/*/pb/*/skills/retro/SKILL.md`) as a lens only: judge notes by its
   candidate categories and Reference; do not follow its Steps.
   Take the in-scope open notes, ranked by `Seen` (highest first):
   - close what main already has (`gh issue close <n> --reason completed --comment "<where main has it>"`),
   - merge duplicates: add the evidence and `Seen` to one, close the rest `--reason "not planned"` naming it,
   - read a note's comments only when it needs more detail.
3. Grill the user on the survivors in rounds with AskUserQuestion. One card per note or merged group, its
   question carrying the note's gist and evidence; options build / reword / drop / mark big, the recommended one
   first. Notes that depend on another go in a later round.
4. After the user confirms, build every confirmed note (no cap):
   - a code repo: one worktree and one PR for all its notes, its body saying `Fixes <owner/name>#<n>` per note,
     shipped with `/pb:shippediduda`; the merge closes the notes,
   - dotfiles (`~/dotfiles`): one commit on `main`, pushed, then `gh issue close <n> --comment "<commit URL>"`,
   - a local note: delete its file once the change it names is made.

   Reword edits the title or body; drop closes the note `--reason "not planned"`; mark big sets `**Big:** yes`
   and leaves it open. Then set each in-scope repo's line in the cutoff file to now (UTC, ISO-8601), and for `all`
   the `all` line too, keeping the other lines.
