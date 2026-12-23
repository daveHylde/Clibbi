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

CI green means `ci-green.sh <N>` (beside this file) exits 0: every run on the PR's head commit has finished and the
latest run of every workflow ended in `success`, `skipped` or `neutral`, at least one in `success`. Other checks on the
commit (third-party check runs, commit statuses) count the same way. Mergeable state is
not proof: an `UNSTABLE` PR whose runs were cancelled would merge before its CI ran. A cancelled run is re-run by the script (and blocks, so ask again once it finishes); a failed,
running or missing one only blocks. Run it again before declaring a PR merged-ready.

From the repo's checkout:

```bash
<skill dir>/merge-train.sh enqueue <N> --notify <herdr name or pane ID of who hears about it>
```

It turns on squash auto-merge for the PR, records the `--notify` target as the one its reports (pulled, merged) go
to, and starts the train (step 2) if none runs. The branch is now the train's; nobody else pushes to it or runs
`gh pr update-branch` on it. Without herdr, drop `--notify` and read the train's log.

In herdr, `enqueue` (and the ready gate's `queued`) tells pb's `attention` that your session waits for the train, not the
user, until your next turn starts. Woken and still waiting for it → `attention declare other 'the merge train lands #<N>'`
before you end the turn; the same goes for CI or another session you wait for, naming that.

### The ready gate

Under `/herr-nilsson`, `ready-gate.sh [--yes] [--approved <id>] <N>` (beside this file, run from the repo's checkout) does step 1 and
applies the run's merge mode, with no model: an implementation session runs it on its own PR, and tingfinn's `e` runs
it with `--yes`, the user's override of the mode and of a hold. It reads the mode from `merge_mode.mode` in the decisions file,
`~/.claude/herr-nilsson/<owner_repo>.decisions.json` (no file or no mode counts as `none`). It prints one line whose
first word is the outcome, and exits with that outcome's code:

| Exit | Stdout | When | Then |
|---|---|---|---|
| 0 | `queued #N: …` | CI green, no unresolved thread, and the mode allows it (`all`; `safe-only` with no risky path; any mode with `--yes` or an approval), and no hold applies | it ran `gh pr merge <N> --squash --auto`; the train has it |
| 1 | `not-ready #N: CI: …; <k> unresolved review threads` | `ci-green.sh` exits 1 (it names each failing, running or missing run) or a review thread is open | fix what it names, run the gate again |
| 3 | `decide #N: …` | mode `none` (or unset), or `safe-only` and the PR touches a risky path | it mailed `herr-nilsson-<repo>` `decide: merge #N? …`; wait for the yes |
| 4 | `verify #N: … on change <id>, …` | `needs-human` on the PR or on one of its issues (below), or the PR is not the approved change, whatever the mode, `--yes` included | run your verify round; nothing is queued |
| 5 | `held #N: hold: …` | a `- hold:` line in herr-nilsson's standing orders covers a file the PR touches, or its files cannot all be listed (`/herr-nilsson`, Standing orders), whatever the mode; `--yes` excepted | nothing is queued; mail herr-nilsson `stuck: …` with the line, and run the gate again once it says the hold is lifted |
| 2 | (stderr) | bad arguments, or `gh` (in `ci-green.sh` too), `tingfinn`, the queue or the mail failed, or the standing orders cannot be read | |

The PR's issues are those it closes, that of its branch `spec/<number>-…` and, in a repo on Track, each key of the repo's
queue (`ABC-22`, any case) in its branch name or title; another queue's key is ignored. Numbers are read with `gh`,
keys with `tingfinn issue show`, so those need the `tingfinn` plugin and a valid token. `tingfinn issue queue` is
asked whenever the branch or title has something shaped like a key (`utf-8` too), on either tracker. An issue or queue
that cannot be read exits 2 and queues nothing.

`<id>` is the PR's change id: 12 hex characters over its diff, not its head commit, so merging the base branch leaves
it alone unless that changed the lines around the PR's own. After the user approves in a verify round, pass
`--approved <id>` with the id the user approved, never one from a later run. It passes `needs-human` and the merge
mode, never a hold, and is kept in the train's state directory: later runs need no flag, and take the PR's
`needs-human` label off. Once the PR is another change, the gate puts the label back and says `verify`; an id that is
not the PR's current change is refused the same way and not stored. A `needs-human` that neither the gate nor the train
put back is the user's: without `--approved` it ends the stored approval and gives `verify`.

The merge is tied to the head the gate judged (`--match-head-commit`): a push during the run fails it and queues
nothing. After queueing, the train checks an approved PR's change id on every new head and pulls it, with `needs-human`
back on, once it is another change; merging main alone changes nothing.

Readiness is checked first, so `verify`, `held` and `decide` come only for a ready PR, in that order. `safe-only`'s risky paths are built in,
with no per-repo override: migrations (`*migrat*`), CI config (`.github/`, `.gitlab-ci.yml`, `.circleci/`,
`.buildkite/`, Azure Pipelines, Jenkinsfile), infra and deploy (`infra/`, `*deploy*`, Terraform, Bicep, `k8s/`,
`helm/`, `charts/`, Dockerfiles, compose files), dependency manifests and lockfiles (npm, Bun, Yarn, pnpm, Go, Cargo,
Python, Ruby, .NET, Maven, Gradle, Composer, Nix) and auth and secrets (`*auth*`, `*secret*`, `*credential*`,
`*password*`, `.env` files, `.pem`, `.key`). The globs are in the script's `risky`. A deleted public API is not
detected.

## 2. The train

One train per repo, holding a lock in `~/.local/state/merge-train/<owner_repo>/`; a second start exits with "a train
already runs". `enqueue` starts it in the background, logging to `train.log` there, with its pid in `pid`. Started by
hand instead, `merge-train.sh --notify <name>` sends reports for PRs queued without a target to `<name>`; train
options given to `enqueue` (`--hours`, `--interval`) pass on to the train it starts. The tingfinn board (`--train`)
runs it as its child, reporting to herr-nilsson for PRs no session owns: it restarts the train if it dies early and
stops it on quit.

It keeps running while the queue is empty, for 12 hours (`--hours`). It runs while its lock is held
(`! flock -n <state dir>/lock true`); `tail` the log; the next `enqueue` restarts it if it has stopped.

### status.json

The train writes `status.json` in the state dir (atomically, via a temp file) at start, after each round and on exit.
The tingfinn board shows it; `jq . <state dir>/status.json` reads it too. A file saying `running` whose `pid` is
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
- `notify`: the PR's recorded enqueue target, else the train's `--notify`; absent when neither. Reports go to the
  PR's owner on the board first (step 3).
- `next`: the first car; `0` when the queue is empty.
- `last_merged`, `last_pulled`: `null` until one happens; kept across restarts.

## 3. Act on its reports

Reports arrive as `from merge-train (<repo>): …`, to the PR's owning session (the sessions file's `owners`, then its
kid, then the decisions file's `adopted`; an `owners` entry naming herr-nilsson only after those), else to the PR's
recorded enqueue target, else to the claimed inbox of its branch's spec owner (`spec/ABC-22-…`: `specabc-22-owner`;
`spec/42-…`: `spec42-owner`), else to `--notify`, else to
`herr-nilsson-<repo>`: as mail when the receiver (a session's `inbox`, else its `name`) has claimed an inbox with
`../herr-nilsson/mail.sh`, so nothing is typed into its input field, else as a prompt; one refused while the receiver
waits on its user is resent next round.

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
  - it is not the change the user approved (a push after queueing), or the change cannot be read: run the ready gate
    again; a changed one goes back through the verify round.
