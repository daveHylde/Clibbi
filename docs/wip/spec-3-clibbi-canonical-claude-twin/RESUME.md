# spec/3-clibbi-canonical-claude-twin

- Issue: https://github.com/daveHylde/Clibbi/issues/3 (spec) — the source of truth for scope.
- Worktree: ~/repos/Clibbi.spec-3-clibbi-canonical-claude-twin; work only there.
- Flow: spec-branch skill. One ticket per session, landed as one commit with a `Ticket: #<n>` trailer on
  this branch; draft spec PR to main carries the checklist and Closes lines.
- Done: #4 (hook test runner `tests/run.sh` + `tests/lib.sh`, CI `.github/workflows/ci.yml`,
  `ci/check-private.sh`, per-plugin CHANGELOG.md + semver rule in README). #5 (`style` plugin:
  `rules.json` + `hooks/style.sh` marker skip; PR #2 closed as replaced). #6 (`matt-skills`: verbatim
  snapshot at Pibbi's pin, `ci/check-matt-skills.sh` diffs it against upstream; `/work-ticket` and
  `/work-spec` commands carry Pibbi's /implement delta under new names so they don't shadow the skills).
- Frontier: #7 (Pibbi#39 unblocked), #8 (/clear pickup), #9 (sitrep
  ask-user card), #10 (context7-mcp, ship-fix), #23 (remaining Pibbi features: drift sync, verify-gate, usage-stats, light-reviewer, spec-branch/autoship/catch, setup doctor, wider parity; large, may span sessions; blocked only by #4, done). #7: Pibbi drops its tier/profile lines or #7 ignores them; its parity check also compares the Matt pin (`plugins/matt-skills/THIRD-PARTY.md`) and the work-ticket/work-spec delta against Pibbi's `prompts/implement*.md` (compare the delta bullets only; descriptions, the skill-path line and `disable-model-invocation` differ on purpose). #11 last.
- Next step: pick one frontier ticket; add hook tests via `tests/<plugin>.test.sh` using `run_hook`.
- Notes:
  - Spec #3 amended 2026-12-07 (see its last section). User wants all open tickets implemented. Its README skillOverrides line is moot: plugin skills ignore skillOverrides (see below).
  - Rebased onto main 2026-12-07; sitrep CHANGELOG lacks main's 0.2.0/0.3.0 entries.
  - Scope additions in ticket comments: #6 ships a Claude wrapper with Pibbi's /implement and
    /implement-spec delta (daveHylde/Pibbi#40); #7 also compares that delta. Never reference the
    deleted `kickoff` skill.
  - `PRIVATE_PATTERNS` repo secret (newline-separated regexes of private names) feeds the private grep;
    without it only emails and home paths are checked.
  - Claude Code ignores `skillOverrides` for plugin skills; #6's README documents that instead of a snippet
    (issue criterion reworded).
  - Plugin commands expand `${CLAUDE_PLUGIN_ROOT}`; plugin.json `skills` takes a list of dirs (nested suites).
  - Every plugin change bumps its version and adds a CHANGELOG entry.

Update this file at every stopping point; delete it in the commit that finishes the work.
