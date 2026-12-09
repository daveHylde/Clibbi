# done-gate: a `TASK DONE` final line makes the Stop hook review the task's diff. The repo's fixed command
# runs first; then light (combined-reviewer, 1 round) or full (prove-it-works + standards + spec reviewers, 2 rounds)
# reviewers are dispatched by the model and judged from their final lines in the transcript.

export CLAUDE_CONFIG_DIR=$T/claude # usage events go to $CLAUDE_CONFIG_DIR/clibbi-stats.jsonl when it exists
[ -z "${T-}" ] || mkdir -p "$CLAUDE_CONFIG_DIR" # unset while run.sh lists the tests
usage() { jq -c '[.kind, .name]' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl" 2>/dev/null | paste -sd' '; }

# A git repo in $R (default $T/repo) with one committed code file; optional .claude/done-gate.json body as $1
# and legacy .claude/verify-gate.json body as $2.
repo() {
  R=${R:-$T/repo}; mkdir -p "$R" && cd "$R" || fail "no repo dir"
  git init -q && git config user.email t@t && git config user.name t
  echo 'echo hi' >app.sh; echo '# readme' >README.md
  if [ -n "${1-}" ]; then mkdir -p .claude && printf '%s' "$1" >.claude/done-gate.json; fi
  if [ -n "${2-}" ]; then mkdir -p .claude && printf '%s' "$2" >.claude/verify-gate.json; fi
  git add -A && git commit -qm init
  : >"$T/transcript.jsonl"
}

event() { # event NAME [LAST-MESSAGE]
  jq -nc --arg e "$1" --arg c "$R" --arg t "$T/transcript.jsonl" --arg m "${2-}" \
    '{hook_event_name: $e, session_id: "s1", cwd: $c, transcript_path: $t, last_assistant_message: $m}'
}
start() { run_hook done-gate UserPromptSubmit <<<"$(event UserPromptSubmit)"; }
stop() { run_hook done-gate Stop <<<"$(event Stop "${1-All done.
TASK DONE}")"; [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"; }
reason() { jq -r '.reason // empty' <<<"$OUT"; }
blocked() { [ "$(jq -r '.decision // empty' <<<"$OUT")" = block ] || fail "expected a block, got [$OUT] [$ERR]"; }
said() { jq -r '.systemMessage // empty' <<<"$OUT"; }

# report AGENT TEXT: the model ran AGENT with the Agent tool and got TEXT back.
report() {
  local id=t$RANDOM
  jq -nc --arg id "$id" --arg a "$1" '{type: "assistant", message: {content: [{type: "tool_use", id: $id, name: "Agent",
    input: {subagent_type: $a, prompt: "review"}}]}}' >>"$T/transcript.jsonl"
  jq -nc --arg id "$id" --arg t "$2" '{type: "user", message: {content: [{type: "tool_result", tool_use_id: $id,
    content: [{type: "text", text: $t}]}]}}' >>"$T/transcript.jsonl"
}

test_session_start_explains_task_done() {
  run_hook done-gate SessionStart startup <<<'{"hook_event_name":"SessionStart"}'
  expect_contains "$(context)" "TASK DONE"
}

test_silent_without_task_done() {
  repo; start; echo 'echo bye' >app.sh
  stop "All done."; expect_empty "$OUT"
}

test_silent_without_changes() {
  repo; start
  stop; expect_empty "$OUT"
}

test_skips_docs_only_change() {
  repo '{"command": "false"}'; start; echo more >>README.md
  stop; expect_empty "$OUT"
}

test_light_pass() {
  repo; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; blocked
  expect_contains "$(reason)" "done-gate round 1 (light)"
  expect_contains "$(reason)" "combined-reviewer"
  expect_contains "$(reason)" "app.sh"
  expect_contains "$(reason)" "FINDINGS: NONE"
  report agents:combined-reviewer $'Looks right.\nFINDINGS: NONE'
  stop "Reviewer ran."; expect_contains "$(said)" "done-gate round 1: passed"
  expect_eq "$(usage)" '["verdict","passed"] ["task_done","passed"]'
  stop; expect_empty "$OUT" # task ended: nothing left to check
}

test_light_problems_hand_over_at_once() {
  repo; start; echo 'echo bye' >app.sh
  stop; blocked
  report combined-reviewer $'app.sh:1 wrong word\nFINDINGS: 1'
  stop "Reviewer ran."; expect_contains "$(said)" "problems found"
  expect_contains "$(said)" "stopping after 1 round; over to you"
}

test_missing_report_is_not_verified() {
  repo; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; blocked
  stop "Skipped it."; expect_contains "$(said)" "not verified"
  expect_eq "$(usage)" '["verdict","not verified"] ["task_done","not verified"]'
}

test_round_time_cap_is_not_verified() {
  repo; start; echo 'echo bye' >app.sh
  stop; blocked
  local f; f=$(ls "$CLAUDE_PLUGIN_DATA"/gate/s1-*.json)
  jq '.pending.started -= 301' "$f" >"$f.new" && mv "$f.new" "$f"
  report combined-reviewer 'FINDINGS: NONE'
  stop "Reviewer ran."; expect_contains "$(said)" "not verified"
}

test_quick_test_runs_on_changed_files() {
  repo '{"quickTest": "echo ran on \"$@\""}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "ran on app.sh"
}

test_failing_quick_test_is_a_problem() {
  repo '{"quickTest": "exit 3"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  report combined-reviewer 'FINDINGS: NONE'
  stop "Reviewer ran."; expect_contains "$(said)" "problems found"
}

test_command_failure_goes_back_then_not_verified() {
  repo '{"command": "echo boom; exit 1"}'; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; blocked; expect_contains "$(reason)" "failed"; expect_contains "$(reason)" "boom"
  stop "Tried."; expect_contains "$(said)" "NOT VERIFIED"
  expect_eq "$(usage)" '["verdict","problems found"] ["task_done","problems found"] ["verdict","problems found"] ["task_done","problems found"]'
}

test_command_pass_then_review() {
  repo '{"command": "true"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "already ran and passed"
}

test_invalid_config_blocks() {
  repo '{"command": 3}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "invalid"
  stop; expect_contains "$(said)" "NOT VERIFIED"
}

test_config_read_from_done_gate_json() {
  repo '{"mode": "off"}'; start; echo 'echo bye' >app.sh
  stop; expect_empty "$OUT"
}

test_legacy_verify_gate_json_is_the_fallback() {
  repo '' '{"mode": "off"}'; start; echo 'echo bye' >app.sh
  stop; expect_empty "$OUT"
}

test_done_gate_json_wins_over_legacy() {
  repo '{"command": "echo new; exit 1"}' '{"mode": "off"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "new"
}

test_repo_under_plugins_dir_is_ignored_on_start_and_stop() {
  R=$CLAUDE_CONFIG_DIR/plugins/marketplaces/clibbi; repo '{"command": "false"}'; start
  expect_empty "$OUT"; expect_empty "$(ls -A "$T/data/done-gate/gate" 2>/dev/null)" # no snapshot taken
  echo 'echo bye' >app.sh
  stop; expect_empty "$OUT"
}

test_mode_off_skips() {
  repo '{"mode": "off"}'; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; expect_empty "$OUT"
  expect_eq "$(usage)" '["task_done","gate off"]'
}

test_full_pass() {
  repo '{"mode": "full"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  for a in prove-it-works standards-reviewer spec-reviewer; do expect_contains "$(reason)" "$a"; done
  expect_contains "$(reason)" "VERDICT: PASS"
  report agents:prove-it-works 'VERDICT: PASS'
  report agents:standards-reviewer '**FINDINGS: NONE**'
  report agents:spec-reviewer 'FINDINGS: 0'
  stop "Reviewers ran."; expect_contains "$(said)" "passed"
}

test_full_problems_go_back_then_stop_after_two_rounds() {
  repo '{"mode": "full"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  report prove-it-works 'VERDICT: PASS'; report standards-reviewer 'FINDINGS: 2'; report spec-reviewer 'FINDINGS: NONE'
  stop "Reviewers ran."; blocked; expect_contains "$(reason)" "Fix the real problems"
  echo 'echo fixed' >app.sh
  stop; blocked; expect_contains "$(reason)" "done-gate round 2 (full)"
  report prove-it-works 'VERDICT: PASS'; report standards-reviewer 'FINDINGS: 1'; report spec-reviewer 'FINDINGS: NONE'
  stop "Reviewers ran."; expect_contains "$(said)" "stopping after 2 rounds; over to you"
}

test_reviewer_findings_dismissed_unchanged() {
  repo '{"mode": "full"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  report prove-it-works 'VERDICT: PASS'; report standards-reviewer 'FINDINGS: 1'; report spec-reviewer 'FINDINGS: NONE'
  stop "Reviewers ran."; blocked
  stop "That finding is wrong because X.
TASK DONE"; expect_empty "$OUT"
}

test_prove_it_works_failure_cannot_be_dismissed() {
  repo '{"mode": "full"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  report prove-it-works 'VERDICT: FAIL'; report standards-reviewer 'FINDINGS: NONE'; report spec-reviewer 'FINDINGS: NONE'
  stop "Reviewers ran."; blocked
  stop "Not fixing.
TASK DONE"; expect_contains "$(said)" "NOT VERIFIED"
}

test_not_verified_keeps_base_across_prompts() {
  repo; start; echo 'echo bye' >app.sh
  stop; blocked
  stop "Skipped it."; expect_contains "$(said)" "not verified"
  start; stop; blocked; expect_contains "$(reason)" "app.sh"
}

test_next_prompt_after_pass_starts_fresh() {
  repo; start; echo 'echo bye' >app.sh
  stop; blocked; report combined-reviewer 'FINDINGS: NONE'
  stop "Reviewer ran."; expect_contains "$(said)" "passed"
  start; stop; expect_empty "$OUT"
}

test_files_changed_during_review_rerun_the_round() {
  repo; start; echo 'echo bye' >app.sh
  stop; blocked
  report combined-reviewer 'FINDINGS: NONE'; echo 'echo later' >app.sh
  stop "Reviewer ran."; blocked; expect_contains "$(reason)" "done-gate round 1 (light)"
}

test_agent_call_without_result_keeps_other_reports() {
  repo '{"mode": "full"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  report prove-it-works 'VERDICT: PASS'
  jq -nc '{type: "assistant", message: {content: [{type: "tool_use", id: "x", name: "Agent", input: {subagent_type: "Explore"}}]}}' >>"$T/transcript.jsonl"
  report standards-reviewer 'FINDINGS: NONE'; report spec-reviewer 'FINDINGS: NONE'
  stop "Reviewers ran."; expect_contains "$(said)" "passed"
}

test_non_ascii_docs_path_skips() {
  repo; start; echo x >'notér.md'
  stop; expect_empty "$OUT"
}
