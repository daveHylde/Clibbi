---
name: spec-owner
description: "Clibbi's additions to /implement-spec, /implement and /to-tickets: who writes ticket code, subagents or a herdr spec-owner window, self-sufficient tickets. Use whenever one of those runs."
---

# Spec owner

Applies on top of the `implement-spec`, `implement` and `to-tickets` skills; where they differ, this wins. Branches and landing follow the `spec-branch` skill.

## /implement-spec

**Mode: `subagents`, `window` or `owner`**, taken from the arguments. `owner` is an internal marker that only the **window** launch below sets; a user's `window` never makes the current session the owner. Outside herdr (`HERDR_ENV` is not `1`) the mode is always `subagents`. Inside herdr with neither `subagents` nor `window` given, ask once with one AskUserQuestion card: _Subagents_ (Recommended: this session owns the spec and runs each ticket in a background subagent) or _New window_ (a new herdr workspace holds a spec-owner agent and one tab per ticket).

### `subagents`: implementers are subagents of this session

- **Main owns the spec and writes no ticket code.** It tracks the frontier, answers implementers (SendMessage), reads each result (it launches no reviewer per ticket), lands it itself (no merger subagent) as `spec-branch` step 2 says (one squashed commit, push, tick the spec PR's checklist), then starts the tickets it unblocked. A fix goes back to that ticket's implementer (SendMessage). The spec's one code review is `CODE REVIEW` on the integration branch at ship (`spec-branch` step 4); its findings go to one fresh implementer.
- **One implementer per ticket:** a fresh `general-purpose` subagent with `run_in_background`, no model override, so it is a twin of this session. Never herdr tabs, new sessions or other agent processes in this mode.
- **The brief is pointers:** ticket and spec links, the exploration notes dir, the integration branch, and the ticket's branch and worktree path. Add nothing the ticket already says. When an implementer has to ask or guess, the ticket was underspecified: fix the ticket on the tracker, then answer.
- **Implementers delegate too.** Inside its ticket an implementer may run its own Explore, researcher and diagnoser subagents (Claude Code allows nesting up to three levels below main), but no reviewers. It follows the `implement-spec` skill's step 4 (`tdd`, merge the integration tip), commits on its ticket branch and does not land it. Before reporting it runs the repo's checks and ends its turn with `TASK DONE` (verification only; no code review per ticket). Report in ≤12 lines: branch, head commit, checks run, open questions.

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
- Per ready ticket, at most six at once: `herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd <repo root> --label "#<t> <slug>" --no-focus` (same `--env` rule), then `herdr agent start spec<n>-t<t> --kind claude --pane <its root pane> -- "/implement <t> — when finished or stuck, run: herdr agent prompt spec<n>-owner 'ticket #<t> <done|stuck: reason> on <branch>'"`. Blocked tickets get no tab until they are ready.
- That report wakes the owner; between reports end the turn, never poll. While ticket agents run the owner asks the user nothing: an open ask card makes herdr reject their reports. Open decisions go in the reply. On waking, check `herdr agent list`: a `blocked` agent waits on the user, so name it in the reply. A finished ticket: confirm its branch passes the repo's checks and read the result (no reviewer launch), send fixes back with `herdr agent prompt spec<n>-t<t> '<fix>'`, then land it on the integration branch, push, close its tab (`herdr tab close <tab>`) and open the tickets it unblocked.
- The spec's one code review is `CODE REVIEW` on the integration branch at ship; its fixes run in one more tab, labelled `review fixes`. When the work is finished every ticket tab is closed; the owner tab stays for the user.
- Resume: match the workspace's open tabs (`herdr tab list --workspace "$HERDR_WORKSPACE_ID"`) against the tickets already landed: keep an open tab of an unlanded ticket and its live agent (names are unique, so never start `spec<n>-t<t>` twice); open tabs only for ready tickets without one.

## /implement

- **Main thread implements.** This session writes the ticket's code itself; subagents only explore, research and verify. (`/implement-spec` is what hands tickets to subagents.)
- **Started by a spec owner** (the kickoff ends with `herdr agent prompt spec<n>-owner …`): work in your own worktree on the ticket branch, based on the spec branch (`wt switch --create <t>-<slug> --base origin/spec/<n>-…`); commit there, run the repo's checks and end with `TASK DONE` (no code review per ticket), then run that command instead of landing, also when stuck or red; the owner lands it.

## /to-tickets

- **Self-lint before publishing:** every ticket is self-sufficient. `/implement-spec` hands it to one fresh subagent that sees only the ticket and its spec link, so the ticket states the spec decisions and constraints it depends on, and how to verify it; that subagent never has to ask. Fix a failing ticket without asking the user, then publish.
