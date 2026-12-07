---
name: auto-handoff
description: Move the work to a clean session when a context-budget notice says so (soft from 150k, firm from 175k), or start implementing once /to-tickets has published tickets. Use on such a notice, after /to-tickets, when the user says "auto-handoff", "context is getting big" or "start fresh", or at a natural break in a long session.
allowed-tools: Bash(bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh *)
---

Long sessions degrade as context grows. Handing off is the main flow; compaction at 250k is only the fallback. Past 150k, hand off at the next natural break; past 175k, hand off as soon as the step in progress is done. The nudge repeats every 25k until you do.

**Marathon.** The user can switch this whole flow off for a session with `/marathon`: no nudges, and no compaction until the window is (nearly) full. Only the user can switch it; without it, these steps apply.

1. **Pick the moment.** Finish the step in progress (an edit with its check, a running command). Do not hand off mid-change or with a failing check you have not recorded. The switch ends this session, with its running background agents, workflows and shells, so wait for them and carry their results into the document. If you cannot wait, list what was dropped so the next session can rerun it.
2. **Don't ask.** Handing off is the default: go straight to step 3. Stay in this session only if the user has said to keep going here, or no user is present (then mention the size in the final output).
3. **Write the handoff document** to `${CLAUDE_PLUGIN_DATA}/handoffs/<YYYYMMDD-HHMMSS>.md` (create the directory), not the workspace. Its first line is exactly `Project: <absolute primary working directory>`; the `/clear` pickup matches on it. Sections:
   1. Goal: what the user is ultimately trying to achieve, in their words where possible.
   2. Current state: what is done, in progress, and verified (checks run and their result).
   3. Decisions and constraints: choices made and why, approaches ruled out, user corrections.
   4. Files: paths touched or important, one line each.
   5. Next step: the single concrete next action, plus open user decisions.
   6. Suggested skills for the next session.

   Reference specs, plans, issues, commits and diffs by path or URL instead of copying them. Keep exact errors, commands and identifiers verbatim. Redact secrets and personal data.
4. **Switch.** Run `bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh here "Continue from the handoff document."` and end your response; write nothing after the tool result. Once the turn ends, the script runs `/clear` in this herdr pane (the new session loads the newest handoff document for this project written in the last hour) and submits the kickoff, with no input from the user.
   If it reports that it is not inside herdr, end your response with one line telling the user to run `/clear`, with the absolute doc path on that line for a manual pickup (`Read the handoff document at <path> and continue the work it describes.`). Nothing after it.

## Speccing → implementation

When `/to-tickets` has published its tickets, speccing is done; implementation starts in a clean session. The kickoff is `/implement <n>` for a single ticket, or `/implement-spec <n>` (the spec's issue) for a spec with several tickets.

1. **Ask** with one `AskUserQuestion` card, two options: **This session** (Recommended: hand off here) and **New tab** (implement in a new herdr tab; this session stays open). Outside herdr (`HERDR_ENV` unset) skip the card and use **This session**.
2. **This session:** write the handoff document as in step 3 above, with the kickoff as its next step, then run `bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh here "<kickoff>"` and end your response. Outside herdr, end with one line: run `/clear`, then `<kickoff>`.
3. **New tab:** run `bash ${CLAUDE_PLUGIN_ROOT}/hooks/handoff-switch.sh tab <n>-<slug> "<kickoff>"` (slug: two or three words of the ticket title) and report the tab in one line. No handoff document: the ticket holds the work.
