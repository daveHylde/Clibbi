# style: SessionStart injects the working rules, minus any rule whose markers the user's own
# CLAUDE.md / AGENTS.md (and the files they @import) already contain.

TITLES=(
  "Change repos only in a worktree on its own branch"
  "Wait only on processes you started"
  "Route all user input through the ask-user tool"
  "Report in sitrep style"
  "Dispatch subagents on the least capable tier that fits"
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

# Under pi (AI_AGENT=pi, inherited through the claude-bridge) Pibbi's core-rules carry the same rules.
test_prints_nothing_under_pi() {
  AI_AGENT=pi rules
  expect_empty "$OUT"
}

test_injects_the_rules_under_another_agent() {
  for a in claude-code claude-code_2-1-353_agent pi-mono PI; do
    AI_AGENT=$a rules
    for t in "${TITLES[@]}"; do expect_contains "$CTX" "## $t"; done
  done
}

test_includes_the_pre_edit_orientation_rule() {
  rules
  expect_contains "$CTX" "orientation before an edit (references, consumers"
  expect_contains "$CTX" "A known target or a handful of filtered reads stays inline, Bash included."
  expect_contains "$CTX" "one \`agents:Explore\` call with a combined brief stating breadth"
  [[ $CTX != *"single targeted check"* ]] || fail "rule still allows only a single targeted check"
  # The built-in Explore is another agent type: every mention names the plugin's.
  local bare=${CTX//agents:Explore/}
  [[ $bare != *Explore* ]] || fail "an Explore mention lacks the agents: prefix"
}

test_wizard_runs_are_on_sonnet() {
  rules
  expect_contains "$CTX" 'standard `model: sonnet` for tickets and wizard runs'
  expect_contains "$CTX" '`agents:Explore` lookups), standard'
}

# Finished work leaves nothing behind (#109): once, inside the worktree rule.
test_includes_the_cleanup_rule_once() {
  rules
  local r="Finished work leaves nothing behind: stop subagents (idle teammates and background agents too: TaskStop) and background processes you started, delete your temp files, remove worktrees whose branch merged or was dropped; an unshipped branch's worktree stays."
  expect_contains "$CTX" "$r"
  expect_eq "$(grep -cF 'Finished work leaves nothing behind' <<<"$CTX")" 1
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

RETRO="When your goal is done, or before a handoff, sweep once with /retro note. Process improvements (rules, docs, checks, tooling) go to a retro note, never a side PR or another issue."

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
  local c; c=$(cat "$RETRO_CMD")
  # the parts shared with Pibbi's /retro: a needs-triage issue whose body starts **Kind:**, public-safe, Kind/Seen/Big then evidence
  expect_contains "$c" "A note is a GitHub issue in \`<repo>\` labelled \`needs-triage\`"
  expect_contains "$c" "its body starting \`**Kind:**\`, which tells a note from other untriaged issues"
  ! grep -q -- '--label retro-note\|label create retro-note' "$RETRO_CMD" || fail "retro still uses the retro-note label"
  # no repo or no write access (a machine without a dotfiles repo): a local file, shared with Pibbi
  expect_contains "$c" "the note is a local file instead, \`~/.retro-notes/<folder>/<slug>.md\`"
  expect_contains "$c" "close or drop = delete the file"
  # one folder per repo, not per worktree
  expect_contains "$c" "the same from every worktree"
  expect_contains "$c" "plus every local note under \`~/.retro-notes/\`"
  ! grep -q 'daveHylde/Clibbi' "$RETRO_CMD" || fail "retro still falls back to Clibbi's repo"
  expect_contains "$c" "gh label create needs-triage -R <repo>"
  expect_contains "$c" "A note gets no other label and no Priority: issues carry only the triage flow's labels"
  expect_contains "$c" "Notes are public. Write every note as a proper issue anyone may read, whatever the repo's visibility: never a
  session id, transcript, log or home path, hostname, username, token, secret, raw command line"
  expect_contains "$c" "nor another repo's private code or data"
  expect_eq "$(sed -n 's/^  - `\*\*\([A-Za-z]*\):\*\*.*/\1/p' "$RETRO_CMD" | paste -sd' ')" "Kind Seen Big"
  for w in "gh issue list -R <repo> --label needs-triage --state open --limit 1000 --json number,title,body --jq '.[] | select(.body // \"\" | startswith(\"**Kind:**\"))" \
    "gh issue create -R <repo> --label needs-triage" "open no PR and no other issue" "## Evidence" \
    "comment \`## <YYYY-MM-DD>\` with the new public-safe evidence, then
  re-read the body and raise its \`**Seen:**\` by one"; do
    expect_contains "$c" "$w"
  done
  ! grep -q 'CLIBBI_RETRO_NOTES_DIR\|<dir>\|session8' "$RETRO_CMD" || fail "retro still names the notes dir"
  # bare /style:retro flushes this repo; all flushes every note involving you; note only by name
  expect_contains "$c" 'argument-hint: "[flush|all|note] [context]"'
  expect_contains "$c" "or \`flush\`
for this \`<repo>\` only (also when it is empty or any other word"
  expect_contains "$c" "gh search issues --label needs-triage --state open --limit 1000 --json repository,number,title,body\` finds, its body
starting \`**Kind:**\`, with \`--owner\` for you and each org in"
  # an unlabelled issue on the same snag gets the evidence instead of a duplicate note
  expect_contains "$c" "--search \"<two or three key words> in:title\""
  expect_contains "$c" "Another open issue covers it: comment the evidence there; open no note."
  # the origin remote, never gh's default (upstream in a fork); no write access falls back to Clibbi
  expect_contains "$c" 'gh repo view "$(git remote get-url origin)" --json nameWithOwner,hasIssuesEnabled,viewerPermission'
  expect_contains "$c" "Stats lines' \`repo\` is the \`name\` part alone."
  # stats are per machine, so the cutoff is; all and one repo honour each other's newer cutoff
  expect_contains "$c" "\${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-retro-last-flush"
  expect_contains "$c" "Each repo's cutoff
is the later of its line and the \`all\` line; no line in either: all."
  # merged PRs close notes; drops and duplicates close as not planned
  expect_contains "$c" "its body saying \`Fixes <owner/name>#<n>\` per note"
  expect_contains "$c" "drop closes the note \`--reason \"not planned\"\`"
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
