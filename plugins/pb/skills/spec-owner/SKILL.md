---
name: spec-owner
description: "Clibbi's additions to /implement-spec, /implement and /to-tickets: who writes ticket code, subagents or a herdr spec-owner window, self-sufficient tickets. Use whenever one of those runs."
---

# Spec owner

Applies on top of the `implement-spec`, `implement` and `to-tickets` skills; where they differ, this wins. Branches and landing follow the `spec-branch` skill.

`<ref>` is an issue as written, GitHub or Track: `#42` or `ABC-22`. `<id>` is it without the `#` (`42`, `ABC-22`), as commands, branches and files take it; agent and tab names lowercase it (`spec42-owner`, `specabc-22-owner`). The dispatcher's kickoff reads `/implement-spec ABC-22 subagents — started by …`. `<tingfinn>` is `<pb skills>/herr-nilsson/tingfinn.sh` (`<pb skills>` is this skill's parent folder), run from the checkout.

## Say what you wait for

pb's `attention` counts a session that ended its turn and says nothing as waiting for the user. So before you end a turn
that waits for CI, the merge train or another session (a ticket agent's report, herr-nilsson's `decided:`), run
`attention declare other '<what you wait for>'`; a step of the user's is `attention declare user '<the step>'`. A
declaration ends when your next turn starts: woken and still waiting → declare again. A `waiting:`, `decide:` or `stuck:`
mail to herr-nilsson, a queueing by the ready gate and `merge-train.sh enqueue` declare for you.

## /implement-spec

**Mode: `subagents`, `window` or `owner`**, taken from the arguments. `owner` is an internal marker that only the **window** launch below sets; a user's `window` never makes the current session the owner. Outside herdr (`HERDR_ENV` is not `1`) the mode is always `subagents`. Inside herdr with neither `subagents` nor `window` given (and not started for herr-nilsson, below), ask once with one AskUserQuestion card: _Subagents_ (Recommended: this session owns the spec and runs each ticket in a background subagent) or _New window_ (a new herdr workspace holds a spec-owner agent and one tab per ticket).

### A lone ticket

`/implement-spec <t>` on a ticket with no parent spec treats it as a **one-ticket spec**: the ticket is the spec and its
only ticket. The integration branch is the ticket's own (`spec-branch`'s names with `<t>`), there is one implementer,
the one code review and one PR to `main` closing the ticket. Nothing else changes.

### Started for herr-nilsson: report and escalate to herr-nilsson only

A kickoff naming `herr-nilsson-<repo>` as your report target (`started by the dispatcher for herr-nilsson-<repo>`, or
herr-nilsson's own) makes this session herr-nilsson's **implementation session** for this spec, in a work tab of your
own (`<your tab>`, its ID from `herdr pane get "$HERDR_PANE_ID" | jq -r .result.pane.tab_id`). It overrides the rest of
this skill where they differ:

- **Mode is `subagents`**, without the ask card: one fresh background subagent per ticket.
- **Inbox first.** `<mail> claim <your name>`, with `<mail>` the kickoff's absolute `mail.sh` and `<your name>` your
  herdr agent name (`spec<id>-owner`), then keep exactly one `<mail> wait <your name>` running as a background Bash
  (`run_in_background`): when it exits, its output is your mail; start it again before you end the turn. Mail landing
  while you work comes in through pb's Stop hook. Code (the ready gate, the merge train, your wizards' panes) and
  herr-nilsson mail you there.
- **Never address the user**: no `AskUserQuestion`, no question in the reply, no notification. You mail herr-nilsson
  only `decide:`, `waiting:`, `stuck:` and `done:`, as `<mail> send herr-nilsson-<repo> 'from <your name>: …'`:
  `decide: <question>; options: <a>, <b>; I recommend <a>` in place of every question the skill would put to the
  user, open decisions included; `waiting: …` for steps only the user can do; `stuck: …`; `done: …`. Ticket
  implementers bring their questions back to you in their report; answer what is within the spec (SendMessage), fix
  the ticket when it was underspecified, and pass the rest up with your recommendation.
- **End a turn only when something will wake you:** a live subagent, a background job other than the mail wait and the
  `sleep 1200` timer, a CI wait or a queued PR is running, or a `decide:`, `waiting:` or `stuck:` mail is out (a `CODE REVIEW`
  line counts only for the branch's first review). Otherwise go on in the same turn. When the reviewers' reports are in,
  start the next step before posting them and ending the turn: findings → launch the fix implementer; none →
  `gh pr ready` and the CI wait.
- **Keep the kickoff line.** Compaction is your handoff: the kickoff's `started by …` line stays verbatim in the
  summary and in any handoff brief, so the next context still knows its report target.
- **Your PR to the end.** You own the spec PR until it merges, then clean up after it. Once its CI is green (CI
  waits), run the ready gate from the integration worktree, `<gate> <pr>` (`<pb skills>/merge-train/ready-gate.sh`;
  its outcomes and exit codes are in `merge-train` § The ready gate). Never `/ship`, `/steward` or
  `gh pr update-branch`: a queued PR is the merge train's.
  - `queued` (exit 0) → end your turn; the train reports back.
  - `not-ready` (exit 1) → fix what it names, then run the gate again.
  - `decide` (exit 3) → it mailed herr-nilsson `decide: merge #<pr>?`; end your turn until `decided: …` arrives.
    Yes → `<gate> --yes <pr>`; anything else → do as it says.
  - `verify` (exit 4) → run your Verify round.
  - `held` (exit 5) → mail herr-nilsson `stuck: …` with the hold line and end your turn; run the gate again once it
    says the hold is lifted.
  - `from merge-train (<repo>): pulled #<pr>: <reason>` → the branch is yours again: fix the reason, wait for CI, run
    the gate again. A pull for a missing approval, or "blocked with no check failing or running": look first; what is
    not yours to give is a `waiting:` to herr-nilsson.
  - `from merge-train (<repo>): merged #<pr>` → `wt remove -D` every worktree of the spec (its tickets', `verify-<id>`,
    the integration branch's) from the main checkout, on Track close each landed ticket (`<tingfinn> issue status <ticket id> done --forward`; no merge closes one
    there), mail herr-nilsson `done: spec <ref>: <what shipped, in two
    lines; PR #<pr>; anything left>`, then close your work tab last, `herdr tab close <your tab>`: it ends you.
- **Verify wizard.** When the kickoff says `write a verify wizard`, or the spec issue is labelled `needs-human` (`<tingfinn> issue show <id>`, `labels`): label
  the spec PR `needs-human` too when the issue has it, and before the first gate run write a wizard with the `wizard`
  skill at `~/.claude/herr-nilsson/<owner_repo>.wizards/verify-<id>.sh` (create the directory; a reboot keeps it),
  derived from the spec, the tickets and the diff, nothing invented: a short summary of what the spec changed; its
  first stage shows the local env's URLs from `$VERIFY_URLS`; then one stage per acceptance criterion, visual checks
  first: where to look (URL or route, screen, command, file), what to do, what the user should see; its last stage
  asks approve or reject with notes and records `VERDICT=approve|reject`, `REASON=…` and `CHANGE=$VERIFY_CHANGE` with
  `write_env`. `bash -n` it. A gate that says `verify` with no wizard written yet → write it now.
- **Verify round.** When the gate says `verify`, the user checks the PR before it merges, in panes split off your own
  tab, never in tabs of their own:
  1. **Local env**, when the repo's `spin-up-local` supports another one at once (its ports and
     containers): `wt switch --no-cd --create --yes verify-<id> --base origin/<head branch>`, then the repo's `spin-up-local` skill
     there, anything it keeps running in a pane split off your tab
     (`herdr pane split "$HERDR_PANE_ID" --direction right --cwd <verify worktree> --no-focus`). Note the URLs it serves.
  2. **Wizard pane.** Split it off your tab, run the wizard there, mail herr-nilsson, then end your turn (`<w>` is
     `~/.claude/herr-nilsson/<owner_repo>.wizards`, written out; `<change>` is the change id in the gate's `verify` line):

     ```bash
     pane=$(herdr pane split "$HERDR_PANE_ID" --direction down --cwd <verify worktree> --no-focus | jq -r .result.pane.pane_id)
     herdr pane run "$pane" "VERIFY_URLS='<urls>' VERIFY_CHANGE=<change> ENV_FILE=<w>/verify-<id>.result bash -c 'r() { <mail> send <your name> \"from wizard verify-<id>: exit \$1\" >/dev/null 2>&1; exit \$1; }; trap \"r 129\" HUP; trap : INT; bash <w>/verify-<id>.sh; r \$?'"
     <mail> send herr-nilsson-<repo> 'from <your name>: waiting: verify spec <ref> in tab <your tab>, <k> checks'
     ```

  3. **`from wizard verify-<id>: exit …`** in your inbox, a closed pane included (`exit 129`): close the pane if it is
     still open (`herdr pane close <pane>`), then read `VERDICT`, `REASON` and `CHANGE` from `<w>/verify-<id>.result`.
     - **approve** → remove `needs-human` from the spec issue and the PR (`<tingfinn> issue label <id> --remove
       needs-human`, `gh pr edit <pr> --remove-label needs-human`; the gate passes only with both gone), run `<gate> --approved <CHANGE> <pr>` with
       the id the user approved, never one from a later gate run (the gate keeps it, so a rerun needs no second round;
       it is the merge-mode yes, not a yes past a hold), stop the env with the repo's `stop-local` skill and close its
       pane, `wt remove -D verify-<id>`, delete the wizard and its result file, and mail herr-nilsson
       `done: verify spec <ref>: approved`. The gate says `verify` instead → the PR is not what they checked: run a fresh
       round from the new head.
     - **No verdict** (stopped part-way: a closed pane, Ctrl-C) → the Wizard pane again, a fresh one, the env still up.
     - **reject** → the label stays; `REASON` is fix work: mail herr-nilsson `done: verify spec <ref>: rejected,
       fixing: <REASON>`, fix, update the wizard, and run the gate again: its `verify` starts a fresh round, the env
       refreshed from the new head.
- **User steps.** A step only the user can do (a secret, a dashboard setting, an approval) becomes a wizard in a pane
  split off your own tab, never a tab of its own:
  1. **Author** it through one `model: haiku` subagent, never yourself: it writes it with the `wizard` skill at
     `/tmp/<your name>-<slug>.sh`, outside the repo, one stage per step in dependency order, each naming what it
     unblocks, and skips the skill's confirm-the-stages question. Answers you need back (a check passed, a public ID)
     go through `write_env` to the result file; secrets go only where they belong (`.env`, `gh secret`), never into the
     result file, and you never read them. Cleanup a step leaves (shred a key backup, revoke a temporary token) is a
     stage of its own that does it and checks it is gone. A wizard queries observability APIs itself (Grafana, logs,
     metrics) and never asks the user to read a dashboard. It runs `bash -n` on the script before it returns.
  2. **Launch** it, mail herr-nilsson, then end your turn:

     ```bash
     pane=$(herdr pane split "$HERDR_PANE_ID" --direction down --cwd <worktree> --env ENV_FILE=/tmp/<your name>-<slug>.env --no-focus | jq -r .result.pane.pane_id)
     herdr pane run "$pane" "bash -c 'r() { <mail> send <your name> \"from wizard <slug>: exit \$1\" >/dev/null 2>&1; exit \$1; }; trap \"r 129\" HUP; trap : INT; bash /tmp/<your name>-<slug>.sh; r \$?'"
     <mail> send herr-nilsson-<repo> 'from <your name>: waiting: <k> steps in tab <your tab>: <each step and what it unblocks>'
     ```

  3. **`from wizard <slug>: exit …`** in your inbox, a closed pane included (`exit 129`): close the pane if it is still
     open (`herdr pane close <pane>`). `exit 0` → read the result file, check what you can yourself (`gh secret list`,
     the PR's approvals, the page), delete both files, mail herr-nilsson `done: wizard <slug>: <what it unblocked>`
     and carry on. Any other exit means stopped part-way: launch a wizard holding only the steps left, in a fresh
     pane, never by sending keys to a pane the user may be typing in.
- **CI waits.** Wait for the spec PR's checks as `spec-branch` § 4 says: `ci-watch.sh` started detached, then
  `ci-watch.sh --wait <pr> 2400` as a background Bash and end your turn; its exit wakes you. Never a sleep or watch
  loop across turns.

### `subagents`: implementers are subagents of this session

- **Main owns the spec and writes no ticket code.** It tracks the frontier, answers implementers (SendMessage), reads each result (it launches no reviewer per ticket), lands it itself (no merger subagent) as `spec-branch` step 2 says (one squashed commit, push, tick the spec PR's checklist), then starts the tickets it unblocked. A fix goes back to that ticket's implementer (SendMessage). The spec's one code review is `CODE REVIEW` on the integration branch at ship (`spec-branch` step 4); its findings go to one fresh implementer.
- **One implementer per ticket:** a fresh `general-purpose` subagent with `run_in_background` and `model: sonnet`, the standard tier for tickets. Never herdr tabs, new sessions or other agent processes in this mode.
- **The brief is pointers:** the `implement` skill to follow (`<pb skills>/implement/SKILL.md`; this is the one place
  `/implement` is used), ticket and spec links, the exploration notes dir, the integration branch, the ticket's branch and worktree path, and its own scratch folder `<scratchpad>/t<ticket id>/` (`<scratchpad>` is your session's scratchpad; create the folder before the launch, delete it once the ticket has landed). It also says to run the final check in the foreground (Bash `timeout` up to 600000 ms), or to end the turn only with a background job whose exit wakes it. Add nothing the ticket already says. When an implementer has to ask or guess, the ticket was underspecified: fix the ticket on the tracker, then answer.
- **Implementers delegate too.** Inside its ticket an implementer may run its own Explore, researcher and diagnoser subagents (Claude Code allows nesting up to three levels below main), but no reviewers. It follows the `implement-spec` skill's step 4 (`tdd`, merge the integration tip), commits on its ticket branch and does not land it. Before reporting it runs the repo's checks and ends its turn with `TASK DONE` (verification only; no code review per ticket). Report in ≤12 lines: branch, head commit, checks run, open questions.
- **A quiet implementer wakes nobody** (`subagents` mode only). While any run, keep one `sleep 1200` as a background Bash (`run_in_background`); when it exits, look, and start it again if any still run; stop the timer (TaskStop) when the last implementer has reported. One that ended its turn with no report, or whose worktree shows no new commit or file change for about 20 minutes: check its worktree and running jobs, then send it on (SendMessage).

### Both modes: ticket agents and the spec's review

- **Tickets run side by side:** start every ticket whose blockers are done, at once, and the ones each landing unblocks.
- **Before running tickets in parallel, list what they share:** files both edit and version bumps (e.g. a `Policy.Version` set in 8 files). Assign each shared bump to one ticket and name it in the others' briefs, so no two tickets bump it.
- **Ticket agents never push** and never land: they commit on their ticket branch and report; only the owner integrates and pushes.
- **Ticket agents run the repo's `design-review` and `a11y-review`** (skills or agents) before reporting, where the repo has them; the report names their outcome.
- **"Flaky" needs proof:** before a ticket agent or the owner calls a failing test flaky, rerun that same test on `main`. Passing on `main` means the ticket broke it (a 1px visual shift counts).
- **The spec's code review runs in the spec branch's worktree,** not the owner's checkout: check the spec branch out in a worktree (`wt switch spec/<id>-…`, fast-forwarded to `origin`), then end the turn with `CODE REVIEW spec/<id>-…` (or the worktree's path). The gate diffs from the branch's fork point and names the reviewers. Never launch reviewers by hand, and never diff from a merge commit: that skips tickets landed before it.

### `window`: launch a spec-owner workspace and stop

This session implements nothing.

1. If `herdr workspace list` already has a workspace whose label starts with `spec <ref> ` (trailing space, so #1 never matches #12), focus it (`herdr workspace focus <id>`), say so and stop.
2. `herdr workspace create --cwd <repo root> --label "spec <ref> <slug>" --focus`, plus `--env CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"` when that is set (new panes take the herdr server's environment, not this session's); from its JSON take `.result.tab.tab_id` and `.result.root_pane.pane_id`.
3. `herdr tab rename <tab> owner`.
4. `herdr agent start spec<id>-owner --kind claude --pane <pane> -- "/implement-spec <id> owner"`.
5. Reply with the workspace label and end the turn.

### `owner`: this session owns the spec; tickets run in tabs of its workspace

The owner does what `subagents` mode does, with a Claude agent in a tab instead of a subagent, and keeps the workspace to this spec alone.

- Push the integration branch first (`spec-branch` step 1), so `/implement` bases each ticket on it.
- Per ready ticket, all at once: `herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd <repo root> --label "<ticket ref> <slug>" --no-focus` (same `--env` rule), then `herdr agent start spec<id>-t<ticket id> --kind claude --pane <its root pane> -- "/implement <ticket id> — when finished or stuck, run: herdr agent prompt spec<id>-owner 'ticket <ticket ref> <done|stuck: reason> on <branch>'"`. Start often times out yet starts the agent unnamed, so always run `herdr agent rename <its root pane> spec<id>-t<ticket id>` after it, timeout or not. Blocked tickets get no tab until they are ready.
- That report wakes the owner; between reports end the turn, never poll. While ticket agents run the owner asks the user nothing: an open ask card makes herdr reject their reports. Open decisions go in the reply. On waking, check `herdr agent list`: a `blocked` agent waits on the user, so name it in the reply. A finished ticket: confirm its branch passes the repo's checks and read the result (no reviewer launch), send fixes back with `herdr agent prompt spec<id>-t<ticket id> '<fix>'`, then land it on the integration branch, push, close its tab (`herdr tab close <tab>`) and open the tickets it unblocked.
- The spec's one code review is `CODE REVIEW` on the integration branch at ship; its fixes run in one more tab, labelled `review fixes`. When the work is finished every ticket tab is closed; the owner tab stays for the user.
- Resume: match the workspace's open tabs (`herdr tab list --workspace "$HERDR_WORKSPACE_ID"`) against the tickets already landed: keep an open tab of an unlanded ticket and its live agent (names are unique, so never start `spec<id>-t<ticket id>` twice); open tabs only for ready tickets without one.

## /implement

- **Only an implementation session starts `/implement`**: the `/implement-spec` owner hands one ticket to its ticket
  subagent (default) or ticket tab with it. No other role or skill does (herr-nilsson, the dispatcher, spec sessions
  never); a lone ticket goes through `/implement-spec` as a one-ticket spec.
- **Main thread implements.** This session writes the ticket's code itself; subagents only explore, research and verify. (`/implement-spec` is what hands tickets to subagents.)
- **Started by a spec owner** (the kickoff ends with `herdr agent prompt spec<id>-owner …`): work in your own worktree on the ticket branch, based on the spec branch (`wt switch --create <ticket id>-<slug> --base origin/spec/<id>-…`); commit there, run the repo's checks and end with `TASK DONE` (no code review per ticket), then run that command instead of landing, also when stuck or red; the owner lands it. Never push: not the ticket branch, not the spec branch.

## /to-tickets

- **Tickets only:** it publishes tickets and stops. It writes no code, opens no branch or worktree, launches no implementer and offers no implementation kickoff.
- **Self-lint before publishing:** every ticket is self-sufficient. `/implement-spec` hands it to one fresh subagent that sees only the ticket and its spec link, so the ticket states the spec decisions and constraints it depends on, and how to verify it; that subagent never has to ask. Fix a failing ticket without asking the user, then publish.
- **A ticket blocked by another spec's ticket belongs to that spec:** file it there (its parent and blocker point at that spec), not in this one, where it would hold up this spec's PR.
