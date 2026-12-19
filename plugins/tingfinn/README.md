# tingfinn

`/pb:herr-nilsson`'s dashboard: one repo's agent sessions, open PRs, merge train and what waits on you, in one
terminal screen beside herr-nilsson: the bottom-right pane of herr-nilsson's tab, under its worker
lille-gubben. herr-nilsson starts it; you can also run it by hand.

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
- `--train <path>/merge-train.sh` runs the repo's merge train as the dashboard's child, reporting to herr-nilsson. Run
  it from the repo's checkout. The train starts with the dashboard, unless another train holds the repo's lock (then
  the dashboard takes over when that one stops). It restarts 30 s after an early exit, but not after its own 12 h
  stop, so a train killed by hand comes back; it gives up after 3 refusals in a row (exit 2, such as `gh` failing).
  It logs to `train.log` in its state dir. Quitting the dashboard stops it.

## What it shows

Read live: the repo's herdr tabs on every `herdr machine list` machine, every open PR with its checks, review and
merge state, the merge train's `status.json` (from `/pb:merge-train`) and the `needs-triage` issues. From the
nilsson JSON: the merge mode, what waits on you, each kid's issue and next step, and the plan.

Under the merge mode line, sections: **Waiting on you**, **Tabs**, **Open PRs**, **Plan ahead**, **Merge train**,
**Needs triage**.

- **Tabs**: each tab with its agent's herdr state as a coloured mark, in herdr's colours: `●` working (yellow),
  `▲` blocked (red), `✔` done (cyan), `○` idle (green), `?` unknown (grey). A kid's line adds its issue, state and
  PR, with its ask and next step below.
- **Open PRs**: one line each, cut to fit, `#n title (author) · states`, led by a coloured mark for the most pressing
  state: `◌` draft, `✘` conflicts or CI failing, `✎` changes requested or open threads, `⇶` queued, `◐` CI
  running, `↓` behind main, `✔` ready.

The file is re-read on change; herdr and GitHub refresh on a timer, `r` now.

## Keys

| Key | Does |
|---|---|
| `j` `k` / arrows, `ctrl+d` `ctrl+u`, `g` `G` | Move |
| `enter` / `l` | Open the row's place: its herdr tab, else its PR or issue in the browser |
| `e` | Enqueue the PR on the merge train: sends `user: enqueue #N` to herr-nilsson |
| `x` | Dequeue the PR: turns auto-merge off, then sends `user: dequeued #N` |
| `a` | Answer the waiting item: sends `user answers ▶ <tab>: <what>` and your answer |
| `m` | Message the selected kid |
| `M` | Message lille-gubben, herr-nilsson's worker, about the selected row: sends `user about <what it is> (<the row as shown>)`, then your message. It names the waiting item, PR, issue, kid or tab, so you need not retype which task you mean; with no row selected, your message goes as typed. lille-gubben does the task and tells herr-nilsson |
| `N` | The same, to herr-nilsson: for a call or a decision rather than a task |
| `t` | Set the merge mode: sends `user: merge mode <mode>` |
| `r`, `?`, `q` | Refresh, help, quit; with `--train`, quitting stops the train, asking first while PRs are queued (`ctrl+c` quits without asking) |

Messages to herr-nilsson go to `herr-nilsson-<repo>` (lowercased) on this machine: into its inbox
(`${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/mail/<name>/`, the one pb's `herr-nilsson/mail.sh` claims) when it has
one, so nothing is typed into its input field, else through `herdr agent prompt`. Messages to a kid go through
`herdr agent prompt`.

## The nilsson JSON

herr-nilsson writes `~/.claude/herr-nilsson/<owner_repo>.nilsson.json` (`<owner_repo>` is `owner/repo` with `/` as `_`),
rewritten whole (temp file, then `mv`).

```json
{
  "version": 1,
  "repo": "owner/name",
  "updated_at": "2026-12-18T10:00:00Z",
  "merge_mode": { "mode": "safe-only", "set_at": "2026-12-18" },
  "waiting": [
    { "machine": "", "tab": "kid-a", "what": "approve the schema", "unblocks": "kid-a on #5", "since": "2026-12-18T09:00:00Z" }
  ],
  "kids": [
    { "name": "kid-a", "machine": "", "issue": 5, "title": "Dashboard", "state": "working", "pr": 43,
      "asks": "what the issue asks", "next": "what the kid does next" }
  ],
  "plan": [ { "item": "work not yet started", "parallel_with": ["what can run beside it"] } ]
}
```

- `version` is 1; tingfinn refuses any other. Times are RFC 3339 (`date -u +%FT%TZ`).
- `machine`: the herdr machine label, `""` on this machine.
- `waiting`: oldest first. `tab` is the place to act: its label without herdr's `[N] ` prefix (`herr-nilsson-<repo>`
  for a decision asked in herr-nilsson's tab, the kid's tab, the `you: <task>` wizard tab).
- `kids`: one per live kid; `name` is its herdr agent name, `state` its ledger state. Omit `issue`, `pr`, `asks`,
  `next` when unknown.
- `plan`: in the order it will run.

## Develop

`go vet ./... && go test ./...` in this folder.
