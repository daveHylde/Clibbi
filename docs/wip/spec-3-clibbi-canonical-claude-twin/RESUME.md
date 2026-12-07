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
- Done 2026-12-07: #10 (`skills` 0.2.0: `context7-mcp` skill from Pibbi main, `/skills:ship-fix` from the private config,
  unchanged; private grep clean). #23 partial: drift sync landed (context-nudge 0.2.0 150k soft/re-arm, statusline 0.1.2
  yellow at 150k, style 0.2.0 grill rule in the ask-user rule; style test `relative_cwd` now runs from $T).
- Done 2026-12-07: #8 (context-nudge 0.3.0: `hooks/handoff-pickup.sh` SessionStart matcher `clear`; skill writes
  `${CLAUDE_PLUGIN_DATA}/handoffs/<ts>.md`, first line `Project: <cwd>`; newest same-project doc <60 min injected once,
  renamed `.md.used`). Decisions (no user asked): project match on exact cwd header line; 1 h freshness, fixed, no option;
  consumed docs renamed, not deleted.
- Done 2026-12-07: #9 (sitrep 0.4.0: `ui.render` AskUserQuestion wraps the engine dialog in a card, dim rule full
  width + icon/center padding; feasibility on the issue). Decisions (no user asked): wrap, don't redraw (engine owns
  answering; rewrites may only relabel); no Box borders in mods, so the rule is a Text row; desktop rule 78 cells;
  backfilled sitrep CHANGELOG 0.2.0/0.3.0.
- Done 2026-12-07: #14 (sitrep 0.5.0: `/sitrep:setup` command + `setup/setup.sh plan|apply visuals`; tests
  `tests/sitrep-setup.test.sh`, stub `claude` on PATH logging calls, temp HOME; run.sh harness suffices, no bats).
  Decisions (no user asked): failed install → report names, exit 1, settings untouched; settings rewritten via jq
  (2-space reformat; diff compares jq-normalised old vs new); invalid settings JSON → abort, nothing changed; command
  already offers "Full workflow" (script rejects `full` until #15); no `.bak` when settings.json didn't exist.
  Pre-existing validate warning: TS2741 in sitrep tests line 189 (from #9), not fixed.
- Done 2026-12-07: #15 (sitrep 0.6.0: `setup.sh plan|apply full` installs all 7 marketplace plugins, writes
  `autoCompactWindow: 250000`; test diffs the full list against marketplace.json; README leads with
  install sitrep → `/sitrep:setup`, manual path below as "Manual install (advanced)"). Decisions (no user asked):
  full list hard-coded in setup.sh (spec says hard-coded; drift test guards it), order = manifest order;
  full mode overwrites any existing `autoCompactWindow` with 250000 (shown in the diff before confirm);
  visuals leaves `autoCompactWindow` untouched (downgrade removal is #16).
- Done 2026-12-07: #16 (sitrep 0.7.0: setup converges; plan prints `Install`/`Uninstall (user scope)` lines,
  `none` when empty; apply diffs against `claude plugin list --json`). Decisions (no user asked): "installed" =
  user-scope `@clibbi` entries only (project-scope and other marketplaces ignored); downgrade uninstalls every
  user-scope Clibbi plugin outside the mode, default data handling (no `--keep-data`); install/uninstall failure →
  names reported, exit 1, settings untouched; marketplace add only when something is installed; same-mode no-op
  prints "nothing to change", no reload line; plan now calls `claude plugin list` (read-only).
- Done 2026-12-07: #17 (sitrep 0.8.0: setup doctor; also #23's "setup doctor" slice; #13 closes with it). Decisions
  (no user asked): without jq, both plugins and settings wait (plugin list parsing needs jq too); brew apply runs
  `brew install jq` then stops with "rerun /sitrep:setup" (user never confirmed a diff), exit 0; pacman/apt/none →
  plan and apply exit 1, nothing run; detection order brew, pacman, apt; Nerd Font notice printed by every plan;
  gh/wt/node reported (info only, non-blocking) in full mode plan only; tests hide tools via a /usr/bin symlink copy.
- Done 2026-12-07: #23 slice (skills 0.3.0: `spec-branch`, `autoship`, `catch` from Pibbi ed285d1; test
  `tests/skills.test.sh` checks names, user-only frontmatter, no Pi tool names/paths). Decisions (no user asked):
  spec-branch verbatim; autoship local override `.claude/skills/autoship/SKILL.md`, verify-gate step = end turn with
  `TASK DONE` (Stop-hook gate, plugin still to come), `pr` skill "when one is installed"; catch uses AskUserQuestion,
  background Explore via Agent tool, and reads to-spec/to-tickets SKILL.md when the Skill tool refuses user-only skills.
- Done 2026-12-07: #23 slice (agents 0.2.0: `light-reviewer` from Pibbi `agents/LightReviewer.md`; test
  `tests/agents.test.sh` checks name = filename for every agent, light-reviewer read-only). Decisions (no user asked):
  body verbatim bar "bash" → "Bash"; tools Read, Grep, Glob, Bash, LSP (Pibbi's read/bash/grep/find/ls/lsp); effort low,
  color orange; name kebab-case like the other agents.
- Done 2026-12-07: #23 slice (verify-gate 0.1.0, new plugin; sitrep 0.8.1 full setup installs it; tests
  `tests/verify-gate.test.sh`). Decisions (no user asked): one config file `.claude/verify-gate.json` `{mode, command,
  quickTest}`, all optional, mode light default (Pibbi keeps mode in settings.json); a Stop hook can't spawn agents, so
  the gate blocks Stop with reviewer prompts and judges the Agent tool results after the block's transcript line at the
  next Stop; docs/lockfile-only diffs skip the whole gate (acceptance "skip-on-docs"; dotfiles behaviour); fixed
  `command` runs in light and full before the review (Pibbi runs it only in full), failure back to the model, 2nd
  consecutive failure → NOT VERIFIED; time cap = elapsed since the block > 5/10 min → not verified; SessionStart
  context teaches `TASK DONE` (Pibbi's task_done guidance); no `/verify` command, no verify_gate tool, no
  ff/merge base adjustment, single repo (hook cwd); usage events wait for the usage-stats slice.
- Done 2026-12-07: #23 slice (usage-stats 0.1.0, new plugin; verify-gate 0.2.0 reports verdict/task_done; sitrep 0.8.2
  full setup installs it; tests `tests/usage-stats.test.sh`). Decisions (no user asked): file
  `${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-stats.jsonl` (shared, so verify-gate can append; SessionStart creates it and
  verify-gate writes only when it exists = opt-in); command is `/usage-stats:stats` (plain `/stats` is built in);
  report = one line per Pibbi kind (top 10 names), outcomes per session, general-purpose >3 writes; Pibbi's zero-use
  and last-used inventory lines dropped (no hook can list installed skills/tools/commands); skill names kept as the
  Skill tool gives them (`plugin:skill`); `/name` prompts all count as `command`; compaction name = PreCompact trigger;
  handoff = Write of `context-nudge*/handoffs/*.md`; subagent_writes counts Edit/Write/MultiEdit/NotebookEdit in the
  SubagentStop transcript; verify-gate verdicts: command failure, bad config, round problems and a still-failing
  Verifier → problems found; missing report, time cap, invalid config twice → not verified; dismissed findings
  closed unchanged → task_done "no diff" (Pibbi parity: nothing unchecked left). `days` capped at 5 digits.
- Done 2026-12-07: #7 (parity CI `ci/check-pibbi-parity.sh [pibbi-dir]`, CI step; style 0.3.0, context-nudge 0.3.1;
  tests `tests/pibbi-parity.test.sh`, clone Pibbi main or use `$PIBBI_DIR`). #23 closes with it. Decisions (no user
  asked): Pibbi main had rewritten the rules (#87, after #39), so Pibbi is now the source and Clibbi copies its 9 rules
  (adds human-steps; smallest-change marker changed); harness names mapped by `ci/pibbi-tool-names.sed` (ask-user call
  + "(AskUserQuestion)", `/skill:grill-me`→`/grill-me`, PascalCase agents→kebab, thinking/provider dropped); rules
  compared as jq-sorted JSON of id/title/markers/body lines (Pibbi's `tag` ignored); Rules parsed by cutting the
  CORE_RULES literal out of core-rules.ts and evaluating it in node; nudge = Pibbi SOFT/HANDOFF/STEP/COMPACT_AT vs
  literals in context-nudge.sh (now named vars), statusline.sh and setup.sh; Matt pin scoped to Pibbi's
  "## Matt Pocock's skills" heading; delta = lines after "<X> adds, before the skill's first step:"; drift exits 1,
  fetch failure exits 2; tests hit the network (clone per test, ~7 s).
- Supervisor mandate 2026-12-07: one ticket per turn-chain, no user questions; log decisions here; end with
  `TICKET DONE #<n>`. Don't merge PR #12.
- Decisions: #10 lands in `skills` (both are general-purpose). #23: all build slices done; its parity-CI criterion
  lands with #7.
- Frontier: none for agents. #11 (local-path marketplace) relabelled `ready-for-human` 2026-12-07 with a checklist
  comment. Decision (no user asked): blocked on merging PR #12 (main lacks style, matt-skills, verify-gate, usage-stats;
  worktree path dies after merge) and it rewrites live stowed config shared by all sessions; needs a fresh-session check.
- Next step: user merges PR #12, then works #11's checklist; next agent session runs the full suite + plugin validate.
- Notes:
  - Spec #3 amended 2026-12-07 (see its last section). User wants all open tickets implemented. Its README skillOverrides line is moot: plugin skills ignore skillOverrides (see below).
  - Rebased onto main 2026-12-07.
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
