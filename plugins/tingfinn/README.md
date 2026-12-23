# tingfinn

The work board of `/pb:herr-nilsson`'s organisation: one repo's open issues by priority, each with its agent
session and PR, the merge train and what waits on you, in one terminal screen beside herr-nilsson, in the pane of the same name.
Everything the organisation does goes through it: herr-nilsson starts it, writes its decisions file and reads it back
with `tingfinn snapshot`; it runs the merge train and the dispatcher, which writes its sessions file; you can also run
it by hand.

## Run

```bash
"$("${XDG_CACHE_HOME:-$HOME/.cache}/tingfinn/plugin/build.sh")" --decisions ~/.claude/herr-nilsson/<owner_repo>.decisions.json \
  --sessions ~/.claude/herr-nilsson/<owner_repo>.sessions.json
```

- `build.sh` builds the binary into `${XDG_CACHE_HOME:-~/.cache}/tingfinn/` when it is missing or older than the
  source, and prints its path. Needs Go, plus `gh` (signed in) and [herdr](https://herdr.dev) at run time.
- The plugin's SessionStart hook keeps `${XDG_CACHE_HOME:-~/.cache}/tingfinn/plugin` linked to the installed
  plugin, so that path survives plugin updates.
- `--repo owner/name` picks the repo; default is the current directory's. `--project <n>` picks the GitHub project
  Status and Priority are read from; default is the lowest-numbered open one linked to the repo. `--decisions` and `--sessions` (the board
  files, see The board files) are optional: without both the dashboard shows only the live parts; a file not written
  yet reads as empty.
- `--train <path>/merge-train.sh` makes the dashboard run the repo's merge train itself, reporting each PR to
  its owning session, else to herr-nilsson (`herr-nilsson-<repo>`); start it from the repo's checkout. The train starts with the dashboard, or, while another train holds the repo's lock,
  once that one stops. After an early exit it restarts 30 s later; after its own 12 h stop it stays stopped. Killing
  the train by hand therefore only restarts it. Three refusals in a row (exit 2, such as `gh` failing) end it. Its
  output goes to `train.log` in its state dir. Quitting the dashboard stops it. `e` runs `ready-gate.sh` from beside the same script; without
  `--train`, `e` says so and does nothing.
- `--dispatch <path>/dispatch.sh` (herr-nilsson's, beside its skill; needs `--decisions` and `--sessions`) makes the
  dashboard run the repo's dispatcher, which starts the `plan`'s work in the machine's free spec slots, restarts dead
  implementation sessions and mails herr-nilsson (`herr-nilsson-<repo>`) failed starts and agents on neither board
  file (see The board files). Start it from the repo's checkout: new tabs open there. It is supervised like the train
  (restarted 30 s after an early exit, waiting while another dispatcher for the repo runs, stopped on quit); its output
  goes to `${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/dispatch/herr-nilsson-<repo>.log`. The rules are in the
  script's header.
- `--slots <path>/slots.mts` (herr-nilsson's slot command, beside its skill): asks it for `status --json` with the
  GitHub refresh and shows it as the dashboard's first card (see What it shows); `snapshot` prints it as its second
  line, `slots: specs 2/5 · agents … · heavy 1/2 · unfinished specs 4/10`. Without the flag there is no slots card or
  line.
- `--attention <path>/attention` (pb's `bin/attention`): the Claude sessions it says wait for you, those in this repo's
  herdr workspace, show under **Waiting on you** (see What it shows). Without the flag only the decisions file's items
  and what herdr's tabs show are there.
- tingfinn sends no notifications: pb's `attention` pings for who waits on you. `--remind`, from older versions, is
  accepted and ignored.

## Issues

```bash
tingfinn=$("${XDG_CACHE_HOME:-$HOME/.cache}/tingfinn/plugin/build.sh")
"$tingfinn" issue show <ref>
"$tingfinn" issue list [--label <label>]
"$tingfinn" issue queue
"$tingfinn" issue status <ref> <status> [--forward]
"$tingfinn" issue add-missing [--since <time>]
"$tingfinn" issue priority <ref> <priority|none>
"$tingfinn" issue label <ref> --add <label> | --remove <label>
```

One command to read and change the repo's issues, for scripts and agents. Every subcommand takes
`--repo owner/name` and `--project <n>`. It prints JSON on stdout; errors go to stderr with a non-zero exit: 2 for
bad arguments, which call nothing; 3 for a write that cannot work until the repo is set up (on GitHub: no project, no
field or option for the value, or a token without the `project` scope or permission), so a script can skip it; 1 for
anything else, such as no network or a rejected or expired token, which may work later.

- `<ref>` is an issue number (`143`, no `#`) on GitHub and a key (`ABC-22`) on Track.
- Statuses, lowest to highest: `backlog`, `todo`, `in_progress`, `review`, `ready_deploy`, `done`; and `wont_do`.
  Priorities: `critical`, `high`, `medium`, `low`, or none (`""` in output). Track's issues cannot be set to none:
  `priority <ref> none` fails there.
- `add-missing` puts on the GitHub project each open issue that is not on it, or has no status there: `todo` when
  labelled ready for an agent (as `setup-project.sh` reads it), else `backlog`. It prints `{"added": ["12"]}`.
  `--since 2026-01-02T15:04:05Z` reads only the issues updated since then. On Track there is nothing to add and nothing
  is asked.
- `queue` prints `{"queue": "ABC"}`, the Track queue the issues are in; `""` on GitHub.
- `show` prints `ref`, `title`, `url`, `open`, `status`, `priority`, `labels`, `parent` (`""` for none), `blockers`
  (open ones) and `updated`. `list` prints `{"issues": [...]}`, the open issues with the same fields, newest first
  (on Track: most recently updated first).
  An open blocker in another repository is listed as `owner/repo#n` (not a `<ref>` the command takes); a parent
  there is left out.
- `status`, `priority` and `label` print `ref` and `changed`, with the `status` or `priority` set. `--forward`
  changes nothing when the issue is already as far or further, or is `done` or `wont_do`; it exits 0 with
  `"changed": false` and the status the issue has.

On GitHub, Status and Priority are single-select fields named so on a GitHub project linked to the repo: the
lowest-numbered open one, or `--project <n>`. Option names match without regard to case, spaces, underscores or
apostrophes, and `Ready to deploy` is `ready_deploy`. An open issue that is not on the project is `backlog` with no
priority, and setting either adds it first. A closed issue is `done`, or `wont_do` when closed as not planned,
whatever the project says; setting a status does not close or reopen it.

Reading a project needs the token's `read:project` scope, writing needs `project`. Without the scope or a project,
reads still work (open issues are `backlog` with no priority) and say why in a `warning` field; writing a status or
priority fails, naming `setup-project.sh` and `gh auth refresh -s project`.

### Set up the GitHub project

Run this once in a repo whose issues are on GitHub and have no project with Status and Priority yet (the board and
`tingfinn issue` then name it). It needs `gh`, `jq` and the `project` scope (`gh auth refresh -s project`), and works
on the repo of the checkout you run it in:

```bash
bash "${XDG_CACHE_HOME:-$HOME/.cache}/tingfinn/plugin/setup-project.sh"
```

It takes the lowest-numbered open project linked to the repo, or creates one and links it; adds the Status
(`Backlog`, `Todo`, `In progress`, `Review`, `Ready to deploy`, `Done`, `Won't do`) and Priority (`Critical`, `High`,
`Medium`, `Low`) fields or the options they lack, keeping your own; and adds the open issues that are not on it. An
open issue with no status gets `Todo` when labelled `ready-for-agent` (or what `docs/agents/triage-labels.md` maps
that to), else `Backlog`. Priority is yours to set. Running it again is safe and picks up new issues: a status or
priority already set stays. Without the scope it changes nothing.

### Which tracker

tingfinn reads the repo's tracker doc: the one its `AGENTS.md` or `CLAUDE.md` names (under an "Issue tracker"
heading, or called `issue-tracker`), else `docs/agents/issue-tracker.md`. A link of this form in it puts the issues
on [Track](#track), on that host and queue:

```
https://<host>/board/<QUEUE>
```

No doc or no such link means GitHub. On Track the checkout's doc decides, whatever `--repo` says, and `--project`
does nothing. The board (`tingfinn`, `tingfinn snapshot`) shows the same queue's issues; its PRs still come from
GitHub.

### Track

Track needs a personal token, valid for at most 90 days. Create it on Track's own token page, then in the repo's
checkout run:

```bash
"$tingfinn" token
```

It reads the token from a hidden prompt (never from an argument), checks it against Track and stores it for that
host alone, with mode 600, under `tingfinn/tokens/` in your config folder (`${XDG_CONFIG_HOME:-~/.config}` on
Linux). When Track does not tell when the token expires, it asks you. The token is never printed, and is sent only
to its own host, over https; redirects are not followed. A missing or rejected token gives an error naming
`tingfinn token`. The token carries your full Track rights; tingfinn changes only status, priority and labels.

The board reads the queue with each GitHub refresh, and an issue's links only when the issue has changed or they are
ten minutes old, so a link added or removed can take that long to show.

A blocker is an open issue with a `blocks` link to this one. An open issue whose status tingfinn does not know
counts as `backlog`.

### Who writes statuses

`/pb:herr-nilsson`'s dispatcher is the only automatic writer. For each session with an issue it writes `in_progress`
when the session starts, `review` while its PR is open and not a draft, and `done` once the PR merged, always with
`--forward`, so a status set further along by hand stays. It also runs `add-missing` each round.

## Snapshot

```bash
"$("${XDG_CACHE_HOME:-$HOME/.cache}/tingfinn/plugin/build.sh")" snapshot --decisions ~/.claude/herr-nilsson/<owner_repo>.decisions.json \
  --sessions ~/.claude/herr-nilsson/<owner_repo>.sessions.json
```

Loads the board once (files, herdr, GitHub, slots) and prints it as Markdown, one `##` heading per section, without
colour or scrolling, then exits. It is the same board with nothing left out for agents: the slots and `merge mode:`
lines instead of the dashboard; under each issue every session (issue, state, PR, ask and next step) and every open PR
with its states and owner; every tab under **Off board** that no issue row stands for, with or without an agent; **Upcoming** and **Plan ahead** (the
plan's steps as written), listed in full as the screen does not; and a **Merge train** section (state, queue, next to land,
last merged and pulled, PRs queued off the train). Takes `--repo`, `--project`, `--decisions`, `--sessions`, `--slots` and `--attention` like the screen.
herr-nilsson runs it whenever it needs the overview.

## What it shows

Read live: the repo's herdr tabs on every `herdr machine list` machine, the open issues and those closed in the last 30
days, every open PR with its checks, review and merge state, and the merge train's `status.json` (from
`/pb:merge-train`). From the board files: the merge mode, what waits on you and the adopted sessions (decisions file);
each session's issue and next step and who owns each PR (sessions file), the plan and the upcoming items; in
`snapshot` only, the goal and those two lists in full.

At the top, a dashboard of cards side by side, as many to a row as the pane holds (four at about 100 columns, two at
60, one when narrower):

- **Slots** (with `--slots`): used and total for spec slots, agent slots and heavy slots, and the unfinished specs
  against their limit. A number the slot command does not count yet reads `not counted`, one it cannot read
  `unreadable`; `▲ paused` and the reason when new work is paused; `✘ error` and the error when the slots cannot be read.
- **Merge mode** (with the board files): `all` green, `safe-only` yellow, `none` red, what it means and when it was set.
- **Merge train**: `● running` with its start-to-stop window as a bar, `■ stopped` or `○ never run`; how many are queued and
  the next to land, the last merged and pulled, and a yellow `⚠` for each PR with auto-merge on that the train's
  queue lacks.

Under the cards, the board:

```
▶ Waiting on you · 1
 ▶ [2] approve-palette: approve the palette

CRITICAL · 1         status       progress  session       PR
 #74 Theme           review       ●●○ 2/3   ○ idle [2]    #61 ✔
HIGH · 3
 #72 Popover         in progress  ●○○ 1/3   ● working [3] #62 ◐
   #78 Popover keys  in progress            ● working [4]
 #75 Grid            todo                                         next 1
 #76 Table           todo                                         next 2 · waits for #75
Done 4 · won't do 1 (last 30 days)

Off board
 ...

Needs triage · herr-nilsson puts these to you
 #80 Crash on open  backlog
```

- **Waiting on you**: its heading highlighted with the count while anything waits. First the decisions file's
  `waiting` items, in their order; then, with `--attention`, every other session of this repo's workspace that waits
  for you, the longest wait first, as `▶ [n] <tab> · <agent>: <what about>` over its kind and how long it has waited
  (`attention`'s rules decide who waits; tingfinn has none of its own); last, blocked tabs and wizard tabs that neither
  lists. A session in an item's tab is that item's row. herr-nilsson's session has no row of its own while the file's
  items explain its wait (its queue, or a question card it has open). `attention` is read every 15 seconds. `enter` goes to the tab. When `attention` fails the rest shows as usual and the status line
  (in `snapshot`, a line under the heading) says why.
- **The issues**, one row each, grouped **Critical**, **High**, **Medium**, **Low** and **No priority** (an empty group
  is left out) and sorted by status (ready to deploy, review, in progress, todo, backlog), then by plan order, then by
  last update. Below them the number closed as done and as won't do in the last 30 days.
- **Progress** is an issue's sub-issues: a filled dot for each done or won't do, an open one for each other, and the
  count. Every sub-issue counts, whoever has it and however long ago it closed.
- A **sub-issue** has a row only while it has a session, a waiting item or a PR that is not also its parent's (a spec
  PR closing every ticket gives none a row). The row is indented under its parent's; when the parent has no row, it
  stands in its own priority group. A `needs-triage` one is always listed, under Needs triage.
- A row ends in `next <n>`, the issue's place on the decisions file's `plan`, and `waits for …`: what its `upcoming`
  item waits for, else its open blockers.
- In a narrow pane titles are cut first, then progress shows as the count alone. A row never wraps; what still does not
  fit is cut off at the right.
- A row's **session** is the one the board files put on the issue: its agent's herdr state as a coloured mark, in
  herdr's colours (`●` working, yellow; `▲` blocked, red; `✔` done, cyan; `○` idle, green; `?` unknown, grey), and `[n]`,
  its tab. `finished` when the session is `done` or `gone`, `agent gone` when its tab runs no agent, `? no tab` when it
  has none; `+n` for more sessions.
- A row's **PR** belongs to it through its session, its closing references or its `spec/<n>-…` branch, marked with the
  most pressing state: `◌` draft, `✘` conflicts or CI failing, `✎` changes requested or open threads, `⇶` queued, `◐` CI
  running, `↓` behind main, `✔` ready, `⏸` held for verification (labelled `needs-human`: a human verifies it in a verify
  wizard before it merges, and the merge train pulls it if queued). `+n` for more PRs. With the board files loaded, a PR
  has an owner: the worker listing it, its `owners` entry, `waiting on you` (a waiting item names it), `verification`
  (labelled `needs-human`) or `merge train` (queued). A PR with none of these is **dangling**: a red `!` and `dangling`
  wherever it shows, and it comes before the row's other PRs. Nothing should dangle; herr-nilsson raises every one with
  you.
- **Off board**: what is tied to no issue shown: tabs running an agent, sessions with no tab, and open PRs, one line
  each, cut to fit, then the `plan` and `upcoming` items whose issue has no row. A tab whose session is `done` or `gone` reads `finished, close the tab`; one named for a session but
  running no agent reads `agent gone`.
- **Needs triage · herr-nilsson puts these to you** (herr-nilsson's input): the `needs-triage` issues, listed only here.
  Issues that are not ready for an agent are herr-nilsson's to take you through; `ready-for-agent` ones go on the `plan`.

**On Track** (see [Which tracker](#which-tracker)) it is the same board, filled from the queue:

- Rows are your own issues and unassigned ones. Someone else's has a row only while a session, an open PR or a
  waiting item of this repo is on it, and every `needs-triage` issue of the queue is listed.
- Progress counts every sub-issue, whoever has it; those closed and not updated for 90 days are not found.
- **Done** and **won't do** count your own and unassigned closed issues last updated in the last 30 days (Track's
  list does not say when an issue was closed).
- A PR belongs to an issue by its session, else by a key of the queue (`ABC-22`, any case) in its branch name or
  title.
- `enter` on a row without a session opens the issue's page on Track.
- From 14 days before your token expires, a yellow line says when and names `tingfinn token`. An expired, rejected
  or missing token is a red line naming it; a token saved then is used at the next refresh.
- While Track cannot be reached, the last board read stays under a red line with the error, and the rest of the
  screen keeps updating.

Without a GitHub project or the `read:project` scope every issue is under **No priority**, with no status, and one yellow
line says why and names `setup-project.sh`. While GitHub cannot be reached, the last board read stays under a red line
with the error.

The file is re-read on change; herdr and GitHub refresh on a timer, `r` now.

## Keys

| Key | Does |
|---|---|
| `j` `k` / arrows, `ctrl+d` `ctrl+u`, `g` `G` | Move |
| `enter` / `l` | Open the row's place: its session's herdr tab, else its issue (on a row without one, its PR) in the browser (a Track issue with `xdg-open`, `open` on macOS) |
| `e` | Enqueue the PR: runs `/pb:merge-train`'s `ready-gate.sh --yes <N>` (beside `--train`'s script), your yes overriding the merge mode, and shows its outcome line (`queued`, `not-ready` with what is missing, `verify`) |
| `x` | Dequeue the PR: turns auto-merge off (`gh pr merge <N> --disable-auto`), then sends `user: pulled #N off the train (auto-merge off); it is back with you` to the PR's owner |
| `a` | Answer the waiting item: sends `user answers ▶ <tab>: <what>` and your answer to herr-nilsson |
| `M` | Message herr-nilsson about the selected row: sends `user about <what it is> (<the row as shown>)`, then your message. It names the waiting item, PR, issue, kid or tab, so you need not retype which task you mean; with no row selected, your message goes as typed |
| `t` | Set the merge mode: writes `merge_mode` (the mode, set today) into the decisions file, then sends `user: merge mode <mode> (set in the decisions file)` to herr-nilsson |
| `r`, `?`, `q` | Refresh, help, quit; with `--train`, quitting stops the train, asking first while PRs are queued; `ctrl+c` quits without asking |

No key goes through a model to act. `M`, `a` and `t`'s note go to `herr-nilsson-<repo>` (lowercased, every character outside `[a-z0-9_-]` as `-`), your PA. `x`'s
note goes to the PR's owner, found in the merge train's order: the sessions file's session with that `pr`, then
`owners`, then an adopted session with that `pr` (into its `inbox` when it has claimed one, else prompting its `name`), else herr-nilsson. `e` sends
nothing itself; the gate mails what it mails. Both on this machine: into the receiver's inbox when it has claimed one (`mail.sh claim`, in `${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/mail/`), so nothing is typed into the input field you may be writing in, else through `herdr agent prompt`.

## The board files

The board's curated layer is two files beside herr-nilsson's ledger, each with one main writer: the sessions file has
only the dispatcher; the decisions file has herr-nilsson and, for `merge_mode` alone, tingfinn's `t`. Both rewrite it
whole, so herr-nilsson re-reads it from disk and keeps its `merge_mode` each time it rewrites it, or a mode set with `t`
since its last read would be lost. tingfinn reads both and shows them as one board. Both are `~/.claude/herr-nilsson/<owner_repo>.<kind>.json`
(`<owner_repo>` is `owner/repo` with `/` as `_`), rewritten whole by their writer (temp file, then `mv`). A file that
does not exist yet reads as empty.

**The decisions file** (`<owner_repo>.decisions.json`): herr-nilsson writes it; the one exception is tingfinn's `t`,
which rewrites only its `merge_mode` and `updated_at` (keeping every other field as it reads them then) and tells
herr-nilsson.

```json
{
  "version": 1,
  "repo": "owner/name",
  "updated_at": "2026-12-18T10:00:00Z",
  "goal": "the run's end goal",
  "merge_mode": { "mode": "safe-only", "set_at": "2026-12-18" },
  "waiting": [
    { "machine": "", "tab": "herr-nilsson-name", "what": "approve the schema", "unblocks": "spec7-owner on #7",
      "since": "2026-12-18T09:00:00Z", "pr": 43, "mail": "spec7-owner 2026-12-18 schema question" }
  ],
  "upcoming": [ { "what": "wizard: stripe keys", "waits_for": "spec7-owner PR #44 merged", "issue": 9 } ],
  "plan": [ { "item": "work not yet started (#12)", "short": "tab words", "parallel_with": ["what can run beside it"], "issue": 12 } ],
  "adopted": [
    { "name": "kid-a", "machine": "", "issue": 5, "title": "Dashboard", "state": "working", "pr": 43,
      "tab": "kid-a", "inbox": "kid-a", "asks": "what the issue asks", "next": "what the kid does next" }
  ]
}
```

**The sessions file** (`<owner_repo>.sessions.json`): the dispatcher, and only the dispatcher, writes it.

```json
{
  "version": 1,
  "repo": "owner/name",
  "updated_at": "2026-12-18T10:00:00Z",
  "kids": [
    { "name": "spec7-owner", "role": "implementation", "issue": 7, "branch": "spec/7-snapshot", "pr": 44,
      "tab": "spec7-owner", "inbox": "spec7-owner", "title": "Snapshot", "state": "working" },
    { "name": "grill-search", "role": "spec", "title": "Search", "state": "grilling" }
  ],
  "owners": { "45": "spec7-owner" }
}
```

- `version` is 1 in each; tingfinn refuses any other. Times are RFC 3339 (`date -u +%FT%TZ`).
- `issue`, on a session and optionally on a `waiting`, `upcoming` or `plan` item: a GitHub number (`12`) or a Track
  key (`"ABC-22"`). Without it, an item's issue is the last `(#<n>)` or `(<KEY>)` in its `plan` `item`, `upcoming`
  `what` or `waiting` `what`.
- `machine`: the herdr machine label, `""` on this machine.
- `goal`: the run's end goal, shown as `snapshot`'s `goal:` line.
- `waiting`: in priority order, top first: herr-nilsson puts the top one to you, one at a time. `pr`: the PR the item holds, if any (it then owns that PR). `tab` is the place to act (a row whose tab is not live reads `(no live tab)`): its label without herdr's `[N] ` prefix, or the name of an agent running in it, which still finds the tab after the harness renames it after the session title (`herr-nilsson-<repo>`
  for a decision asked in herr-nilsson's tab, the kid's tab, the `you: <task>` wizard tab). `since` shows as the row's age
  (`waited …`) and the optional `mail` (sender, date, subject of the mail that raised the item) as `from mail: …`, so a stale row stands out.
- `upcoming`: what will wait on you but cannot be acted on yet (session not built, wizard gated on other work), shown on its issue's row or under Off board, and in `snapshot`'s **Upcoming** section; `waits_for` is what it needs first. It moves to `waiting` when ready.
- `plan`: specs or standalone tickets in the order they will run, each `item` in plain language for the user with its
  references (issues, tickets) in parentheses at the end. The dispatcher starts an item by its
  `issue` field, else the last `(#<n>)` or `(<KEY>)` in it (a key of the repo's own queue), the spec or ticket, once no
  session in the sessions file has that `issue`, no `spec/<n>-…` (on Track `spec/<KEY>-…`) PR has merged and no open
  issue blocks it; an item with no such reference is never started. `short`, optional, labels the session's
  tab `<ref> <short>`, else the reference and the first three words of the title. An item stays on `plan` until herr-nilsson drops it.
- `kids` (sessions file) and `adopted` (decisions file) list the live sessions, in one shape; the board shows the
  sessions file's first, then the adopted ones (`adopted` in `snapshot`). `name` is its herdr agent name, `tab` its
  work tab's label, `inbox` its `mail.sh` inbox name, `state` where it stands. An implementation session the
  dispatcher started for a spec has `role: "implementation"`, `issue` the spec's number, `branch` the spec branch
  and `pr` the spec PR. Its ticket subagents are its own business and not on the board. A spec session started for a
  grilling (`grill-<slug>`) has `role: "spec"`, shown as `spec session` in `snapshot` and `spec:` before its title on
  the screen. An adopted session has no `role`. Omit `issue`, `pr`, `asks`, `next`, `role`, `branch`, `tab`,
  `inbox` when unknown. The dispatcher adds an implementation session when it starts one (`tab` the tab's label, `inbox`
  its name, `state` `working`), fills in its `branch` and `pr` from the spec branch's PR, and drops it once its agent is gone
  and the PR merged or closed, or with no spec PR its issue is off `plan` (else it closes the old `tab` and restarts
  it); it lists a live `grill-<slug>` agent in the repo's workspace as a spec session.
- `owners`: whom the merge train tells about a PR (a session's name, `"herr-nilsson"`), by PR number: each session's
  own, kept after the session is dropped, and any open PR no session lists. Optional.

## Develop

`go vet ./... && go test ./...` in this folder.
