# Changelog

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
