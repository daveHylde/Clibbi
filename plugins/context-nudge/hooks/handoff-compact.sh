#!/bin/bash
# PreCompact: stdout becomes the compaction-summary instructions, so every compaction is a handoff.
cat <<'EOF'
Write this summary as a handoff document for a fresh agent continuing the work, not a narrative recap.
Sections:
1. Goal: what the user is ultimately trying to achieve, in their words where possible.
2. Current state: what is done, what is in progress, what is verified (tests/builds run and their result).
3. Decisions and constraints: choices made and why, approaches ruled out and why, user preferences/corrections.
4. Files: paths touched or important, one line each on why.
5. Next step: the single concrete next action, plus any open questions for the user.
6. Suggested skills: which skills the next agent should load (e.g. tdd, diagnosing-bugs, code-review).
Reference existing artifacts (specs, plans, ADRs, issues, commits, diffs) by path or URL instead of copying them.
Keep exact error messages, commands and identifiers verbatim. Redact secrets and credentials.
A kickoff line saying `started by herr-nilsson-<repo>` or `started by the dispatcher for herr-nilsson-<repo>` stays
verbatim in Goal: it names who this session reports to.
EOF
