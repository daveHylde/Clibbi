---
name: auto-handoff
description: Hand off from planning to implementation when the user asks to start implementing published tickets. Never on your own after /to-tickets; long sessions otherwise compact at 150k.
allowed-tools: Bash(bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh *), Bash(herdr *)
---

Handing off is only for the move from planning to implementation, and only when the user asks to start implementing published tickets: then start with the card in **Speccing → implementation** below. `/to-tickets` itself never hands off. Anything else that runs long compacts at 150k with a handoff-shaped summary. Steps 1–3 are the in-place handoff that card's **This session** and **Subagents** use.

1. **Pick the moment.** Finish the step in progress (an edit with its check, a running command). Do not hand off mid-change or with a failing check you have not recorded. The switch ends this session, with its running background agents, workflows and shells, so wait for them and carry their results into the document. If you cannot wait, list what was dropped so the next session can rerun it.
2. **Write the handoff document** to `${CLAUDE_PLUGIN_DATA}/handoffs/<YYYYMMDD-HHMMSS>.md` (create the directory), not the workspace. Its first line is exactly `Project: <absolute primary working directory>`; the `/clear` pickup matches on it. Sections:
   1. Goal: what the user is ultimately trying to achieve, in their words where possible.
   2. Current state: what is done, in progress, and verified (checks run and their result).
   3. Decisions and constraints: choices made and why, approaches ruled out, user corrections.
   4. Files: paths touched or important, one line each.
   5. Next step: the single concrete next action, plus open user decisions.
   6. Suggested skills for the next session.

   Reference specs, plans, issues, commits and diffs by path or URL instead of copying them. Keep exact errors, commands and identifiers verbatim. Redact secrets and personal data. A session reporting to herr-nilsson (its kickoff says `started by herr-nilsson-<repo>` or `started by the dispatcher for herr-nilsson-<repo>`) keeps that kickoff line verbatim in Goal and in the next kickoff, so the next session still knows its report target.
3. **Switch.** Run `bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh here "<kickoff>"` and end your response; write nothing after the tool result. Once the turn ends, the script runs `/clear` in this herdr pane (the new session loads the newest handoff document for this project written in the last hour) and submits the kickoff, with no input from the user.
   If it reports that it is not inside herdr, end your response with one line: run `/clear`, then `<kickoff>`. Nothing after it.

## Speccing → implementation

When the user asks to implement published tickets, implementation starts in a clean session. The kickoff is `/implement-spec <n>` with the spec's issue number (or Track key) when it has several tickets, else `/implement <n>` with the ticket's.

1. **Ask** with one `AskUserQuestion` card. Outside herdr (`HERDR_PANE_ID` unset) skip the card and use **This session** (**Subagents** for `/implement-spec`).
   - `/implement-spec` kickoff, two options: **Subagents** (Recommended: hand off here; this session owns the spec and runs each ticket in a subagent) and **New window** (a new herdr workspace holds a spec-owner agent and one tab per ticket).
   - `/implement` kickoff, two options: **This session** (Recommended: hand off here) and **New tab** (implement in a new herdr tab; this session stays open).
2. **This session** or **Subagents:** do steps 1–3 above, with the kickoff as the document's next step; after **Subagents** the kickoff is `/implement-spec <n> subagents`.
3. **New window:** follow the `spec-owner` skill's `window` steps from this session. No handoff and no handoff document: the spec holds the work.
4. **New tab:** run `bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh tab <n>-<slug> "<kickoff>"` (slug: two or three words of the ticket title) and report the tab in one line. No handoff document: the ticket holds the work.
