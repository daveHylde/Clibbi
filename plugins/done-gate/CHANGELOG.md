# Changelog

## 0.10.1 - 2026-12-28

- A check that times out on `CODE REVIEW` blocks once and says the review has not started (before: the task ended not
  verified and the model was never told, so the review was silently skipped). A second timeout ends it not verified.
- The gate's tests no longer fail when `DONE_GATE_CHECK_TIMEOUT` is set where they run.

## 0.10.0 - 2026-12-23

- Reviewers get 10 minutes plus 1 per 100 changed code lines, at most 30 (before: 10 minutes whatever the diff).
- A reviewer that times out is asked for once more; a second timeout ends the round not verified, naming it.
- `checkTimeoutMinutes` in `.claude/done-gate.json` sets the check's time limit (default 10, at most 60), read at the
  fork point like `check`. `DONE_GATE_CHECK_TIMEOUT` (seconds) still wins. The Stop hook's own limit is now 65 minutes.
- A large follow-up is reviewed again: once more than `rereviewLines` (default 150, read at the fork point) lines of
  non-test code changed since the reviewed tree, `CODE REVIEW` reviews that follow-up, and prove it works runs again.
  Merging the default branch does not count, and no longer spends a fresh review or prove-it-works run. A passing
  `TASK DONE` after such a follow-up asks for `CODE REVIEW`, once per tree.
- A review entry written by an older gate, without the reviewed tree, stays spent without an "unbound variable" error.
- On a `<n>-<slug>` or `spec/<n>-<slug>` branch the combined and spec reviewers get issue `n`, its sub-issues and their
  comments as the spec (3000 characters per issue, 20000 in total, cuts marked), when the slug fits the issue's title.
  A GitHub failure is reported and the review runs without the text.

## 0.9.1 - 2026-12-19

- Under pi (`AI_AGENT=pi`) the SessionStart hook prints nothing: pi has its own verify gate (Pibbi `task_done`).

## 0.9.0 - 2026-12-17

- Background reviewers: a launch stub (`Async agent launched … agentId: <id>`) no longer reads as a report with no
  FINDINGS line. The gate takes the reviewer's hand-back message (else, once finished, its last text) from its
  subagent transcript; while one is still running, the Stop passes and a later Stop judges the round. Every
  background review had ended "not verified", with no findings recorded. The block no longer asks for foreground runs.
- A last line holding both `TASK DONE` and `CODE REVIEW` blocks with "one keyword per line" instead of running neither.

## 0.8.0 - 2026-12-09

- A final `CODE REVIEW` or `TASK DONE` line may name another worktree after the keyword, by branch or path
  (`CODE REVIEW spec/321-drawer-headers`): a spec owner sits in the main checkout while the spec branch lives in
  another worktree, where the gate found no diff and named no reviewers. The gate then checks and reviews that
  worktree, and keeps gating it for the session (judging the round, re-checks, new prompts) until a task ends there.
  A name that is neither a worktree path nor a branch checked out in one blocks with a hint.
- Reviewer prompts say to review the whole diff from the fork point, never only the commits after a merge commit.

## 0.7.1 - 2026-12-09

- Files edited while a code review round runs (reviewers, prove it works) are checked when the round is judged: the
  check runs on them and a failure blocks like any failing check. Before, a round that passed or ended not verified
  moved the task's base past those edits unchecked.
- The fail counts (check and prove it works) start afresh with each new task, and a `/verify` pass resets the check's.
- A spent review and a prove-it-works pass belong to the branch at its fork point, so a reused branch name starts
  fresh; on the default branch itself (or with no fork point) they last for the current task only. Recording one
  drops entries for branches deleted locally. Branches reviewed before 0.7.1 are reviewed once more.
- A round past the 10-minute review cap no longer spends the review. A round where only prove it works ran, with no
  check configured, says prove it works passed instead of claiming a code review.

## 0.7.0 - 2026-12-09

- Prove it works: when `proveItWorks` names a skill, a code-review round whose check passed (or with no check) also
  asks for the `prove-it-works` agent to follow that skill against the real build, beside the reviewers. Its report
  must end with `VERDICT: PASS` or `VERDICT: FAIL` (its last `VERDICT:` line counts, so trailer text after it is
  fine); anything else, a missing verdict line or no report counts as a failing check: it cannot be dismissed (a new
  prompt keeps it owed), every Stop asks for it again (without the spent reviewers) and counts a round, and after 3
  failed rounds per repo it is over to you. Past 10 minutes the round ends not verified and the run stays owed. A PASS
  counts even in a round that ends early. A `proveItWorks` that is not a string is a config error. A launch that
  failed with an unknown agent type (no verdict) asks you to restart Claude Code, like a reviewer's, and counts nothing.
- `proveItWorks` is read from the fork point, even when the fork point has no check, so a branch cannot remove it.
  Unset, it is skipped silently. `TASK DONE` and `/verify` never run it.

## 0.6.0 - 2026-12-09

- Code review: a final `CODE REVIEW` line (from `/code-review` or the ship) runs the check on the branch's code
  changes since its fork point, then, once it passes, asks for reviewers over that diff (plus uncommitted work): one
  `combined-reviewer` for under 50 changed lines in at most 2 code files (docs and lockfiles not counted), else
  `standards-reviewer` and `spec-reviewer` side by side; legacy `full` mode forces the two. The next Stop judges their
  `FINDINGS:` lines; a reviewer past 10 minutes, without a report, or whose report has no `FINDINGS:` line ends the
  round not verified. A failing check launches no reviewer. A repo with no check is still reviewed once, then ends
  not verified.
- One code review per branch in a repo, across sessions and prompts: after it, `CODE REVIEW` and `TASK DONE` only
  re-run the check. It is spent only once every reviewer reported a `FINDINGS:` line. A new prompt drops a review
  round still waiting for reports. Findings are advisory: fix each or dismiss it with a reason.
- A remembered check pass also keys on the files given to the check, so a `TASK DONE` pass on the task's files does
  not skip the branch-wide check at `CODE REVIEW`.
- Rounds whose reviewers found problems append a `findings` event (repo, and per finding its reviewer and text, at
  most 20 of 200 characters) to `clibbi-stats.jsonl` when that file exists.
- A reviewer report with no `FINDINGS:` line and an unknown agent type error ends the round not verified, asking you
  to restart Claude Code to load the renamed agents; the other reviewers' findings are still shown and logged.
- The session-start instruction explains `CODE REVIEW`.

## 0.5.0 - 2026-12-09

- Breaking: `TASK DONE` runs verification only: the repo's `check`, with the changed code files (no deletions, docs or
  lockfiles) as `"$@"`. No reviewer runs on `TASK DONE`; code review returns under its own trigger. A pass adds one
  status line; a fail blocks with the output's last 1500 characters and a log file path, cannot be dismissed, and
  hands over after 3 failed rounds per repo. A 10-minute timeout, or no check configured, ends the round not
  verified.
- Breaking: config is read as committed at the branch's fork point with origin's default branch (else the task's
  start snapshot). Keys are now `{"mode": "on|off", "check", "proveItWorks"}`; legacy `light` reads as `on`, `full` as
  `on` with forced two reviewers, and `command` / `quickTest` act as `check` with a deprecation note.
- New `/verify` command: runs the check on the current tree at any time, with no round and no counter.
- What to do: replace `command` / `quickTest` with one `check` key that passes `"$@"` on where it wants the files
  (e.g. `{"check": "npm test && npx vitest related --run \"$@\""}`), commit it on the default branch, and restart
  Claude Code to load `/verify`.

## 0.4.0 - 2026-12-09

- Breaking: renamed from `verify-gate` to `done-gate` (plugin, hook script, state dir `clibbi-done-gate`). Config
  moves to `.claude/done-gate.json`; `.claude/verify-gate.json` is still read when the new file is absent.
- Repos under `${CLAUDE_CONFIG_DIR:-~/.claude}/plugins` are never snapshotted or gated, so plugin installs and
  updates don't trigger the gate.
- What to do: run `/sitrep:setup` full (or uninstall `verify-gate@clibbi` and install `done-gate@clibbi`), restart
  Claude Code, and rename `.claude/verify-gate.json` to `.claude/done-gate.json` in your repos.

## 0.3.0 - 2026-12-09

- Breaking: rounds ask for the renamed agents (`combined-reviewer`; full mode `prove-it-works`, `standards-reviewer`, `spec-reviewer`). The prove-it-works prompt asks for `VERDICT: PASS` or `VERDICT: FAIL` only; verdict parsing is unchanged.
- What to do: update the `agents` plugin to 0.3.0 and restart Claude Code, or rounds end not verified.

## 0.2.0 - 2026-12-07

- Reports `verdict` (passed, problems found, not verified) and `task_done` (the verdict, `no diff` or `gate off`)
  to the usage-stats file, only when it exists (usage-stats installed).

## 0.1.0 - 2026-12-07

- First release, Pibbi verify-gate parity as Claude hooks. A `TASK DONE` final line makes the Stop hook check
  the task's code diff (docs and lockfiles alone skip it): the repo's `command` runs first (two failures end
  NOT VERIFIED), then a review round the model runs and the gate judges from the transcript. Light (default):
  `light-reviewer` after the repo's `quickTest`, 1 round, 5 min. Full: verifier, correctness-reviewer and
  spec-reviewer, 2 rounds, 10 min. Config: `.claude/verify-gate.json` `{mode, command, quickTest}`.
