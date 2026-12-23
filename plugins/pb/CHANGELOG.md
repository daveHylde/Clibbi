# Changelog

## 0.42.0 - 2026-12-23

- A spec holds its spec slot only while its session or a subagent works, and for 2 minutes after. New hooks
  (`herr-nilsson/slot-hook.sh`) record that; a failing slot command leaves the session working.
- A spec that starts a subagent with no slot free waits (the call is held, then refused with the reason, to be made
  again) and goes before a new plan item.
- `unfinishedSpecs` limits the specs begun and not finished (a `spec/<n>-` branch whose PR is not merged or closed). At
  the limit only a spec that blocks a started one starts. When they cannot be counted (`gh`), no new spec starts.
- Which spec a session works for is `PB_SPEC`, set by the dispatcher and `spec-owner` on their tabs, else its herdr name.
- `slots.mts`: new `report` and `gate`, `claim spec --started`, and `status` gives the unfinished specs used.
- `slots.mts line turn|leave`: the line `heavy` asks. Heavy jobs of your own sessions and herr-nilsson's go first, then
  specs in plan order, then the rest by age; a job that has waited 10 minutes goes first, and when the order cannot be
  told it is first come, first served. A waiting or running heavy job counts as its spec working.
- `status --json`: a count that cannot be read is `null`, and `paused` gives why new work is paused.
- At the unfinished limit a Track spec that blocks a started one now starts.
- `capacity.sh` is removed: tingfinn (1.4.0) shows the slots, with `--slots`.
- Agent slots: every working session and subagent takes one of the machine file's `agent` slots, counted with Pi's
  agents, and waits in line when none is free. A turn you typed and a herr-nilsson's main session never wait. A session
  waiting for its subagents lends its slot to the first of them. A prompt is never refused: one still waiting at the
  time limit goes on and waits at its next tool call. New hooks on `PostToolBatch`, `TeammateIdle`,
  `PostToolUseFailure` and `PermissionDenied`; `slot-hook.sh` now runs before every tool call. `PB_AGENT_SLOTS=off`
  (for instance in `env` in Claude Code's `settings.json`) turns agent slots off.
- `status` gives the agent slots used.
- In herdr a waiting agent's pane says what it waits for and how many are ahead.
- wizard: a running step is no longer reported as cut off when `COLUMNS` is set to a narrow width.

## 0.41.0 - 2026-12-23

- `spec-owner`: a ticket agent runs its final check in the foreground, or ends its turn only with a job that wakes it;
  in `subagents` mode the owner looks at a quiet one every 20 minutes (#171).
- `spec-owner`: an owner started for herr-nilsson ends a turn only when something will wake it, and starts review
  fixes in the turn the findings arrive (#172).
- `spec-owner`: each ticket agent has its own scratch folder, deleted once its ticket has landed (#173).

## 0.40.0 - 2026-12-23

- wizard: `wizard/wizard.sh` opens a wizard in its own herdr tab (a Sonnet session, the plan view and a shell) from a
  brief and a plan. Its hook records the user's approval of the plan in the question dialog, tied to the plan's exact
  content, and the script refuses every step without it.
- wizard: command steps run in the shell pane, one at a time in the plan's order, while the session waits in the
  background. A step is ticked only when its command and its verify pass; a failure stops the run.
- wizard: the session that asks for a wizard names its mail inbox, and hears once how it ended (`wizard.sh finish
  <outcome>`, or abort) or that its tab closed; mail to the wizard is held while a step runs (`mail.sh claim <name>
  <hold file>`).
- wizard: `wizard.sh list` shows each wizard's progress and state, `resume <slug>` opens a stopped one again and first
  re-runs the last done step's verify, and `wait <step id>` waits again for a step whose wait was lost.
- wizard: every skill uses this wizard and the template script is gone: the `wizard` skill (numbered steps outside
  herdr), `spec-owner`'s verify wizard (`verdict: approve` or `verdict: reject: <notes>`) and user steps, `herr-nilsson`.

## 0.39.0 - 2026-12-23

- `herr-nilsson` starts and reads tingfinn with `--attention`, so the board's Waiting on you shows every session of
  the repo that waits for the user. Needs tingfinn 1.3.0.

## 0.38.0 - 2026-12-23

- `code-review` and `shippediduda` say that a large follow-up is reviewed again (done-gate's `rereviewLines`).
- A plan item may have `short`, which herr-nilsson now writes: the session's tab is labelled `<ref> <short>`, else
  the ref and the first three words of the title.
- The dispatcher's kickoff tells the session to read the standing orders first, and again before it queues a merge.
- A tab created without a pane is closed when the start fails.
- `catch` launches `agents:Explore`, not the built-in `Explore` (#81).
- CI verdict (`ci-green.sh`, the ready gate, the merge train): skipped and neutral pass, but at least one success is
  required; a pending run is never green, and gh's usage hint shows only when the call fails.
- `ci-watch.sh` reports for the PR's current head: it names it in `ci-<owner_repo>-<pr>.head`, starts over when the head moves,
  is green only when every check and run has finished, and the newest watch of a PR owns the result.
  `--wait` exits 3 with the reason when the result cannot be used.
- The ready gate queues the merge with `--match-head-commit`: a head that moved while it judged queues nothing.
  CI, the change id and the merge all concern that one head.
- CI green also counts the checks that are not Actions runs (commit statuses, third-party apps) on that head.
- A push to a queued, approved PR no longer merges on the old approval: the train recomputes the change id, and on a
  differing or unreadable change takes the PR out (differing: `needs-human` back). Merging `main` alone does nothing.
- A `needs-human` label you put back yourself ends the stored approval; one the gate or train put back still comes off
  when the PR is the approved change again.
- `ci-watch.sh` result, pid and lock files are named per repo and PR; `--wait` exits 3 at once on a result for an
  older head when no watch is alive.
- The push guard reads shell words, not regex: it also catches `if`/`while`/`timeout`/`env` prefixes, mutations held
  in a variable and a second call after another `cd`, and no longer blocks on a `grep` on the next line.
- `spec-owner` says what to do with a `held` PR.
- Path holds: a `- hold: <path globs> <reason>` line in herr-nilsson's standing orders makes the ready gate exit 5
  with `held #N` for a PR touching those paths (every PR without a path, or when its files cannot all be listed).
  `--yes` lifts it.
- Approval per change: the ready gate's `verify` line gives the PR's 12-hex change id, and `--approved <id>` keeps the
  user's approval in the merge train's state directory, so later runs need no flag. It passes `needs-human` and the
  merge mode, not a hold. A changed diff, or a wrong id, puts `needs-human` back; merging `main` alone does not.
  The verify round approves with `--approved`, no longer `--yes`.
- The merge train always knows whom to tell: the dispatcher records each session's PR in the sessions file's
  `owners`, which the train reads first; a PR with no recorded owner goes to its spec branch's claimed owner inbox; and a PR the ready gate queued is reported once even when it merges before the train's
  next poll.
- `/pb:shippediduda cleanup [#PR]` removes a merged PR's worktree, branch and the dev servers the session started, and
  keeps anything unmerged, uncommitted or not its own, with the reason. `auto` no longer removes the worktree.
- The ship skill's failure handling moved to `FAILURES.md`, read only when a step fails.
- A `gh api` call that replies to a review comment or resolves a review thread is blocked while its branch (that of
  the last `cd` before it, else the working directory) was never pushed or is ahead of its push target. Push first,
  then reply. Reading comments is not touched.

## 0.37.0 - 2026-12-23

- A grilling (`grill-me`, `grill-with-docs`) ends by itself: `spec-n-ticket` for a change to a repo with an issue
  tracker, else a question card about what comes next.
- `spec-n-ticket` shows one closing card (decisions, tickets with blockers, human verification; publish, change or
  publish nothing) and on the go publishes without another stop. `to-spec` and `to-tickets` ask their own questions
  only when typed on their own.
- The model can call `spec-n-ticket`, `to-spec` and `to-tickets`, on an explicit request or at the end of a grilling.
  `catch` runs `spec-n-ticket` per theme, and herr-nilsson's grilling kickoff no longer names it.
- `attention` lists the Claude sessions in herdr that wait for the user, since when and for what (`--json` too), and
  `attention declare user|other <line>` says what a session waits for until its next turn. New hooks record each
  pane's turns, open questions and permission dialogs.
- A herdr popup, without sound, when a session has waited a minute, and every 30 minutes until the wait ends; none
  about the focused pane. One watcher per herdr server, started by the hooks and ending with the last Claude session,
  sends one popup for everything due. A session without a name is called by its workspace and tab.
- Code declares waits: a `waiting:` mail to herr-nilsson declares the user, `decide:` and `stuck:` declare
  herr-nilsson, `merge-train.sh enqueue` and the ready gate's `queued` declare the train. `spec-owner`, `spec-branch`,
  `merge-train` and `shippediduda` say to declare before ending a turn that waits for something else.
- herr-nilsson's own session waits for the user only while its decisions file has an item in `waiting`.
- One source of pings: herr-nilsson no longer pings about its queue (an `incident:` still does) and can list who waits.

## 0.36.0 - 2026-12-23

- herr-nilsson: the dispatcher starts, follows and restarts Track issues as it does GitHub ones. A plan item's issue is
  its `issue` field, else its last `(#<n>)` or `(<KEY>)` of the repo's queue (before, its first `#<n>`); a Track
  session is `spec<key>-owner` on `spec/<KEY>-…`. The kickoff names the issue's URL. An item with open blockers is
  skipped. It reads issues through the `tingfinn` plugin (`herr-nilsson/tingfinn.sh`), so without it nothing starts.
- herr-nilsson: `takeover.sh` adopts `spec<key>-owner` sessions, and they hold spec
  slots as GitHub ones do.
- herr-nilsson: the dispatcher keeps each session's issue status current, forward only: `in_progress` when it starts,
  `review` while its PR is open and not a draft, `done` once merged, before the session is dropped. It puts open issues
  missing from the GitHub project on it. Without a project, an option of its fields or the scope a write is skipped,
  logged once and retried, so adding the missing option is enough. A blocked item is logged once until its blockers
  change.
- merge-train: the ready gate also holds a PR for `needs-human` on a Track issue, found by its `spec/<KEY>-…` branch or
  a key of the repo's queue in its branch or title; an unreadable issue or queue queues nothing. A branch or title with
  anything shaped like a key (`utf-8`) now needs the `tingfinn` plugin, on GitHub too.
- merge-train: with no recorded owner or target, reports go to the claimed inbox of the branch's spec owner
  (`spec/ABC-22-…`: `specabc-22-owner`; `spec/42-…`: `spec42-owner`).
- herr-nilsson and the spec skills take an issue as `<ref>`, `#<n>` or a Track key: plan items are `<title> (<ref>)`,
  the spec report is `spec <ref> ready <url>`, and labels and priority go through `tingfinn issue`. Priorities are
  Critical, High, Medium and Low (Urgent is gone). herr-nilsson sets no status, triages from `issue list`, describes
  the new board and says what the user runs for a token or a missing GitHub project. On Track the spec's session closes
  the tickets after the merge. `setup-matt-pocock-skills` has a Track tracker doc.

## 0.35.0 - 2026-12-23

- The dispatcher fills every free spec slot each round, not one start a round, and only slots and the pause line hold
  it. The session ceiling, the heavy line and waits, the CPU, memory and usage checks and their `CAPACITY_*` settings are
  gone.
- New `herr-nilsson/slots.mts`: the slot command (`status`, `claim spec`, `release spec`, `pause`). A machine's numbers
  are in `~/.config/slots/<hostname>.json` (`{"spec": 10, "agent": 24, "heavy": 2, "unfinishedSpecs": 20}`; without it
  5, 12, 2, 10). It needs Node 22.6 or newer and `flock`.
- `herr-nilsson/capacity.sh` only prints the slots line for tingfinn's board; `--ticket` is gone.
- `spec-owner`: a session starts every ticket whose blockers are done, side by side.

## 0.34.1 - 2026-12-23

- herr-nilsson, merge-train: a repo name with a dot (or any character outside `[a-z0-9_-]`) gets `-` there in
  `herr-nilsson-<repo>`, so the train's, the ready gate's and the dispatcher's mail arrives. `herr-nilsson/name.sh`
  prints the name. The train also sends a dotted `--notify`, or a saved dotted receiver, to that name.

## 0.34.0 - 2026-12-22

- `spin-up-local`: when the user works over SSH, it asks to open a tunnel from their machine, a herdr tab there
  running `ssh -N -L` per port, so `localhost` URLs open in their browser; `stop-local` closes that tab.

## 0.33.1 - 2026-12-22

- herr-nilsson: `capacity.sh` reads the `heavy` slots in `/run/heavy`, shared by every user in group `heavy`, when
  that directory exists; else in the per-user runtime dir as before. A directory it cannot enter is left out of the line.

## 0.33.0 - 2026-12-21

- lille-gubben is gone: herr-nilsson is the only orchestrator. Sessions report straight to it; code runs the
  operations. `herr-nilsson/takeover.sh` moves a live lille-gubben run onto the new board files once.
- `herr-nilsson/dispatch.sh` (run by tingfinn `--dispatch`) starts the plan's work as `spec<n>-owner` Claude sessions
  while `capacity.sh` (moved here; `--ticket` for one ticket agent at a time, a five-hour usage reserve) says go,
  restarts dead ones and reports unknown agents.
- `merge-train/ready-gate.sh [--yes] <pr>` applies the merge mode to a ready PR without a model: queued, not-ready,
  decide (mails herr-nilsson) or verify (needs-human). `ci-green.sh` judges the head's CI runs and re-runs cancelled ones.
- The merge train reports each PR to the session that owns it on the board (sessions `kids`, `owners`, decisions
  `adopted`), else its enqueue target, else `--notify`, else `herr-nilsson-<repo>`.
- `herr-nilsson/ci-watch.sh` waits for a PR's checks in one background job and mails `ci-<pane>` the result;
  `/shippediduda` and `spec-branch` use it.
- `mail.sh claim` takes any agent name that is a plain folder name; `send` never types into an open selection dialog
  (exits 3, `agent_blocked`).
- An implementation session started for herr-nilsson owns its PR through merge, verify round, wizards and `done:`,
  and keeps its kickoff line verbatim. A ready spec goes to the board's `plan`; Priority stays unset; triage sets the
  category as the issue type.

## 0.32.0 - 2026-12-19

- lille-gubben mails herr-nilsson only what needs it or you: `decide:`, `waiting:` steps for you, one `done:`
  summary per finished spec or goal (everything routine that happened for it), incidents and risks, `idle` when
  nothing waits on you, and answers to asks. Routine merges, starts, cleanups, installs and relays stay on the board.
- herr-nilsson tells you only what has CEO value; when nothing waits on you it offers triage items (needs-triage,
  ready-for-human, stale ready-for-agent) in one question card.

## 0.31.1 - 2026-12-19

- The verify wizard and its result file live in `~/.claude/herr-nilsson/<owner_repo>.wizards/`, next to the board's
  other wizards, not in `/tmp`: a reboot no longer loses a wizard you have not run yet.

## 0.31.0 - 2026-12-19

- Verification before a spec merges: a spec PR whose spec or PR is labelled `needs-human` (any merge mode), or any
  spec PR in manual mode (`none`, or one `safe-only` asks about), waits for you. The implementation session writes a
  verify wizard from the acceptance criteria and the diff (what changed, where to look, what to see, visual checks
  first, then approve or reject); lille-gubben spins the PR head up locally (`spin-up-local`, capacity-aware), opens
  it in tab `verify #<n> <slug>` with the env's URLs, and herr-nilsson puts it in your queue. Approve → the
  `needs-human` label comes off the issue and PR, the PR goes on the train, the env stops; reject → your reason goes
  back to the implementation session as fix work, then a fresh round.
- New flag label `needs-human` ("agents implement; a human verifies before merge", not `ready-for-human`): in the
  triage-labels mapping; spec sessions ask whether a spec needs it (`spec-n-ticket` step 3).
- `merge-train`: a queued PR labelled `needs-human` is pulled (`it is labelled needs-human: a human verifies it
  first`), so it never lands unverified.

## 0.30.0 - 2026-12-19

- No fixed concurrency caps: lille-gubben's "at most 2 implementation sessions" and spec-owner's "at most 2 ticket
  agents" are gone. New `lille-gubben/capacity.sh` prints the machine's headroom in one line (heavy slots and line,
  recent heavy waits, CPU pressure, free memory, agents.slice) and a verdict, exit 0 `go` / 1 `hold`; thresholds
  `CAPACITY_PSI_MAX`, `CAPACITY_MEM_MIN_GB`, `CAPACITY_WAIT_MAX_S`. lille-gubben starts the next approved spec or
  standalone ticket while it says `go` and queues the rest on the board's plan with the reason; implementation
  sessions start each ticket subagent the same way.
- lille-gubben keeps nothing stuck, stale or idle: its inbox wait (`mail.sh wait <name> 300`, new optional timeout)
  wakes it every 5 minutes for a Drive pass that nudges idle or silent sessions, restarts dead ones, answers what
  blocks them, starts ready approved work and cleans up finished work. herr-nilsson starts tingfinn with
  `--capacity`.
- `/implement` is internal to `/implement-spec`: only an implementation session starts it, handing one ticket to its
  ticket subagent. Everything lille-gubben implements goes through `/implement-spec`; a lone ticket is a one-ticket
  spec. Spec sessions always start on `/pb:grill-with-docs`.

## 0.29.0 - 2026-12-19

- Messages follow an org chart: you ↔ herr-nilsson ↔ lille-gubben ↔ implementation sessions ↔ their ticket
  subagents, plus you ↔ your spec sessions, which report to herr-nilsson. You may still talk to lille-gubben in its
  pane (it tells herr-nilsson in one line). Nobody skips a level; only herr-nilsson notifies you.
- `herr-nilsson` starts a **spec session** of your own per topic (tab `grill <slug>`, agent `grill-<slug>`, on
  `/pb:grill-with-docs` then `/pb:spec-n-ticket`), never grills or writes specs itself, forwards its `spec #<n>
  ready` to lille-gubben and closes the tab when you are done. It owns every open issue not ready for an agent and
  takes you through them one at a time until what you want done is ready-for-agent (label names from
  `docs/agents/triage-labels.md`).
- `lille-gubben` implements specs: it owns ready-for-agent issues, asks (through herr-nilsson) before starting a spec,
  picks up a standalone ready-for-agent ticket without asking, and hands each to an implementation session
  (`spec<n>-owner`, tab `spec #<n> <slug>`, `/implement-spec <n> subagents`; at most 2 at once). It no longer runs
  implementer subagents itself.
- `spec-owner`: a session started by lille-gubben runs in subagents mode without the ask card, never addresses you,
  reports `ready #<pr>`, `stuck: …` and `decide: …` to lille-gubben by mail, and escalates its tickets' questions one
  level up. `spec-n-ticket` notes that a spec session reports its spec as its kickoff says.

## 0.28.0 - 2026-12-19

- New `/pb:lille-gubben`, head of operations for one repo: herr-nilsson starts it in the pane beside it. It does the
  intake ("is anyone on it?"), dispatches every task (a background subagent in its own worktree for a ticket, at most 3
  at once, or a session in a tab of its own for work that must outlive it or runs long), roll-calls and answers the
  workers, runs the merge train (`--notify lille-gubben-<repo>`; queued PRs move over on start), cleans up, and is the
  only writer of the ledger and the board JSON, recording every subagent's ID, branch and PR at spawn. It never asks,
  pings or notifies you: it escalates to herr-nilsson (`decide: …` with its recommendation) and mails it new waiting
  items. Each Drive pass starts from `tingfinn snapshot` and makes sure nothing dangles: every open PR, worktree and
  tab has an owner. On start it takes over a run from the ledger, reconciling it with live agents, PRs, worktrees and
  the train.
- `herr-nilsson` is your PA and the one agent you talk to: it passes your asks to lille-gubben verbatim, answers its
  escalations, and takes you through what waits on you one item at a time, with its recommendation, pinging you only
  when the queue goes from empty to non-empty. Roll call, the merge train, Drive, ticket tabs, wizards and Cleanup moved
  to lille-gubben.
- After a compaction, a session holding a `herr-nilsson-*` or `lille-gubben-*` inbox is told to re-read its skill and
  the ledger (`mail.sh role-reminder`, a `SessionStart` hook on `compact`).

## 0.27.0 - 2026-12-19

- `herr-nilsson`: its tab is three panes: herr-nilsson on the left, the pane you talk to; on the right, half and half,
  **lille-gubben** above **tingfinn** (the dashboard pane, until now labelled `dashboard`). lille-gubben
  (`lille-gubben-<repo>`) is herr-nilsson's standing worker and the default session for delegated one-off work
  (triage, research, investigation, grilling, issues): you can talk to it in its pane, it writes no code, takes mail
  through its own inbox (`mail.sh claim lille-gubben-<repo>`) and reports to herr-nilsson by mail. It is no kid: no
  roll call. Code, long or parallel work still get a tab of their own. An old `dashboard` pane is replaced on start.
- `herr-nilsson`: its dashboard program is `tingfinn` (was `nilsson-dash`): it builds
  `${XDG_CACHE_HOME:-~/.cache}/tingfinn/plugin/build.sh` and points to `tingfinn@clibbi` when that is missing. A pane
  still running `nilsson-dash` is quit and restarted as tingfinn.
- `herr-nilsson`: tingfinn's `M` gives lille-gubben a task about the selected row straight from you; lille-gubben does
  it and reports to herr-nilsson. `N` sends the row to herr-nilsson.

## 0.26.0 - 2026-12-19

- `herr-nilsson` does no work itself: code, triage, investigation, grilling, issue and PR writing and any lookup past
  the ledger, issues, PR state and docs run in another session (the kid whose goal it serves, or one it starts in a tab
  of its own; anything with a human in the loop is a session the user talks to in its tab; a subagent only
  for a bounded, read-only fact it needs for a call, in the background). It keeps the overview, answers and unblocks kids, and decides everything short of an
  executive decision, which goes to the user with its recommendation.

## 0.25.0 - 2026-12-19

- `herr-nilsson`: takes `user about <what> (<row>)` from the dashboard's `M` as a message about that row.
- `hr-nilson` is now `herr-nilsson` (`/pb:herr-nilsson`, agent `herr-nilsson-<repo>`, ledger
  `~/.claude/herr-nilsson/`). On start it moves the old ledger, dashboard JSON and wizards over, re-points PRs queued
  under `hr-nilson-<repo>` or `daddy-<repo>`, and refuses while an agent under any of those names runs. Its dashboard
  plugin is now `nilsson-dash@clibbi`.
- `herr-nilsson` has an inbox (`skills/herr-nilsson/mail.sh`): kids, the merge train, wizards and the dashboard send
  to it with `mail.sh send` instead of `herdr agent prompt`, which typed into its pane and got mixed into whatever the
  user was writing there. herr-nilsson reads mail through a background `mail.sh wait`, and a new pb Stop hook hands it
  mail that lands mid-turn. `merge-train.sh` reports into a claimed inbox, else through herdr as before.
- `herr-nilsson`: cleans up after finished work. The roll call asks kids to `wt remove -D`, report `cleaned #N` and
  exit once merged; a new Cleanup step re-prompts a lingering session, removes a leftover local worktree when its PR
  is merged or closed and it is clean (else puts it on Waiting on you), closes the kid's, ticket's or wizard's tab and
  deletes their files. Drive flags leftovers; Finish waits for Cleanup.

## 0.24.1 - 2026-12-18

- `hr-nilson`: restarts the dashboard whenever its train is not running, not only after the 12 h stop.

## 0.24.0 - 2026-12-18

- `hr-nilson`: the merge train runs as the dashboard's child (nilson-dash 0.3.0 `--train`), no longer in a tab of its
  own; "make sure the train runs" checks the dashboard pane. Without a dashboard, `enqueue` starts the train as before.

## 0.23.1 - 2026-12-18

- `hr-nilson`: the dashboard JSON drops `end_goal` (nilson-dash 0.2.0 no longer shows it); the ledger keeps the end goal.

## 0.23.0 - 2026-12-18

- `hr-nilson`: the overview pane is now a dashboard, the new `nilson-dash` plugin, which reads tabs, open PRs, the
  merge train and needs-triage live; hr-nilson writes only its judgement (end goal, merge mode, waiting on you, each
  kid's next step, the plan) to `~/.claude/hr-nilson/<owner_repo>.nilson.json`. From the dashboard the user enqueues
  and dequeues PRs, answers waiting items, messages kids and sets the merge mode; hr-nilson handles the resulting
  `user: …` prompts. `overview.md` and `overview.sh` are gone; the dashboard needs the `nilson-dash` plugin and Go.
- `merge-train`: the train writes `status.json` in its state dir at start, after each round and on exit: running,
  the queue in landing order with each PR's merge state, CI and report target, the next to land, the last merged and
  pulled.

## 0.22.0 - 2026-12-18

- `daddy` is renamed `hr-nilson` (`/pb:hr-nilson`): its agent name and tab label are `hr-nilson-<repo>`, its ledger and
  overview live in `~/.claude/hr-nilson/`. A live `daddy-<repo>` keeps its name until restarted, and hr-nilson refuses
  to start beside it; on start it moves PRs queued for `daddy-<repo>` to report to it. Move an old ledger from
  `~/.claude/daddy/` to keep its history.
- `hr-nilson`: Waiting on you comes first in the overview, and every item on it has a place to act: a decision is asked
  in hr-nilson's tab (again each turn until answered), a kid blocked on its user is pointed to by its tab, and a manual
  task gets a wizard (`wizard` skill) in a `you: <task>` tab in the kid's worktree that reports back to hr-nilson when it ends. Each new item
  raises a herdr notification; every reply ends with what still waits and where.
- `hr-nilson`: the overview lists every open PR in the repo, a kid's or not, with its state (draft, CI, review,
  threads, behind, ready, queued) and its next step and who takes it.

## 0.21.0 - 2026-12-17

- `daddy`: an overview pane on the right of daddy's tab shows the run at a glance: end goal, merge mode, each tab's
  kid, issue and next step, the plan ahead, what waits on the user, the merge train's queue and the untriaged issues.
  Daddy rewrites `~/.claude/daddy/<owner_repo>.overview.md` after every ledger write; `overview.sh` redraws it live.

## 0.20.0 - 2026-12-17

- `daddy`: new Layout. In the repo's workspace daddy sits alone in the first tab, labelled `daddy-<repo>` whatever it
  is doing, and every other pane gets a tab of its own. Daddy moves itself in, empties the tabs ahead of it, splits
  shared tabs, and restores the layout when a Drive scan finds it broken.

## 0.19.1 - 2026-12-17

- `to-tickets`, `spec-owner` and `spec-n-ticket`: `/to-tickets` writes tickets only and stops; no code, prefactoring,
  branch or implementation kickoff.

## 0.19.0 - 2026-12-17

- `shippediduda`: CI counts as green only for the PR head; right after a push it waits for a run on `headRefOid`
  before watching, and a "base branch policy prohibits the merge" refusal is first checked for a pending check.
- `spin-up-local`: the service's own shell records its pid (the group id), where `$!` named `setsid`'s short-lived
  parent and `stop-local` killed nothing. `stop-local` reports a service stopped only once its port is free.

## 0.18.0 - 2026-12-17

- `merge-train`: `merge-train.sh enqueue <N> --notify <target>` turns on squash auto-merge for a PR, records who
  hears its reports and starts the train in the background if none runs. Each PR's reports (pulled, merged) go to
  its recorded target; the train's own `--notify` is the fallback. The train writes its pid to its state dir.
- `daddy`: new user-invoked skill. A session runs as `daddy-<repo>`, orchestrator of one repo's agent sessions in
  the repo's herdr workspace on every machine; asks the merge mode (`all`, `safe-only`, `none`) each session, takes
  kids' `ready #N` hand-overs and lands their PRs through the merge train, which runs in its own tab.

## 0.17.0 - 2026-12-16

- `merge-train`: new skill. A script lands a repo's auto-merge PRs one at a time where main requires up-to-date
  branches and there is no merge queue: it levels the oldest BEHIND PR only while none has CI running, reruns a
  failed PR's jobs once, pulls a PR that fails again, conflicts or sits blocked while green, and reports pulls and
  merges to the overseer through herdr.

## 0.16.0 - 2026-12-13

- `retro`: new candidate category, unused features, from the last section of `/usage-stats:stats` (installed
  skills, commands and agents unused in 60 days).

## 0.15.0 - 2026-12-10

- `catch`: keeps and grills every theme in an order it picks (themes others build on first); asks neither which
  themes to keep nor in what order, and starts grilling theme 1 right after showing the themes.

## 0.14.0 - 2026-12-09

- `spec-owner`: at most 2 ticket agents at once; before parallel tickets the owner lists shared files and version
  bumps and assigns each bump to one ticket. Ticket agents never push, run the repo's `design-review` and
  `a11y-review` where it has them, and rerun a "flaky" test on `main` before calling it flaky. Owner mode renames each
  ticket agent after `herdr agent start` (start can time out yet start it unnamed). The spec's code review runs in the
  spec branch's worktree via `CODE REVIEW <spec branch>`, never by hand.
- `spec-owner` for `/to-tickets`: a ticket blocked by another spec's ticket is filed in that spec.
- `code-review` and `spec-branch` name another worktree's branch after `CODE REVIEW`.
  What to do: update `done-gate` to 0.8.0 or later and run `/reload-plugins`.

## 0.13.0 - 2026-12-09

- **Breaking:** the plugin is renamed `skills` → `pb`, so its slash commands read `/pb:<skill>` (e.g. `/pb:tdd`).
  What to do: rerun `/sitrep:setup` (it installs `pb@clibbi` and uninstalls `skills@clibbi`), and replace
  `skills@clibbi` with `pb@clibbi` in any `enabledPlugins`, then restart running sessions: a plugin rename breaks
  their `skills:` skill calls until they restart.

## 0.12.1 - 2026-12-09

- `/shippediduda` says the code review runs once per branch, matching the done gate.

## 0.12.0 - 2026-12-09

- **Breaking:** `/shippediduda [green|auto|draft] [#PR] [guidance]` (user-only) replaces `autoship` and the `ship-fix`
  command, both removed. `green` (default) ends with a ready PR, checks green and any feedback handled; `draft` pushes a
  draft PR with no waits; `auto` squash-merges on one head SHA, closes the issues, fast-forwards the main checkout and
  removes the worktree with `wt remove`. Before the PR goes up it ends with `CODE REVIEW`, so the done gate runs the
  task's single code review. The loop stops on the third failed round on one cause or the sixth round overall. A repo's
  own `.claude/skills/shippediduda/SKILL.md` wins.
  What to do: use `/shippediduda auto` instead of `/autoship`, and `/shippediduda green #PR` instead of `/ship-fix PR`;
  rename a repo's `.claude/skills/autoship` or `ship-fix` override to `.claude/skills/shippediduda`; run `/reload-plugins`.

## 0.11.0 - 2026-12-09

- **Breaking:** a spec costs one code review, not one per ticket. `spec-owner` implementers and `/implement` launch no
  reviewer and run no `/code-review`: they run the repo's checks and end with `TASK DONE` (verification). The owner
  reads each result before landing it but launches no reviewer. `spec-branch` and `/implement-spec` run the spec's
  single code review as `CODE REVIEW` on the integration branch before the spec PR is marked ready; its findings go to
  one fresh implementer.
  What to do: update `done-gate` to 0.6.0 or later and run `/reload-plugins`; to review a lone ticket, run
  `/code-review` yourself.

## 0.10.0 - 2026-12-09

- `/retro` reads Claude Code transcripts under `${CLAUDE_CONFIG_DIR:-~/.claude}/projects` and the done gate's
  `findings` events in `clibbi-stats.jsonl`; it groups findings repeated across gate runs and proposes a deterministic
  check (lint rule, test or script) for each group.

## 0.9.0 - 2026-12-09

- **Breaking:** `/code-review` no longer launches its own Standards and Spec sub-agents or takes a fixed point. It finds
  the spec, then ends with a `CODE REVIEW` line: the done gate runs the check and names the reviewers by diff size,
  over the branch since its fork point. One review per task, shared with the ship.
  What to do: update `done-gate` to 0.6.0 and `agents` to 0.3.0 or later, then run `/reload-plugins`; without the done
  gate `/code-review` reviews nothing.

## 0.8.0 - 2026-12-09

- **Breaking:** Matt Pocock's 40 skills are forked into this plugin as Clibbi skills (`skills/<name>/`), with upstream's licence as `LICENSE-matt-pocock-skills` and attribution in `THIRD-PARTY.md`. The separate `matt-skills` plugin and its byte-for-byte upstream pin are gone; Clibbi now adapts these skills in place.
  What to do: rerun sitrep setup (or `claude plugin uninstall matt-skills`); invoke `/tdd` or `/skills:tdd` instead of `/matt-skills:tdd`; run `/reload-plugins`.

## 0.7.2 - 2026-12-09

- `autoship`: the gate step looks for `.claude/done-gate.json` (the renamed `done-gate` plugin).

## 0.7.1 - 2026-12-09

- `spec-owner`: implementers' combined review uses the renamed `combined-reviewer` agent.

## 0.7.0 - 2026-12-09

- Added `/skills:spec-n-ticket` (user-only): runs `/to-spec`, stops if you cancel there, otherwise runs `/to-tickets` on the new spec. When Claude Code blocks the user-only steps, it asks you to type them; the context-nudge after-to-tickets hand-off still applies.

## 0.6.0 - 2026-12-08

- Added `spin-up-local` and `stop-local`: run the current branch locally for the user to test (deps, backends, frontend), and tear that run down keeping data. Pibbi's copies, adapted to Claude Code (`AskUserQuestion`, `.claude/skills/`); a repo's own skill of the same name wins.
- New `spec-owner` skill, Clibbi's additions to `/implement-spec`, `/implement` and `/to-tickets`. `/implement-spec` runs as `subagents` (main owns the spec, writes no ticket code, gives each ticket to one background general-purpose twin and sends fixes back to it) or, inside herdr, `window` (a new `spec #<n>` workspace whose owner agent opens one tab per ready ticket). `/implement` has main write the code. `/to-tickets` checks every ticket is self-sufficient for one fresh subagent.

## 0.5.1 - 2026-12-07

- `catch` asks you to type `/to-spec` and `/to-tickets`: they are user-only, so it cannot run them itself.

## 0.5.0 - 2026-12-07

- Removed `/skills:to-spec` and `/skills:to-tickets` and their editor review: matt-skills ships `/to-spec` and `/to-tickets` under upstream names again. `catch` runs those. Dropped the now-unused THIRD-PARTY notice.

## 0.4.1 - 2026-12-07

- Description no longer frames the skills as Pibbi's; Clibbi keeps its own copies.

## 0.4.0 - 2026-12-07

- `/skills:to-spec` and `/skills:to-tickets` are self-contained: they carry the upstream `to-spec` / `to-tickets` steps (mattpocock/skills at the matt-skills pin, unmodified, MIT notice in THIRD-PARTY.md) instead of loading the matt-skills copies, which are gone. `catch` runs these commands.

## 0.3.0 - 2026-12-07

- Added Pibbi's `spec-branch`, `autoship` and `catch` skills, adapted to Claude Code: `AskUserQuestion`, background `Explore` agents, `.claude/skills/autoship/SKILL.md` local override, and the verify-gate step ends a turn with `TASK DONE` instead of calling a tool. `autoship` and `catch` are user-only (`/skills:autoship`, `/skills:catch`).

## 0.2.0 - 2026-12-07

- Added `/skills:ship-fix`: fix merge conflicts and failed CI, answer and resolve every review thread. A repo's own `.claude/skills/ship-fix/SKILL.md` wins.
- Added the `context7-mcp` skill (Pibbi's): fetch current library docs through Context7.

## 0.1.0 - 2026-12-04

- First release: `/skills:to-spec` and `/skills:to-tickets` run the `to-spec` / `to-tickets` skills, write the draft to one file, open it in your editor (`$VISUAL`, else `$EDITOR`) in a new terminal window, ask Publish / Edit again / Cancel, and end by showing everything published in full. Same delta as Pibbi 2.2.0.
