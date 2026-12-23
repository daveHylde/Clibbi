# Changelog

## 1.4.0 - 2026-12-23

- A slots card replaces the capacity card and the snapshot's capacity line: used and total for specs, agents and heavy
  jobs, the unfinished specs against their limit, and why new work is paused.
- `--capacity` is now `--slots <path>/slots.mts`. Needs pb 0.42.0.

## 1.3.0 - 2026-12-23

- `--attention <path>/attention` (pb's): Waiting on you shows every session of this repo's workspace that waits for
  you, after the decisions file's items, and `enter` goes to its tab. A session in an item's tab is that item's row.
- The decisions file's items now come before the blocked and wizard tabs read from herdr.

## 1.2.0 - 2026-12-23

- The reminder is gone: tingfinn re-pings about nothing. pb's `attention` is the one source of pings, herr-nilsson's
  queue included. An old `--remind` on the command line is accepted and ignored.

## 1.1.0 - 2026-12-23

- `tingfinn issue show|list|status|priority|label` reads and changes the repo's GitHub issues and prints JSON.
  Status and Priority are single-select fields on a GitHub project linked to the repo (the lowest-numbered open one,
  or `--project <n>`); without one, or without the `read:project` scope, reads warn and writes fail.
- In a repo whose tracker doc links `https://<host>/board/<QUEUE>`, `tingfinn issue` reads and changes that Track
  queue instead. `tingfinn token` saves the personal token it needs, read from a hidden prompt, per host with mode 600.
  `priority <ref> none` fails there: Track has no such priority.
- In such a repo the board is filled from the queue: your own and unassigned issues, and others' only while this repo's
  session, PR or waiting item is on them. PRs still come from GitHub, tied by session or by a key in branch or title.
  The board says when the token is about to expire.
- The board shows the open issues grouped by priority and sorted by status, each with its session and PR, and counts
  those closed in the last 30 days, and open ones with status Done or Won't do by their last update; what belongs to no issue is under Off board. The Tabs, Open PRs, Upcoming and
  Plan ahead sections and the Work card are gone from the screen; `snapshot` keeps the upcoming items and the plan.
- A board row shows its issue's sub-issue progress, its place on the plan and what it waits for. A sub-issue has a row
  only while it has a session, a PR of its own or a waiting item. `issue` in the board files takes a number or a Track
  key, on `waiting`, `upcoming` and `plan` items too, `"#42"` included; a value that is neither is no issue for that
  item. An open sub-issue with status Done or Won't do counts as finished.
- The board and `snapshot` take `--project <n>`, as `tingfinn issue` does.
- `setup-project.sh` gives a repo that project: it creates and links one when there is none, adds the Status and
  Priority fields or their missing options and puts the open issues on it, without changing a value already set.
- `tingfinn issue queue` prints the Track queue the repo's issues are in, `""` on GitHub, for the dispatcher.
- `tingfinn issue add-missing` puts the open issues missing from the GitHub project on it, `todo` when labelled ready
  for an agent, else `backlog`. A write the repo has no project or token scope for exits 3.

## 1.0.2 - 2026-12-23

- README: `--capacity` shows herr-nilsson's slots line, and `--dispatch` fills the machine's free spec slots.

## 1.0.1 - 2026-12-22

- A repo name with a dot (or any character outside `[a-z0-9_-]`) gets `-` there in `herr-nilsson-<repo>`, the name
  tingfinn shows, mails and hands to the train and the dispatcher.

## 1.0.0 - 2026-12-21

- **Breaking:** `--nilsson` is gone; the board is two files split by writer: `--decisions` (herr-nilsson's goal, merge
  mode, waiting, upcoming, plan, adopted sessions; `t` rewrites only its merge mode) and `--sessions` (the
  dispatcher's sessions, owners).
- `--dispatch <dispatch.sh>` runs herr-nilsson's dispatcher as a supervised child beside `--train`'s train.
- `e`, `x` and `t` act in code, no model: `e` runs the merge train's `ready-gate.sh --yes <N>` and shows its outcome
  line, `x` turns auto-merge off, `t` writes the merge mode. `M` and `a` go to herr-nilsson.
- `--capacity` now points at herr-nilsson's `capacity.sh`.

## 0.9.0 - 2026-12-19

- A PR labelled `needs-human` is held for verification: `⏸`, state `held for verification`, owner `verification`
  (never dangling). Open PRs now carry their labels.

## 0.8.0 - 2026-12-19

- `--capacity <capacity.sh>` shows lille-gubben's capacity line (heavy slots, CPU pressure, free memory, verdict) as
  the board's first line, red on `hold`, and as `snapshot`'s second line; herr-nilsson starts tingfinn with it.
- Same code as Pibbi's tingfinn: `snapshot` prints Markdown (one `##` heading per section); kids drop the subagent
  fields (`kind`, `id`): ticket subagents are their implementation session's business; `owners` is keyed by PR number.

## 0.7.0 - 2026-12-19

- `m` is gone: no key messages a kid or an implementation session directly; messages follow the org chart.
- Kids carry a `role` (`spec` for your spec sessions, `implementation` for spec owners), shown on their line.
- Needs triage is marked as herr-nilsson's input.

## 0.6.0 - 2026-12-19

- You talk to herr-nilsson only: `M` and `a` go to herr-nilsson; `N` is gone. `e`, `x` and `t` are work orders to
  lille-gubben, head of operations, and the train `--train` runs reports to `lille-gubben-<repo>`.
- `tingfinn snapshot` prints the board once as plain text (the screen's sections and rows) and exits.
- Open PRs show their owner; one with no owner (no kid, `owners` entry or waiting item holds it, and the train does not)
  is **dangling**: a red `!`.
- `--remind <duration>` (default `2h`, `0` off) re-pings you about the first waiting item while it waits, pointing to
  herr-nilsson's pane; never per item, never twice within a minute.
- The nilsson JSON, now written by lille-gubben, gains `owners`, `waiting[].pr` and, for subagent workers,
  `kids[].kind`, `id` and `branch`.

## 0.5.0 - 2026-12-19

- Renamed from `nilsson-dash` to `tingfinn`, after the pane it runs in beside herr-nilsson: plugin `tingfinn@clibbi`,
  cache dir `${XDG_CACHE_HOME:-~/.cache}/tingfinn/`, binary `tingfinn`. Enable `tingfinn@clibbi` in place of
  `nilsson-dash@clibbi`. The `--nilsson` flag and `<owner_repo>.nilsson.json` keep their names.
- `M` messages lille-gubben (`lille-gubben-<repo>`), herr-nilsson's worker, about the selected row, through its inbox
  when claimed, else `herdr agent prompt`; the new `N` does the same to herr-nilsson. `e`, `x`, `a` and `t` still go to
  herr-nilsson.

## 0.4.0 - 2026-12-19

- `M` messages herr-nilsson about the selected row: the message starts `user about <what it is> (<the row as
  shown>)`, naming the waiting item, PR, issue, kid or tab, so you need not retype which task you mean.
- Renamed from `nilson-dash`, for herr-nilsson (was hr-nilson): plugin `nilsson-dash@clibbi`, cache dir
  `${XDG_CACHE_HOME:-~/.cache}/nilsson-dash/`, flag `--nilsson` and `<owner_repo>.nilsson.json`. `--nilson` still works
  for this release. Enable `nilsson-dash@clibbi` in place of `nilson-dash@clibbi`.
- Messages to herr-nilsson (enqueue, dequeue, answer, merge mode, `M`) go into its inbox when it has claimed one,
  so they never type into its input field while the user writes there; without an inbox they go through herdr as
  before.

## 0.3.1 - 2026-12-18

- A lock wait after a refused start reports "another merge train runs" again.

## 0.3.0 - 2026-12-18

- `--train <merge-train.sh>` runs the repo's merge train as the dashboard's child: started with it (or once another
  train holding the lock stops), restarted after an early exit but not after its 12 h stop (3 refusals in a row end it), stopped on quit. `q` asks
  first while the train has PRs queued. Its exits show on the status line; its output goes to `train.log`.

## 0.2.0 - 2026-12-18

- Tabs lead with each agent's herdr state as a coloured mark in herdr's colours: working, blocked, done, idle,
  unknown.
- Open PRs are one line each, cut to fit, `#n title (author) · states`, led by a coloured mark for the most pressing state; the
  `next:` line below each PR is gone.
- Fix: the keys that message hr-nilson resolve its name before the message goes out, no longer reading the
  dashboard's state from another goroutine.
- The end-goal line under the header is gone, and `end_goal` leaves the nilson JSON; the merge mode line stays.

## 0.1.1 - 2026-12-18

- Fix: the merge train no longer shows "stopped" while it runs on btrfs. The lock is found by its inode in
  `/proc/locks` (btrfs reports another device there than `stat` does), confirmed by the holder's open files.

## 0.1.0 - 2026-12-18

- First release: `/pb:hr-nilson`'s dashboard as its own terminal UI (Go, built on first use by `build.sh`).
  Shows what waits on you, the repo's herdr tabs on every machine, open PRs with their merge-train state, the plan,
  `needs-triage` issues and the merge train. Keys enqueue and dequeue PRs, answer waiting items, message a kid or
  hr-nilson and set the merge mode; enter opens the row's tab, PR or issue.
- A SessionStart hook links the plugin to `${XDG_CACHE_HOME:-~/.cache}/nilson-dash/plugin`, where hr-nilson finds
  `build.sh`.
