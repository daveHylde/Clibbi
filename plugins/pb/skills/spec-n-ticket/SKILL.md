---
name: spec-n-ticket
description: "Turn the current conversation into a published spec, then break it into tickets: /to-spec, then /to-tickets."
disable-model-invocation: true
---

Planning in one step: publish a spec from this conversation, then break that spec into tickets. Follow any extra
guidance the user gave.

## 1. Spec

Run `/to-spec` with the `Skill` tool and follow it. It is user-only, so Claude Code may block the call:
then ask the user to type `/to-spec` and follow it when they do.

**If the user cancels at the spec step** (declines, aborts, or no spec gets published), stop here. Create no tickets
and do not move on to step 2.

## 2. Tickets

Run `/to-tickets` on the spec from step 1, the same way: the `Skill` tool, or, if Claude Code blocks it, ask the user
to type `/to-tickets` and follow it.


## 3. Needs a human to verify?

Ask the user once (`AskUserQuestion`) whether the spec needs human verification before it merges: recommend yes for
any UI or visual change and any user-facing behaviour. On yes, label the spec issue `needs-human` (the flag's label in
`docs/agents/triage-labels.md`, else `needs-human`; create it when missing, as `setup-matt-pocock-skills`'
`triage-labels.md` shows): `<tingfinn> issue label <id> --add needs-human`, `<tingfinn>` being
`<skill dir>/../herr-nilsson/tingfinn.sh` (`<skill dir>` is this file's folder) and `<id>` the spec's number without
`#`, or its Track key; without the `tingfinn` plugin (exit 127), add it as the tracker doc says. Its PR then waits for the user's approval in
a verification wizard, whatever the merge mode.

**Priority stays unset.** Where the repo's issue-tracker doc declares a Priority field, set none on the spec or its
tickets: Priority is the user's call, which herr-nilsson asks for.

Done when the spec and its tickets are published. Close with the spec link and one line per ticket link, then stop:
no code and no implementation kickoff or handoff. A spec session herr-nilsson started reports the spec as its kickoff
says (`spec <ref> ready <url>` to herr-nilsson, `<ref>` being `#42` or a Track key such as `ABC-22`, which puts it on its board's `plan` for the dispatcher to start);
otherwise the user starts implementation in a session of their own.
