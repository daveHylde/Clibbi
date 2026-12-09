# Changelog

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
