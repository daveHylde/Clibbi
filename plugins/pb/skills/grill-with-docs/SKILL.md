---
name: grill-with-docs
description: A relentless interview to sharpen a plan or design, which also creates docs (ADR's and glossary) as we go.
disable-model-invocation: true
---

Call the Skill tool twice, for "grilling" and "domain-modeling".

When the grilling is done, end it in one of two ways. Either way the card shows the shared understanding, so do not ask for that confirmation separately.

- The result is a change to a repo with an issue tracker set up for these skills (`docs/agents/issue-tracker.md`): run `spec-n-ticket` with the `Skill` tool.
- Anything else: ask with `AskUserQuestion` what comes next, the decisions in the question, your recommendation first. Never just stop.
