# style: SessionStart injects the working rules, minus any rule whose markers the user's own
# CLAUDE.md / AGENTS.md (and the files they @import) already contain.

TITLES=(
  "Change repos only in a worktree on its own branch"
  "Wait only on processes you started"
  "Route all user input through the ask-user tool"
  "Report in sitrep style"
  "Dispatch subagents with no model override"
  "Main thread writes; subagents read and review"
  "One slice per session"
  "Manual steps go in ready-for-human issues"
  "Smallest complete change"
)

# rules: start a session in $T/proj/sub with HOME=$T/home; sets CTX.
rules() {
  export HOME="$T/home"; unset CLAUDE_CONFIG_DIR
  mkdir -p "$HOME/.claude" "$T/proj/sub"
  run_hook style SessionStart <<<"$(jq -nc --arg cwd "$T/proj/sub" \
    '{hook_event_name: "SessionStart", source: "startup", session_id: "s1", cwd: $cwd}')"
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
  CTX=$(context)
}

test_injects_every_rule_under_10000_chars() {
  rules
  for t in "${TITLES[@]}"; do expect_contains "$CTX" "## $t"; done
  expect_eq "$(jq -r .hookSpecificOutput.hookEventName <<<"$OUT")" SessionStart
  [ "${#CTX}" -lt 10000 ] || fail "context is ${#CTX} chars"
}

test_includes_the_pre_edit_orientation_rule() {
  rules
  expect_contains "$CTX" "orientation before an edit (references, consumers"
  expect_contains "$CTX" "one Explore call with a combined brief"
}

test_skips_a_rule_the_user_claude_md_has() {
  mkdir -p "$T/home/.claude"
  printf '# Mine\n\nWait  only on\nprocesses YOU started.\n' >"$T/home/.claude/CLAUDE.md"
  rules
  [[ "$CTX" != *"Wait only on processes you started"* ]] || fail "process rule still injected"
  expect_contains "$CTX" "## Smallest complete change"
}

test_skips_a_rule_found_through_an_import() {
  mkdir -p "$T/home/.claude" "$T/home/.agents"
  echo '@~/.agents/AGENTS.md' >"$T/home/.claude/CLAUDE.md"
  echo '- Finish every caller, test and fixture the change breaks.' >"$T/home/.agents/AGENTS.md"
  rules
  [[ "$CTX" != *"Smallest complete change"* ]] || fail "smallest-change rule still injected"
  expect_contains "$CTX" "## One slice per session"
}

test_skips_a_rule_from_a_project_agents_md_above_cwd() {
  mkdir -p "$T/proj"
  echo 'Use `one slice per session`.' >"$T/proj/AGENTS.md"
  rules
  [[ "$CTX" != *"## One slice per session"* ]] || fail "one-slice rule still injected"
  expect_contains "$CTX" "## Report in sitrep style"
}

test_prints_nothing_when_every_rule_is_skipped() {
  mkdir -p "$T/home/.claude"
  jq -r '.[].markers[0]' "$REPO/plugins/style/rules.json" >"$T/home/.claude/CLAUDE.md"
  rules
  expect_empty "$OUT"
}

test_skips_a_rule_from_a_user_rules_file() {
  mkdir -p "$T/home/.claude/rules"
  echo 'Finish every  caller, test and fixture the change breaks.' >"$T/home/.claude/rules/change.md"
  rules
  [[ "$CTX" != *"## Smallest complete change"* ]] || fail "smallest-change rule still injected"
}

test_reads_a_claude_md_over_the_argv_limit() {
  mkdir -p "$T/home/.claude"
  { head -c 300000 /dev/zero | tr '\0' 'x'; echo; echo 'One slice per session'; } >"$T/home/.claude/CLAUDE.md"
  rules
  [[ "$CTX" != *"## One slice per session"* ]] || fail "one-slice rule still injected"
  expect_contains "$CTX" "## Smallest complete change"
}

test_relative_cwd_terminates() {
  export HOME="$T/home"; mkdir -p "$HOME"
  # From $T: run from the repo, the walk up would reach the real ~/.claude/CLAUDE.md.
  cd "$T" || fail "cd $T"
  run_hook style SessionStart <<<'{"hook_event_name": "SessionStart", "cwd": "rel/dir"}'
  cd - >/dev/null || fail "cd back"
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
  expect_contains "$(context)" "## One slice per session"
}

test_leaves_code_review_to_the_done_gate() {
  rules
  expect_contains "$CTX" "Run the repo's checks while working; leave code review to the done gate at task done and ship."
  [[ "$CTX" != *"After code changes →"* ]] || fail "old reviewer rule still injected"
}

RETRO="When your goal is done, or before a handoff, sweep once with /retro note. Process improvements (rules, docs, checks, tooling) go to a retro note, never an issue or a side PR."

test_retro_notes_rule_is_off_by_default() {
  unset CLIBBI_RETRO_NOTES; rules
  [[ "$CTX" != *"/retro note"* ]] || fail "retro-notes rule injected without CLIBBI_RETRO_NOTES=1"
  CLIBBI_RETRO_NOTES=0 rules
  [[ "$CTX" != *"/retro note"* ]] || fail "retro-notes rule injected with CLIBBI_RETRO_NOTES=0"
}

test_retro_notes_rule_ships_with_the_env_setting() {
  CLIBBI_RETRO_NOTES=1 rules
  expect_contains "$CTX" "## Sweep retro notes once with /retro note (opt-in)"
  expect_contains "$CTX" "$RETRO"
}

RETRO_CMD="$REPO/plugins/style/commands/retro.md"

test_retro_command_has_note_and_flush() {
  [ -f "$RETRO_CMD" ] || fail "missing commands/retro.md"
  grep -qx '## note' "$RETRO_CMD" || fail "retro has no note mode"
  grep -qx '## flush' "$RETRO_CMD" || fail "retro has no flush mode"
  expect_contains "$(cat "$RETRO_CMD")" "<dir>/<repo>/<date>-<session>-<slug>.md"
  expect_contains "$(cat "$RETRO_CMD")" "CLIBBI_RETRO_NOTES_DIR"
  expect_contains "$(cat "$RETRO_CMD")" "- \`title\`: one line"
  expect_contains "$(cat "$RETRO_CMD")" "- \`seen\`: how many times"
  # the parts shared with Pibbi's /retro
  local c; c=$(cat "$RETRO_CMD")
  for k in title kind big seen session evidence status pr; do grep -qn "^  - \`$k\`" "$RETRO_CMD" || fail "no $k key"; done
  expect_eq "$(sed -n 's/^  - `\([a-z]*\)`:.*/\1/p' "$RETRO_CMD" | grep -xE 'title|kind|big|seen|session|evidence|status|pr' | paste -sd' ')" \
    "title kind big seen session evidence status pr"
  for w in "rev-parse --show-prefix" "pull --rebase --autostash" "git push origin HEAD:main" "git reset --keep origin/main" \
    "<mode>: <repo>: <title or summary>" "<dir>/.last-flush" "<dir>/<repo>/.last-flush" "pi <ISO-8601>" "claude <ISO-8601>"; do
    expect_contains "$c" "$w"
  done
  # bare /style:retro flushes this repo; all flushes every repo; note only by name
  expect_contains "$c" 'argument-hint: "[flush|all|note] [context]"'
  expect_contains "$c" "or \`flush\`
for this \`<repo>\` only (also when it is empty or any other word"
  # all honours a one-repo flush's newer cutoff, so dropped findings never come back
  expect_contains "$c" "Each repo's cutoff is the
later \`claude\` timestamp of \`<dir>/<repo>/.last-flush\` and \`<dir>/.last-flush\`"
  expect_contains "$c" "\`all\` commits as \`flush: all: <summary>\`"
  # note must stay model-invocable so the opt-in rule can drive it
  ! grep -q '^disable-model-invocation: true' "$RETRO_CMD" || fail "retro note is not model-invocable"
}

test_retro_summary_prints_the_session_friction() {
  local f=$T/claude/clibbi-stats.jsonl; mkdir -p "$T/claude"
  ev() { jq -nc --arg s "$1" --arg k "$2" --arg n "$3" --arg d "${4-}" '{ts: "t", session: $s, kind: $k, name: $n} + (if $d == "" then {} else {detail: $d} end)' >>"$f"; }
  ev s1 verdict passed; ev s1 verdict "problems found"; ev s1 verdict passed; ev s2 verdict "not verified"
  for _ in 1 2 3; do ev s1 tool_error Bash "bun test"; done
  ev s1 tool_error Bash ls; ev s1 tool_error Edit /a.ts; ev s1 tool_error Edit /a.ts; ev s2 tool_error Bash "bun test"
  ev s1 tool_error Bash; ev s1 tool_error Bash; ev s1 tool_error Bash; echo '{"ts": "t", "sess' >>"$f"
  ev s1 compaction auto; ev s1 tool Bash
  OUT=$(CLAUDE_CONFIG_DIR=$T/claude bash "$REPO/plugins/style/retro-summary.sh" s1)
  expect_eq "$OUT" "Friction summary, session s1
Gate verdicts: passed → problems found → passed
Tool errors: Bash 7, Edit 2
Failing 3+ times: Bash 3× \`bun test\`
Compactions: 1
Handoffs: 0"
}

test_retro_summary_without_stats_prints_none() {
  OUT=$(CLAUDE_CONFIG_DIR=$T/none bash "$REPO/plugins/style/retro-summary.sh" s9)
  expect_eq "$OUT" "Friction summary, session s9
Gate verdicts: none
Tool errors: none
Failing 3+ times: none
Compactions: 0
Handoffs: 0"
}

test_retro_note_runs_the_summary_first() {
  expect_contains "$(cat "$RETRO_CMD")" 'bash "${CLAUDE_PLUGIN_ROOT}/retro-summary.sh" "${CLAUDE_SESSION_ID}"'
  expect_contains "$(cat "$RETRO_CMD")" "Never copy raw command detail into a note beyond what the summary shows."
}

test_nothing_flushes_automatically() {
  expect_contains "$(cat "$RETRO_CMD")" "Flush is user-invoked only"
  local hits
  hits=$(grep -rn 'retro flush' "$REPO"/plugins/*/hooks "$REPO/plugins/style/rules.json" || true)
  expect_empty "$hits"
}

test_retro_skill_stays_beside_the_command() {
  [ -f "$REPO/plugins/pb/skills/retro/SKILL.md" ] || fail "pb retro skill missing"
}
