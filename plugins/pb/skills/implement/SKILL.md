---
name: implement
description: "Implement one ticket. Internal to /implement-spec: only an implementation session starts it, handing one ticket to a ticket subagent or ticket session."
disable-model-invocation: true
---

Implement the work described in the ticket. This skill is internal to `/implement-spec`: only an implementation session
(the spec's owner) starts it, to hand one ticket to a ticket subagent (default) or a ticket session. To implement a spec
or a lone ticket, use `/implement-spec` (a lone ticket is a one-ticket spec).

If the user passes a ticket reference, fetch it from the issue tracker and state its title before starting. If the reference is ambiguous, ask.

Call the Skill tool with "tdd" where possible, at pre-agreed seams.

Run typechecking regularly, single test files regularly, and the full test suite once at the end.

Once done, commit your work to the current branch.

Then end your turn with `TASK DONE`: the done gate runs the repo's check (verification). A ticket gets no code review of its own; outside a spec, `/code-review` or the ship runs the one review. Commit any fixes on top.
