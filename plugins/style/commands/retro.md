---
description: "Retro notes. `/style:retro note`: once, when the goal is done or before a handoff, note this session's retro-worthy things, cheaply. `/style:retro` (or `flush`): the real retro, user-invoked only, on this repo's open notes — grill them and land one PR; `/style:retro all`: the same for every repo."
argument-hint: "[flush|all|note] [context]"
---

Mode and context: "$ARGUMENTS". The first word picks the mode: `note`; `all` (flush every repo); or `flush`
for this `<repo>` only (also when it is empty or any other word; then the whole text is context).

Notes are shared with Pi's Pibbi `/retro`; keep their path and format exactly as below.

## Notes dir

`<dir>` is `$CLIBBI_RETRO_NOTES_DIR` with `~` expanded, default `~/.local/share/retro-notes`:
`dir=${CLIBBI_RETRO_NOTES_DIR:-$HOME/.local/share/retro-notes}; dir=${dir/#\~/$HOME}`.

When `<dir>` is the top of a git repo (`git -C "$dir" rev-parse --show-prefix` succeeds and prints nothing), notes
travel between machines through it:

- Pull before reading: `git -C "$dir" pull --rebase --autostash`.
- After writing, `git add` only the files this run wrote, merged into or deleted (never `add -A`), commit with the
  message `<mode>: <repo>: <title or summary>` (mode `note` or `flush`; `all` commits as `flush: all: <summary>`), and `git push origin HEAD:main`.
- A rejected push: pull with rebase as above and push again. A rebase conflict: `git rebase --abort`,
  `git reset --keep origin/main`, then redo the write or merge (a lost append is acceptable).

Not a git repo: notes stay local.

## Note format

- One note per item; a new note is always a new file (concurrent writers never collide), the only edit is the
  merge in `note` below: `<dir>/<repo>/<date>-<session>-<slug>.md`.
  - `<repo>`: the name the done gate gives its `findings` lines' `repo`. With an origin remote: its URL minus a
    trailing `/` and `.git`, the part after the last `/` or `:`. Without: the basename of
    `git rev-parse --path-format=absolute --git-common-dir` minus a trailing `/.git`. `global` outside a repo.
  - `<date>`: local `YYYY-MM-DD`. `<session>`: the first 8 characters of the session id (`${CLAUDE_SESSION_ID}`).
    `<slug>`: kebab-case, at most 6 words. If the file exists, append `-2`, `-3`, ….
- Frontmatter, keys in this order:
  - `title`: one line naming the snag
  - `kind`: `check` | `rule` | `doc` | `tool`
  - `big`: `true` | `false` (true: too large for a flush to build in passing)
  - `seen`: how many times it came up; a new note starts at `1`
  - `session`: the full session id, `${CLAUDE_SESSION_ID}`
  - `evidence`: YAML list of strings: `file:line`, log paths, PR or issue URLs, the session transcript path
  - `status`: absent until a flush sets `in-pr`, `built` or `dropped`; a note without one is open
  - `pr`: the PR URL, set with `in-pr`
- Body: free-form, with as much evidence as is useful (log lines, diffs, `file:line`).

## note

Run once per session, when its goal is done or before a handoff. First run
`bash "${CLAUDE_PLUGIN_ROOT}/retro-summary.sh" "${CLAUDE_SESSION_ID}"`: about 10 lines of this session's friction from
the usage-stats file (gate verdicts in order, tool errors, commands failing 3+ times, compactions, handoffs).
From that summary and your own memory, note the retro-worthy items: friction, mistakes an automated check could have
caught, a missing rule or doc, a tool that misbehaved. Two or more verdicts mean extra review rounds; "not verified"
means a timeout or similar. Never copy raw command detail into a note beyond what the summary shows. Do not reread
the transcript and use no subagent. Write no code, open no PR or issue, show no card.

In a git `<dir>`, pull first. Per item, list the titles of the repo's open notes, one line
each: `grep -L '^status:' "$dir/<repo>"/*.md | xargs -r grep -H '^title:'`. That is all you read, apart from the one note you
merge into:

- A title already covers the snag: append a `## <YYYY-MM-DD> <session8>` block with the new evidence to that
  note's body and bump its `seen`; keep its `session` and `evidence` frontmatter.
- Otherwise: write a new note file.

In a git `<dir>`, then commit and push the notes.

Reply with one line per note written or merged into (its path), or that there was nothing to note.

## flush

Flush is user-invoked only. If you invoked this command yourself rather than the user typing it
(a rule, a hook, an orchestrator or another agent asked), stop and say so: nothing flushes automatically.

Scope: `flush` covers only this `<repo>`'s directory `<dir>/<repo>/` and its findings; `all` covers every repo
directory under `<dir>`. Every step stays inside the scope. `.last-flush` files hold lines `pi <ISO-8601>` /
`claude <ISO-8601>`: `<dir>/<repo>/.last-flush` per repo, `<dir>/.last-flush` for `all`. Each repo's cutoff is the
later `claude` timestamp of `<dir>/<repo>/.last-flush` and `<dir>/.last-flush`; no file or no line in either: all.

0. In a git `<dir>`, pull first.
1. For in-scope notes with `status: in-pr`, check the PR (`gh pr view <url> --json state`). If it merged, set `status: built`.
2. Delete the in-scope notes whose status is `built` or `dropped`.
3. Repeated reviewer findings, from Claude Code's stats only: `${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-stats.jsonl`.
   Its `"kind": "findings"` lines are done-gate code-review rounds whose reviewers found problems: `repo` names it,
   `findings` lists `{reviewer, text}`, `ts` dates it. Read only in-scope repos' lines after their repo's cutoff. Group findings that describe the same mistake in 2 or more gate runs (same kind of problem, not the same
   wording); a repeat within one run is not a repeat. Each group becomes a note candidate of kind `check`: one
   deterministic check (lint rule, test, script in the repo's check command or CI) that would have caught all of
   it. A finding that is a reviewer's own timeout or throttle report is no code mistake: when it repeats, propose
   raising the reviewer budget or splitting the diff, never a check.
4. Read the `pb` plugin's `retro` skill (the newest
   `${CLAUDE_CONFIG_DIR:-~/.claude}/plugins/cache/*/pb/*/skills/retro/SKILL.md`) as a lens only: judge notes by its
   candidate categories and Reference; do not follow its Steps.
   Take the in-scope notes without a status, plus the step-3 candidates, ranked by `seen`
   (highest first):
   - drop what main already has (read the repo's current default branch),
   - merge duplicates,
   - open a cited session transcript only when a note needs more detail.
5. Grill the user on the survivors in rounds with AskUserQuestion. One card per note or merged group, its
   question carrying the note's gist and evidence; options build / reword / drop / mark big, the recommended one
   first. Notes that depend on another go in a later round.
6. After the user confirms, build every confirmed note (no cap):
   - a code repo: one worktree and one PR for all its notes, shipped with `/pb:shippediduda`,
   - dotfiles (`~/dotfiles`): one commit on `main`, pushed.

   Built notes get `status: in-pr` and `pr: <url>` (a dotfiles commit: `status: built`), dropped notes
   `status: dropped`; `big` notes stay without a status. Then set the `claude` line of each in-scope repo's `<dir>/<repo>/.last-flush` (and, for `all`, of `<dir>/.last-flush`) to now
   (UTC, ISO-8601), keeping the `pi` line. In a git `<dir>`, commit the status changes, deletions and
   `.last-flush` once, and push.
