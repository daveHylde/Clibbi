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

**Waiting on the user**:
A session that goes no further until the user acts: a question or permission dialog is open, or its turn is over or broken off and nothing else is going to take it on. Not waiting: a session still working, one waiting for something else (CI, the merge train, another session, its own running job), and one that is finished.
