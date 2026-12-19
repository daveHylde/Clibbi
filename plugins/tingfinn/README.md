# tingfinn

The repo's work board: one repo's agent sessions and subagents, open PRs, merge train and what waits on you, in one
terminal screen beside `/pb:herr-nilsson`: the bottom-right pane of herr-nilsson's tab, under lille-gubben, its head of
operations. Everything in the repo goes through it: the live parts it reads itself, the curated layer (what waits on
you, workers, owners, plan) lille-gubben writes. herr-nilsson starts it; you can also run it by hand.

## Run

```bash
"$("${XDG_CACHE_HOME:-$HOME/.cache}/tingfinn/plugin/build.sh")" --nilsson ~/.claude/herr-nilsson/<owner_repo>.nilsson.json
```

- `build.sh` builds the binary into `${XDG_CACHE_HOME:-~/.cache}/tingfinn/` when it is missing or older than the
  source, and prints its path. Needs Go, plus `gh` (signed in) and [herdr](https://herdr.dev) at run time.
- The plugin's SessionStart hook keeps `${XDG_CACHE_HOME:-~/.cache}/tingfinn/plugin` linked to the installed
  plugin, so that path survives plugin updates.
- `--repo owner/name` picks the repo; default is the current directory's. `--nilsson` is optional: without it the
  dashboard shows only the live parts.
- `--train <path>/merge-train.sh` runs the repo's merge train as the dashboard's child, reporting to lille-gubben
  (`lille-gubben-<repo>`). Run
  it from the repo's checkout. The train starts with the dashboard, unless another train holds the repo's lock (then
  the dashboard takes over when that one stops). It restarts 30 s after an early exit, but not after its own 12 h
  stop, so a train killed by hand comes back; it gives up after 3 refusals in a row (exit 2, such as `gh` failing).
  It logs to `train.log` in its state dir. Quitting the dashboard stops it.
- `--remind <duration>` (default `2h`, `0` off): while something waits on you, re-ping you
  (`herdr notification show … --sound request`) about the **first** waiting item, the one herr-nilsson has in front
  of you, that often, pointing you to herr-nilsson's pane; never one ping per item, never two within a minute. The
  first ping when an item arises is herr-nilsson's.
- `tingfinn snapshot [--repo …] [--nilsson …]` prints the board once as plain text, the same sections and rows the
  screen shows, and exits: lille-gubben reads it for the overview.

## What it shows

Read live: the repo's herdr tabs on every `herdr machine list` machine, every open PR with its checks, review and
merge state, the merge train's `status.json` (from `/pb:merge-train`) and the `needs-triage` issues. From the
nilsson JSON: the merge mode, what waits on you, each worker's issue and next step, who owns each PR, and the plan.

Under the merge mode line, sections: **Waiting on you**, **Tabs**, **Open PRs**, **Plan ahead**, **Merge train**,
**Needs triage** (herr-nilsson's input: it puts these issues to you to make them ready for an agent).

- **Tabs**: each tab with its agent's herdr state as a coloured mark, in herdr's colours: `●` working (yellow),
  `▲` blocked (red), `✔` done (cyan), `○` idle (green), `?` unknown (grey). A kid's line adds its issue, state and
  PR, with its ask and next step below.
- **Open PRs**: one line each, cut to fit, `#n title (author) · states`, led by a coloured mark for the most pressing
  state: `◌` draft, `✘` conflicts or CI failing, `✎` changes requested or open threads, `⇶` queued, `◐` CI
  running, `↓` behind main, `✔` ready. A PR's owner (from `owners`, the kid holding it, or the waiting item holding
  it) ends its states. A PR with none of those that the train does not hold is **dangling**: a red `!` and
  `dangling: no owner` first. lille-gubben adopts it or puts it to herr-nilsson.

The file is re-read on change; herdr and GitHub refresh on a timer, `r` now.

## Keys

| Key | Does |
|---|---|
| `j` `k` / arrows, `ctrl+d` `ctrl+u`, `g` `G` | Move |
| `enter` / `l` | Open the row's place: its herdr tab, else its PR or issue in the browser |
| `e` | Enqueue the PR on the merge train: sends `user: enqueue #N` to lille-gubben |
| `x` | Dequeue the PR: turns auto-merge off, then sends `user: dequeued #N` to lille-gubben |
| `a` | Answer the waiting item: sends `user answers ▶ <tab>: <what>` and your answer to herr-nilsson |
| `M` | Message herr-nilsson about the selected row: sends `user about <what it is> (<the row as shown>)`, then your message. It names the waiting item, PR, issue, kid or tab, so you need not retype which task you mean; with no row selected, your message goes as typed |
| `t` | Set the merge mode: sends `user: merge mode <mode>` to lille-gubben |
| `r`, `?`, `q` | Refresh, help, quit; with `--train`, quitting stops the train, asking first while PRs are queued; `ctrl+c` quits without asking |

Messages follow the org chart: you talk to herr-nilsson, your way in; `e`, `x` and `t` are plain commands, so they
go straight to lille-gubben, head of operations, which tells herr-nilsson the outcome. Nothing on the board messages
a kid or an implementation session directly: that is lille-gubben's channel. Messages go to `herr-nilsson-<repo>` or `lille-gubben-<repo>` (lowercased) on this machine:
into its inbox
(`${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/mail/<name>/`, the one pb's `herr-nilsson/mail.sh` claims) when it has
one, so nothing is typed into its input field, else through `herdr agent prompt`.

## The nilsson JSON

lille-gubben, its only writer, writes `~/.claude/herr-nilsson/<owner_repo>.nilsson.json` (`<owner_repo>` is
`owner/repo` with `/` as `_`), rewritten whole (temp file, then `mv`).

```json
{
  "version": 1,
  "repo": "owner/name",
  "updated_at": "2026-12-18T10:00:00Z",
  "merge_mode": { "mode": "safe-only", "set_at": "2026-12-18" },
  "waiting": [
    { "machine": "", "tab": "herr-nilsson-<repo>", "what": "merge #44?", "unblocks": "kid-a on #5",
      "since": "2026-12-18T09:00:00Z", "pr": 44 }
  ],
  "kids": [
    { "name": "kid-a", "machine": "", "issue": 5, "title": "Dashboard", "state": "working", "pr": 43,
      "asks": "what the issue asks", "next": "what the kid does next" },
    { "name": "spec7-owner", "role": "implementation", "branch": "spec/7-x", "issue": 7, "state": "working", "pr": 48 },
    { "name": "grill-dark-mode", "role": "spec", "state": "grilling" },
    { "name": "impl-7", "kind": "subagent", "id": "a1b2c3", "branch": "feat/x", "issue": 7, "state": "working" }
  ],
  "owners": { "45": "lille-gubben" },
  "plan": [ { "item": "work not yet started", "parallel_with": ["what can run beside it"] } ]
}
```

- `version` is 1; tingfinn refuses any other. Times are RFC 3339 (`date -u +%FT%TZ`).
- `machine`: the herdr machine label, `""` on this machine.
- `waiting`: in the order herr-nilsson puts them to you, the one in front of you first (the one `--remind` pings
  about). `pr`: the PR the item holds, which it then owns. `tab` is the place to act: its label without herdr's `[N] ` prefix (`herr-nilsson-<repo>`
  for a decision asked in herr-nilsson's tab, the kid's tab, the `you: <task>` wizard tab).
- `kids`: one per live worker lille-gubben tracks; `name` is its herdr agent name (a subagent: its label), `state`
  its ledger state. `role`: `spec` for a spec session (`grill-<slug>`, the user's own, herr-nilsson's) or
  `implementation` for an implementation session (`spec<n>-owner`, with `issue` its spec and `pr` the spec PR); its
  ticket subagents are its own business and not listed. Omit `role` for an adopted kid. `kind` is `session` (default) or `subagent`, with the
  subagent's `id` to resume it; `branch` its branch. Omit `issue`, `pr`, `asks`, `next` when unknown.
- `owners`: who owns each open PR without a kid holding it (`"merge-train"`, `"lille-gubben"`, a worker), keyed by
  the PR number as a string.
- `plan`: in the order it will run.

## Develop

`go vet ./... && go test ./...` in this folder.
