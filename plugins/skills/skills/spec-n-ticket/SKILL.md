---
name: spec-n-ticket
description: "Turn the current conversation into a published spec, then break it into tickets: /to-spec, then /to-tickets."
disable-model-invocation: true
---

Planning in one step: publish a spec from this conversation, then break that spec into tickets. Follow any extra
guidance the user gave.

## 1. Spec

Run `/to-spec` (matt-skills) with the `Skill` tool and follow it. It is user-only, so Claude Code may block the call:
then ask the user to type `/to-spec` and follow it when they do.

**If the user cancels at the spec step** (declines, aborts, or no spec gets published), stop here. Create no tickets
and do not move on to step 2.

## 2. Tickets

Run `/to-tickets` on the spec from step 1, the same way: the `Skill` tool, or, if Claude Code blocks it, ask the user
to type `/to-tickets` and follow it.

The context-nudge hook fires only when the user types `/to-tickets`. If you ran it through the `Skill` tool, use the
`auto-handoff` skill yourself once the tickets are published (its speccing → implementation step).

Done when the spec and its tickets are published. Close with the spec link and one line per ticket link.
