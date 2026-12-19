---
name: spec-owner
description: "Clibbi's additions to /implement-spec, /implement and /to-tickets: who writes ticket code, subagents or a herdr spec-owner window, self-sufficient tickets. Use whenever one of those runs."
---

# Spec owner

Applies on top of the `implement-spec`, `implement` and `to-tickets` skills; where they differ, this wins. Branches and landing follow the `spec-branch` skill.

## /implement-spec

**Mode: `subagents`, `window` or `owner`**, taken from the arguments. `owner` is an internal marker that only the **window** launch below sets; a user's `window` never makes the current session the owner. Outside herdr (`HERDR_ENV` is not `1`) the mode is always `subagents`. Inside herdr with neither `subagents` nor `window` given (and not started by lille-gubben, below), ask once with one AskUserQuestion card: _Subagents_ (Recommended: this session owns the spec and runs each ticket in a background subagent) or _New window_ (a new herdr workspace holds a spec-owner agent and one tab per ticket).

### A lone ticket

`/implement-spec <t>` on a ticket with no parent spec treats it as a **one-ticket spec**: the ticket is the spec and its
only ticket. The integration branch is the ticket's own (`spec-branch`'s names with `<t>`), there is one implementer,
the one code review and one PR to `main` closing the ticket. Nothing else changes.

### Started by lille-gubben: report and escalate to lille-gubben only

A kickoff that says `started by lille-gubben-<repo>` makes this session an **implementation session** under
herr-nilsson's org chart. It overrides the rest of this skill where they differ:

- **Mode is `subagents`**, without the ask card: one fresh background subagent per ticket, the preferred way.
- **Never address the user**: no `AskUserQuestion`, no question in the reply, no notification. Everything goes to
  lille-gubben by mail, with the command the kickoff gives (`<mail> send lille-gubben-<repo> 'from spec<n>-owner:
  …'`): `stuck: …`, `decide: <question>; options: <a>, <b>; I recommend <a>` (open decisions too), and at the end
  `ready #<pr>` once the spec PR is green with review findings fixed and threads resolved. Then stop watching the PR:
  no /ship or /steward, never `gh pr update-branch`; lille-gubben puts it on the merge train. Never message
  herr-nilsson.
- **Escalate one level up**: ticket implementers bring their questions to you in their report; answer what is within
  the spec (SendMessage), fix the ticket when it was underspecified, and send the rest to lille-gubben with your
  recommendation. Answers come back as a prompt from lille-gubben; pass them down the same way.
- **Verification wizard**: before reporting ready, write one with the `wizard` skill at
  `~/.claude/herr-nilsson/<owner_repo>.wizards/verify-<n>.sh` (create the directory; a reboot keeps it), derived from the spec's acceptance criteria and the diff, nothing
  invented: first stage, a short summary of what the spec changed and the local URLs from `$VERIFY_URLS` (lille-gubben
  sets it when it spins the branch up); then one stage per ticket or acceptance criterion, visual checks first: where
  to look (URL or route, screen, command, file), what to do, what the user should see; last stage, approve or reject
  with a reason, saved with `write_env VERDICT approve|reject` and `write_env REASON "<reason>"`. Report
  `ready #<pr> verify: <wizard path>, <k> checks`. A reject comes back from lille-gubben with the reason: fix it,
  update the wizard, report ready again.
- **After the merge**: when lille-gubben tells you the spec PR merged, remove the spec's worktrees (`wt remove -D`),
  report `cleaned #<pr>` and exit. A `pulled #<pr>` from lille-gubben hands the PR back to you until you report ready
  again.

### `subagents`: implementers are subagents of this session

- **Main owns the spec and writes no ticket code.** It tracks the frontier, answers implementers (SendMessage), reads each result (it launches no reviewer per ticket), lands it itself (no merger subagent) as `spec-branch` step 2 says (one squashed commit, push, tick the spec PR's checklist), then starts the tickets it unblocked. A fix goes back to that ticket's implementer (SendMessage). The spec's one code review is `CODE REVIEW` on the integration branch at ship (`spec-branch` step 4); its findings go to one fresh implementer.
- **One implementer per ticket:** a fresh `general-purpose` subagent with `run_in_background`, no model override, so it is a twin of this session. Never herdr tabs, new sessions or other agent processes in this mode.
- **The brief is pointers:** the `implement` skill to follow (`<pb skills>/implement/SKILL.md`; this is the one place
  `/implement` is used), ticket and spec links, the exploration notes dir, the integration branch, and the ticket's branch and worktree path. Add nothing the ticket already says. When an implementer has to ask or guess, the ticket was underspecified: fix the ticket on the tracker, then answer.
- **Implementers delegate too.** Inside its ticket an implementer may run its own Explore, researcher and diagnoser subagents (Claude Code allows nesting up to three levels below main), but no reviewers. It follows the `implement-spec` skill's step 4 (`tdd`, merge the integration tip), commits on its ticket branch and does not land it. Before reporting it runs the repo's checks and ends its turn with `TASK DONE` (verification only; no code review per ticket). Report in ≤12 lines: branch, head commit, checks run, open questions.

### Both modes: ticket agents and the spec's review

- **As many ticket agents as the machine allows.** Before starting each one, run `<pb skills>/lille-gubben/capacity.sh`
  (`<pb skills>` is this skill's parent folder): exit 0 (`go`) → start it and check again for the next; `hold` → wait
  for a running ticket to finish, then check again. Start the frontier as wide as capacity allows. The `heavy` slots
  already serialise the repo's checks.
- **Before running tickets in parallel, list what they share:** files both edit and version bumps (e.g. a `Policy.Version` set in 8 files). Assign each shared bump to one ticket and name it in the others' briefs, so no two tickets bump it.
- **Ticket agents never push** and never land: they commit on their ticket branch and report; only the owner integrates and pushes.
- **Ticket agents run the repo's `design-review` and `a11y-review`** (skills or agents) before reporting, where the repo has them; the report names their outcome.
- **"Flaky" needs proof:** before a ticket agent or the owner calls a failing test flaky, rerun that same test on `main`. Passing on `main` means the ticket broke it (a 1px visual shift counts).
- **The spec's code review runs in the spec branch's worktree,** not the owner's checkout: check the spec branch out in a worktree (`wt switch spec/<n>-…`, fast-forwarded to `origin`), then end the turn with `CODE REVIEW spec/<n>-…` (or the worktree's path). The gate diffs from the branch's fork point and names the reviewers. Never launch reviewers by hand, and never diff from a merge commit: that skips tickets landed before it.

### `window`: launch a spec-owner workspace and stop

This session implements nothing.

1. If `herdr workspace list` already has a workspace whose label starts with `spec #<n> ` (trailing space, so #1 never matches #12), focus it (`herdr workspace focus <id>`), say so and stop.
2. `herdr workspace create --cwd <repo root> --label "spec #<n> <slug>" --focus`, plus `--env CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"` when that is set (new panes take the herdr server's environment, not this session's); from its JSON take `.result.tab.tab_id` and `.result.root_pane.pane_id`.
3. `herdr tab rename <tab> owner`.
4. `herdr agent start spec<n>-owner --kind claude --pane <pane> -- "/implement-spec <n> owner"`.
5. Reply with the workspace label and end the turn.

### `owner`: this session owns the spec; tickets run in tabs of its workspace

The owner does what `subagents` mode does, with a Claude agent in a tab instead of a subagent, and keeps the workspace to this spec alone.

- Push the integration branch first (`spec-branch` step 1), so `/implement` bases each ticket on it.
- Per ready ticket, while the capacity check says `go`: `herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd <repo root> --label "#<t> <slug>" --no-focus` (same `--env` rule), then `herdr agent start spec<n>-t<t> --kind claude --pane <its root pane> -- "/implement <t> — when finished or stuck, run: herdr agent prompt spec<n>-owner 'ticket #<t> <done|stuck: reason> on <branch>'"`. Start often times out yet starts the agent unnamed, so always run `herdr agent rename <its root pane> spec<n>-t<t>` after it, timeout or not. Blocked tickets get no tab until they are ready.
- That report wakes the owner; between reports end the turn, never poll. While ticket agents run the owner asks the user nothing: an open ask card makes herdr reject their reports. Open decisions go in the reply. On waking, check `herdr agent list`: a `blocked` agent waits on the user, so name it in the reply. A finished ticket: confirm its branch passes the repo's checks and read the result (no reviewer launch), send fixes back with `herdr agent prompt spec<n>-t<t> '<fix>'`, then land it on the integration branch, push, close its tab (`herdr tab close <tab>`) and open the tickets it unblocked.
- The spec's one code review is `CODE REVIEW` on the integration branch at ship; its fixes run in one more tab, labelled `review fixes`. When the work is finished every ticket tab is closed; the owner tab stays for the user.
- Resume: match the workspace's open tabs (`herdr tab list --workspace "$HERDR_WORKSPACE_ID"`) against the tickets already landed: keep an open tab of an unlanded ticket and its live agent (names are unique, so never start `spec<n>-t<t>` twice); open tabs only for ready tickets without one.

## /implement

- **Only an implementation session starts `/implement`**: the `/implement-spec` owner hands one ticket to its ticket
  subagent (default) or ticket tab with it. No other role or skill does (lille-gubben, herr-nilsson, spec sessions
  never); a lone ticket goes through `/implement-spec` as a one-ticket spec.
- **Main thread implements.** This session writes the ticket's code itself; subagents only explore, research and verify. (`/implement-spec` is what hands tickets to subagents.)
- **Started by a spec owner** (the kickoff ends with `herdr agent prompt spec<n>-owner …`): work in your own worktree on the ticket branch, based on the spec branch (`wt switch --create <t>-<slug> --base origin/spec/<n>-…`); commit there, run the repo's checks and end with `TASK DONE` (no code review per ticket), then run that command instead of landing, also when stuck or red; the owner lands it. Never push: not the ticket branch, not the spec branch.

## /to-tickets

- **Tickets only:** it publishes tickets and stops. It writes no code, opens no branch or worktree, launches no implementer and offers no implementation kickoff.
- **Self-lint before publishing:** every ticket is self-sufficient. `/implement-spec` hands it to one fresh subagent that sees only the ticket and its spec link, so the ticket states the spec decisions and constraints it depends on, and how to verify it; that subagent never has to ask. Fix a failing ticket without asking the user, then publish.
- **A ticket blocked by another spec's ticket belongs to that spec:** file it there (its parent and blocker point at that spec), not in this one, where it would hold up this spec's PR.
