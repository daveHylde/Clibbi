# Glossary

Clibbi's domain terms. Docs, skills and agents use these words in these senses only; "verify" never refers to an LLM.

**Check**:
The repo's own deterministic command (tests, lint, type-check, build), configured per repo as `check`. It passes or fails by exit code.

**Verification**:
Running the repo's check and judging it by exit code only. Runs on a `TASK DONE` line and on `/verify`. Never an agent.

**Code review**:
LLM reviewers (`combined-reviewer`, or `standards-reviewer` and `spec-reviewer`) plus, when configured, prove it works. Triggered by a `CODE REVIEW` line. Once per branch, except that more than `rereviewLines` (default 150) lines of non-test code changed since the reviewed tree get another, of that follow-up.

**Prove it works**:
Running the real thing (or following the repo's named proveItWorks skill) to show a change works, done by the `prove-it-works` agent. Ends with `VERDICT: PASS` or `VERDICT: FAIL`.

**Done gate**:
The plugin that runs verification and code review when a task ends.
_Avoid_: verify gate (its former name)

**Waiting on the user**:
A session that goes no further until the user acts: a question or permission dialog is open, or its turn is over or broken off and nothing else is going to take it on. Not waiting: a session still working, one waiting for something else (CI, the merge train, another session, its own running job), and one that is finished.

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

**Slot**:
The right to one of a limited number of places on a machine. Work without a free slot waits.
_Avoid_: Slice, capacity, headroom

**Spec slot**:
A slot held by a spec while its session or one of its subagents works, and for 2 minutes after the last of them stopped or after it was claimed. A spec that wakes without starting a subagent takes none.
_Avoid_: Session limit

**Agent slot**:
A slot held by one working agent, a main session or a subagent. An idle agent holds none.
_Avoid_: Agent slice, worker

**Heavy slot**:
A slot held by one heavy job.
_Avoid_: Heavy slice

**Heavy job**:
A command that uses a large part of the machine, such as a full test run or build.

**Machine file**:
The numbers of one machine: its slots of each type and its limit on unfinished specs.

**Unfinished spec**:
A spec that has started and whose pull request is neither merged nor closed, whether it holds a spec slot or waits.
_Avoid_: Running spec, active spec

**Lend**:
What a session does with its agent slot when it waits for its subagents: the first of them uses it.

**Reserved slot**:
The agent slot that belongs to a herr-nilsson alone, outside the machine's number.
