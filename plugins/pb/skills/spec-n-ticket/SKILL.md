---
name: spec-n-ticket
description: "Publish a spec and its tickets from the current conversation, behind one closing card. Use when the user explicitly asks for a spec with tickets, or at the end of a grill-me or grill-with-docs grilling; never on your own."
---

Planning in one step: one closing card, then a spec and its tickets, published without another stop. Follow any extra
guidance the user gave. The same holds when the conversation had no grilling.

## 1. Draft the ticket breakdown

Draft the ticket breakdown from the conversation as steps 1–3 of the `to-tickets` skill (`../to-tickets/SKILL.md`) say,
each ticket with its blockers. Publish nothing.

## 2. The closing card

Ask one `AskUserQuestion` call with two questions. Write it as if the user may see only the dialog: nothing they need
stays in the chat above it.

1. The plan. The question text holds the decisions and the planned tickets, numbered, each with what it delivers and
   its blockers, one short line per item. Options:
   - **Publish**: the spec and these tickets.
   - **Change something**: they say what.
   - **Publish nothing**.
2. Whether a human must verify the result before it merges: yes or no. Recommend yes for any UI or visual change and
   any user-facing behaviour.

On **Change something**, take what they typed, else ask what. Correct the draft and ask the whole call again: a
corrected card. On **Publish nothing**, or a dismissed card, stop: no spec and no tickets.

## 3. Publish

The answer **Publish** approves the spec, its test seams and the breakdown. Ask nothing more until both are published.

1. Run `/to-spec` with the `Skill` tool and follow it. **If it publishes no spec** (a cancel or a declined call), stop:
   create no tickets.
2. Human verification answered yes: label the spec issue `needs-human` (the flag's label in
   `docs/agents/triage-labels.md`, else `needs-human`; create it when missing, as `setup-matt-pocock-skills`'
   `triage-labels.md` shows): `<tingfinn> issue label <id> --add needs-human`, `<tingfinn>` being
   `<skill dir>/../herr-nilsson/tingfinn.sh` (`<skill dir>` is this file's folder) and `<id>` the spec's number without
   `#`, or its Track key; without the `tingfinn` plugin (exit 127), add it as the tracker doc says. Its PR then waits
   for the user's approval in a verification wizard, whatever the merge mode.
3. Run `/to-tickets` with the `Skill` tool on that spec, publishing the breakdown on the card.

**Priority stays unset.** Where the repo's issue-tracker doc declares a Priority field, set none on the spec or its
tickets: Priority is the user's call, which herr-nilsson asks for.

Done when the spec and its tickets are published. Close with the spec link and one line per ticket link, then stop:
no code and no implementation kickoff or handoff. A spec session herr-nilsson started reports the spec as its kickoff
says (`spec <ref> ready <url>` to herr-nilsson, `<ref>` being `#42` or a Track key such as `ABC-22`, which puts it on its board's `plan` for the dispatcher to start);
otherwise the user starts implementation in a session of their own.
