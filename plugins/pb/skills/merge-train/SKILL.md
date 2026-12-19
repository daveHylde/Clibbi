---
name: merge-train
description: "Land several PRs in one repo one at a time when main requires up-to-date branches and has no merge queue. Use when queueing, levelling or overseeing PRs to auto-merge."
---

The **train** is `merge-train.sh` beside this file: a script, no model, that lands a repo's open PRs with auto-merge
on, one at a time. Each round (every 60 s) it brings the oldest BEHIND PR level with main, but only while no other
queued PR has CI running, so every PR merges on its own green run instead of racing the others back behind main.
It wakes you only when a PR needs a decision.

## 1. Queue a PR

Queue only a PR whose author has handed it over and stopped pushing: CI green, review findings fixed, no open threads.
From the repo's checkout:

```bash
<skill dir>/merge-train.sh enqueue <N> --notify <herdr name or pane ID of who hears about it>
```

It turns on squash auto-merge for the PR, records the `--notify` target as the one its reports (pulled, merged) go
to, and starts the train (step 2) if none runs. The branch is now the train's; nobody else pushes to it or runs
`gh pr update-branch` on it. Without herdr, drop `--notify` and read the train's log.

## 2. The train

One train per repo, holding a lock in `~/.local/state/merge-train/<owner_repo>/`; a second start exits with "a train
already runs". `enqueue` starts it in the background, logging to `train.log` there, with its pid in `pid`. Started by
hand instead, `merge-train.sh --notify <name>` sends reports for PRs queued without a target to `<name>`; train
options given to `enqueue` (`--hours`, `--interval`) pass on to the train it starts. the tingfinn board (tingfinn `--train`)
runs it as its child: it restarts the train if it dies early and stops it on quit.

It keeps running while the queue is empty, for 12 hours (`--hours`). It runs while its lock is held
(`! flock -n <state dir>/lock true`); `tail` the log; the next `enqueue` restarts it if it has stopped.

### status.json

The train writes `status.json` in the state dir (atomically, via a temp file) at start, after each round and on exit.
the tingfinn board (tingfinn) shows it; `jq . <state dir>/status.json` reads it too. A file saying `running` whose `pid` is
gone means the train died.

```json
{
  "version": 1,
  "repo": "owner/name",
  "updated_at": "2026-12-18T10:00:00Z",
  "running": true,
  "pid": 12345,
  "started_at": "2026-12-18T08:00:00Z",
  "stops_at": "2026-12-18T20:00:00Z",
  "queue": [
    { "pr": 42, "title": "Add feature", "merge_state": "BLOCKED", "ci": "running", "notify": "kid-a" }
  ],
  "next": 42,
  "last_merged": { "pr": 40, "at": "2026-12-18T09:30:00Z" },
  "last_pulled": { "pr": 41, "at": "2026-12-18T09:00:00Z", "reason": "it conflicts with main" }
}
```

- `queue`: open PRs with auto-merge on, in landing order: not BEHIND first, then BEHIND, each by number.
- `merge_state`: GitHub's `mergeStateStatus`.
- `ci`: `running`, `passing`, `failing`, or `""` when not checked (BEHIND).
- `notify`: who hears about the PR (its recorded target, else the train's `--notify`); absent when nobody.
- `next`: the first car; `0` when the queue is empty.
- `last_merged`, `last_pulled`: `null` until one happens; kept across restarts.

## 3. Act on its reports

Reports arrive at the PR's recorded target as `from merge-train (<repo>): …`: as mail when the target has claimed a
herr-nilsson inbox (`../herr-nilsson/mail.sh`), so nothing is typed into its input field, else as a prompt; one
refused while you wait on your user is resent next round.

- **merged #N**: the work is done. Close the author's session and `wt remove` its worktree (`-D` after a squash merge).
- **pulled #N** (auto-merge is now off, the train has moved on to the next PR): hand the PR back to its author with the
  reason, who owns the branch again until they report it ready and it is queued again (step 1). The reasons:
  - a check failed twice on one head commit level with main (the train already reran the failed jobs once, so a
    flake does not get here): the author fixes it;
  - it conflicts with main: the author merges main and resolves;
  - blocked with no check failing or running for 3 rounds: a required review or an unresolved thread. Look before
    handing back; a missing approval may be yours or the user's to give.
  - it is labelled `needs-human`: a human verifies it before it merges, so the train never lands it. Queue it again
    once they approved and the label came off.
