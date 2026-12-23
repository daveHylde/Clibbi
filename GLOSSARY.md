# Glossary

Clibbi's domain terms. Docs, skills and agents use these words in these senses only; "verify" never refers to an LLM.

**Check**:
The repo's own deterministic command (tests, lint, type-check, build), configured per repo as `check`. It passes or fails by exit code.

**Verification**:
Running the repo's check and judging it by exit code only. Runs on a `TASK DONE` line and on `/verify`. Never an agent.

**Code review**:
LLM reviewers (`combined-reviewer`, or `standards-reviewer` and `spec-reviewer`) plus, when configured, prove it works. Once per branch, triggered by a `CODE REVIEW` line.

**Prove it works**:
Running the real thing (or following the repo's named proveItWorks skill) to show a change works, done by the `prove-it-works` agent. Ends with `VERDICT: PASS` or `VERDICT: FAIL`.

**Done gate**:
The plugin that runs verification and code review when a task ends.
_Avoid_: verify gate (its former name)

**Board**:
One list of a repo's issues grouped by priority, one row per issue.

**Track**:
Itf.Track, a self-hosted issue tracker with queues and keys such as `ABC-22`.

**Queue**:
A named set of issues on Track, whose name starts their keys (`ABC` in `ABC-22`).

**Issue reference**:
What names one issue: a GitHub number or a Track key.

**Status**:
How far an issue has come. Lowest to highest: `backlog`, `todo`, `in_progress`, `review`, `ready_deploy`, `done`; `wont_do` ends an issue without doing it.

**Priority**:
How much an issue matters: `critical`, `high`, `medium`, `low`, or none.
