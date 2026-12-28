# done-gate: a `TASK DONE` final line makes the Stop hook run verification: the repo's check, on the task's changed
# code files. No reviewer runs on TASK DONE. `done-gate.sh verify` (the /verify command) runs the check any time.

unset "${!DONE_GATE_@}" # the caller's limits would win over the configs under test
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
  jq -nc --arg e "$1" --arg s "${SID:-s1}" --arg c "$R" --arg t "$T/transcript.jsonl" --arg m "${2-}" \
    '{hook_event_name: $e, session_id: $s, cwd: $c, transcript_path: $t, last_assistant_message: $m}'
}
start() { run_hook done-gate UserPromptSubmit <<<"$(event UserPromptSubmit)"; }
stop() { run_hook done-gate Stop <<<"$(event Stop "${1-All done.
TASK DONE}")"; [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"; }
reason() { jq -r '.reason // empty' <<<"$OUT"; }
blocked() { [ "$(jq -r '.decision // empty' <<<"$OUT")" = block ] || fail "expected a block, got [$OUT] [$ERR]"; }
said() { jq -r '.systemMessage // empty' <<<"$OUT"; }

log_path() { sed -n 's/.*Full output: \([^ ]*\.log\).*/\1/p' <<<"$1" | head -n1; }
# A bare "origin" whose main has COMMIT_CONFIG committed as .claude/done-gate.json; $R clones it onto branch work.
forked() {
  mkdir -p "$T/seed" && cd "$T/seed" && git init -q -b main && git config user.email t@t && git config user.name t
  echo 'echo hi' >app.sh; mkdir -p .claude; printf '%s' "$1" >.claude/done-gate.json
  git add -A && git commit -qm init && git clone -q --bare . "$T/origin.git"
  R=$T/repo; git clone -q "$T/origin.git" "$R" && cd "$R" && git config user.email t@t && git config user.name t
  git checkout -qb work; : >"$T/transcript.jsonl"
}

test_session_start_explains_task_done() {
  run_hook done-gate SessionStart startup <<<'{"hook_event_name":"SessionStart"}'
  expect_contains "$(context)" "TASK DONE"
  expect_contains "$(context)" "verification"
  expect_contains "$(context)" "/verify"
}

test_session_start_is_silent_under_pi() {
  AI_AGENT=pi run_hook done-gate SessionStart startup <<<'{"hook_event_name":"SessionStart"}'
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
  expect_empty "$OUT"
}

test_session_start_explains_under_another_agent() {
  for a in "" claude-code claude-code_2-1-353_agent pi-mono; do
    AI_AGENT=$a run_hook done-gate SessionStart startup <<<'{"hook_event_name":"SessionStart"}'
    expect_contains "$(context)" "TASK DONE"
  done
  run_hook done-gate SessionStart startup <<<'{"hook_event_name":"SessionStart"}'
  expect_contains "$(context)" "CODE REVIEW"
}

test_silent_without_task_done() {
  repo '{"check": "false"}'; start; echo 'echo bye' >app.sh
  stop "All done."; expect_empty "$OUT"
}

test_silent_without_changes() {
  repo '{"check": "false"}'; start
  stop; expect_empty "$OUT"
}

test_task_done_runs_only_the_check() {
  repo '{"check": "echo checked"}'; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; expect_eq "$(jq -r '.decision // "none"' <<<"$OUT")" none
  expect_eq "$(said | wc -l)" 1
  expect_contains "$(said)" "verified"
  [[ "$OUT" != *reviewer* ]] || fail "asked for a reviewer: $OUT"
  expect_eq "$(usage)" '["verdict","passed"] ["task_done","passed"]'
  stop; expect_empty "$OUT" # task ended: nothing left to check
}

test_failing_check_shows_tail_and_log_path() {
  repo '{"check": "head -c 3000 /dev/zero | tr \"\\0\" a; echo END; exit 1"}'; start; echo 'echo bye' >app.sh
  : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; blocked; expect_contains "$(reason)" "check failed"; expect_contains "$(reason)" "END"
  local log
  log=$(log_path "$(reason)"); [ -f "$log" ] || fail "no log at [$log]"
  expect_eq "$(wc -c <"$log")" 3004
  expect_eq "$(reason | sed -n '/^Last output:$/,$p' | tail -n +2 | tr -d '\n' | wc -c)" 1499 # 1500 minus the final newline
  expect_eq "$(reason | sed -n '/^Last output:$/,$p' | tail -n +2 | tr -cd a | wc -c)" 1496
  expect_eq "$(usage)" '["verdict","problems found"] ["task_done","problems found"]'
}

test_failing_check_cannot_be_dismissed() {
  repo '{"check": "exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  stop "The check is wrong, ignoring it.
TASK DONE"; blocked; expect_contains "$(reason)" "round 2 of 3"
}

test_failing_check_blocks_even_without_task_done() {
  repo '{"check": "exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  stop "Giving up quietly."; blocked
}

test_fixed_check_passes() {
  repo '{"check": "grep -q fixed app.sh"}'; start; echo 'echo bye' >app.sh
  stop; blocked
  echo 'echo fixed' >app.sh
  stop; expect_contains "$(said)" "verified"
}

test_three_failed_rounds_hand_over() {
  repo '{"check": "exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; stop; blocked
  stop; expect_contains "$(said)" "over to you"
  stop "Done talking."; expect_empty "$OUT"
}

test_fail_counter_is_per_repo() {
  R=$T/a; repo '{"check": "grep -q ok app.sh"}'; start; echo 'echo bye' >app.sh; stop; blocked; stop; blocked
  R=$T/b; repo '{"check": "true"}'; start; echo 'echo bye' >app.sh; stop; expect_contains "$(said)" "verified"
  R=$T/a; cd "$R"; stop; expect_contains "$(said)" "over to you" # b's pass did not reset a's count
}

test_fail_counter_is_shared_across_sessions() {
  repo '{"check": "exit 1"}'; start; echo 'echo bye' >app.sh; stop; blocked; stop; blocked
  run_hook done-gate Stop <<<"$(jq -nc --arg c "$R" '{session_id: "s2", cwd: $c, last_assistant_message: "TASK DONE"}')"
  expect_contains "$(said)" "over to you"
}

test_pass_on_same_tree_is_remembered() {
  local s2; s2=$(jq -nc --arg c "$T/repo" '{session_id: "s2", cwd: $c, last_assistant_message: "TASK DONE"}')
  repo "{\"check\": \"echo run >>$T/runs\"}"; start; run_hook done-gate UserPromptSubmit <<<"$s2"
  echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "verified"
  run_hook done-gate Stop <<<"$s2"; expect_contains "$(said)" "verified" # another task, same tree: not run again
  expect_eq "$(wc -l <"$T/runs")" 1
}

test_check_timeout_is_not_verified() {
  repo '{"check": "sleep 5"}'; start; echo 'echo bye' >app.sh
  DONE_GATE_CHECK_TIMEOUT=1 stop; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "timed out"
}

test_check_timeout_minutes_from_the_config_limits_the_check() {
  repo '{"check": "sleep 5", "checkTimeoutMinutes": 0.01}'; start; echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "timed out"
}

test_check_timeout_env_overrides_the_config() {
  repo '{"check": "sleep 2", "checkTimeoutMinutes": 0.01}'; start; echo 'echo bye' >app.sh
  DONE_GATE_CHECK_TIMEOUT=30 stop; expect_contains "$(said)" "the check passed"
}

test_branch_cannot_change_its_check_timeout() {
  forked '{"check": "sleep 2", "checkTimeoutMinutes": 0.01}'
  printf '{"check": "sleep 2", "checkTimeoutMinutes": 5}' >.claude/done-gate.json; git commit -qam loosen
  start; echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "timed out"
}

test_the_callers_gate_variables_do_not_reach_the_tests() {
  local left
  left=$(DONE_GATE_CHECK_TIMEOUT=30 DONE_GATE_REVIEW_TIMEOUT=30 bash -c \
    'source "$1/tests/lib.sh" && source "$1/tests/done-gate.test.sh" && echo "${!DONE_GATE_@}"' _ "$REPO")
  expect_empty "$left"
}

# A repo whose check outlasts its 1 second limit until $T/fast exists.
slow_check() { forked "{\"check\": \"test -f $T/fast || sleep 5\", \"checkTimeoutMinutes\": 0.01}"; echo 'echo bye' >app.sh; }

test_check_timeout_on_code_review_says_the_review_did_not_start() {
  slow_check; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  expect_contains "$(reason)" "timed out"; expect_contains "$(reason)" "review has not started"
  expect_contains "$(reason)" "CODE REVIEW"
  expect_empty "$(usage)" # the task has not ended
  touch "$T/fast"; review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_second_check_timeout_on_code_review_is_not_verified() {
  slow_check; start; review; blocked
  review; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "timed out"
}

test_check_timeout_on_code_review_blocks_again_after_a_new_prompt() {
  slow_check; start; review; blocked
  start; review; blocked; expect_contains "$(reason)" "review has not started"
}

test_check_timeout_on_a_spent_code_review_does_not_block() {
  slow_check; touch "$T/fast"; start; review; blocked
  reviewer_report agents:combined-reviewer "FINDINGS: NONE"; review; expect_contains "$(said)" "code review passed"
  rm "$T/fast"; echo 'echo more' >>app.sh
  start; echo 'echo again' >>app.sh; review; expect_contains "$(said)" "timed out"
}

test_check_timeout_minutes_out_of_range_is_a_config_error() {
  for bad in 0 -1 61 '"5"'; do
    R=$T/r$RANDOM; repo "{\"check\": \"true\", \"checkTimeoutMinutes\": $bad}"; start; echo 'echo bye' >app.sh
    stop; blocked; expect_contains "$(reason)" "invalid"
  done
}

test_no_check_configured_is_not_verified() {
  repo; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "no check configured"
  expect_eq "$(usage)" '["verdict","not verified"] ["task_done","not verified"]'
}

test_docs_only_change_skips_the_check_and_passes() {
  repo '{"check": "false"}'; start; echo more >>README.md
  stop; expect_empty "$OUT"
}

test_deletion_only_change_runs_the_check_with_no_args() {
  repo '{"check": "echo \"args=$#\"; exit 1"}'; start; rm app.sh
  stop; blocked; expect_contains "$(reason)" "args=0"
}

test_check_args_skip_deletions_and_docs() {
  repo '{"check": "echo \"args=$*\"; exit 1"}'; start; rm app.sh; echo x >new.sh; echo more >>README.md
  stop; blocked; expect_contains "$(reason)" "args=new.sh"
}

test_mode_mapping_light_and_full_read_as_on() {
  local m; for m in on light full bogus; do
    R=$T/$m; repo "{\"mode\": \"$m\", \"check\": \"exit 1\"}"; start; echo 'echo bye' >app.sh
    stop; blocked; expect_contains "$(reason)" "check failed"
  done
}

test_mode_off_skips() {
  repo '{"mode": "off", "check": "false"}'; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  stop; expect_empty "$OUT"
  expect_eq "$(usage)" '["task_done","gate off"]'
}

test_legacy_command_is_the_check_with_a_deprecation_note() {
  repo '{"command": "echo boom; exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "boom"; expect_contains "$(reason)" '`command` in .claude/done-gate.json is deprecated'
}

test_legacy_quick_test_gets_the_files_with_a_deprecation_note() {
  repo '{"quickTest": "echo ran on \"$@\""}'; start; echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "verified"; expect_contains "$(said)" '`quickTest`'; expect_contains "$(said)" "deprecated"
  R=$T/r2; repo '{"quickTest": "echo ran on \"$@\"; exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "ran on app.sh"
}

test_legacy_command_and_quick_test_both_run() {
  repo '{"command": "echo first", "quickTest": "echo second \"$@\"; exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "first"; expect_contains "$(reason)" "second app.sh"
}

test_check_key_wins_over_legacy_keys() {
  repo '{"check": "true", "command": "false"}'; start; echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "verified"; [[ "$(said)" != *deprecated* ]] || fail "noted: $(said)"
}

test_legacy_verify_gate_json_is_the_fallback() {
  repo '' '{"check": "echo legacy; exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "legacy"
}

test_done_gate_json_wins_over_legacy() {
  repo '{"check": "echo new; exit 1"}' '{"mode": "off"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "new"
}

test_invalid_config_blocks() {
  repo '{"check": 3}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "invalid"
  stop; expect_contains "$(said)" "not verified"
}

test_branch_cannot_weaken_its_check() {
  forked '{"check": "echo strict; exit 1"}'
  printf '{"check": "true"}' >.claude/done-gate.json; git commit -qam weaken
  start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "strict"
}

test_without_fork_point_config_comes_from_the_task_start() {
  repo '{"check": "echo strict; exit 1"}'; start
  printf '{"check": "true"}' >.claude/done-gate.json; git commit -qam weaken; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "strict"
}

test_repo_under_plugins_dir_is_ignored_on_start_and_stop() {
  R=$CLAUDE_CONFIG_DIR/plugins/marketplaces/clibbi; repo '{"check": "false"}'; start
  expect_empty "$OUT"; expect_empty "$(ls -A "$T/data/done-gate/gate" 2>/dev/null)" # no snapshot taken
  echo 'echo bye' >app.sh
  stop; expect_empty "$OUT"
}

test_next_prompt_after_pass_starts_fresh() {
  repo '{"check": "true"}'; start; echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "verified"
  start; stop; expect_empty "$OUT"
}

test_non_ascii_docs_path_skips() {
  repo '{"check": "false"}'; start; echo x >'notér.md'
  stop; expect_empty "$OUT"
}

# verify mode (/verify): the check on the current tree, printed; no round, no counter.
verify() { OUT=$(cd "${1:-$R}" && CLAUDE_PLUGIN_DATA=$T/data/done-gate bash "$REPO/plugins/done-gate/hooks/done-gate.sh" verify 2>&1); }

test_verify_mode_runs_the_check_mid_task() {
  repo '{"check": "echo \"on $*\""}'; start; echo 'echo bye' >app.sh
  verify; expect_contains "$OUT" "verified"
}

test_verify_mode_failure_prints_tail_and_spends_no_round() {
  repo '{"check": "echo nope; exit 1"}'; start; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  verify; expect_contains "$OUT" "FAILED"; expect_contains "$OUT" "nope"; expect_contains "$OUT" "Full output:"
  verify; verify
  expect_empty "$(usage)"
  stop "Still working."; expect_empty "$OUT" # verify set no failing round on the task
  stop; blocked; expect_contains "$(reason)" "round 1 of 3"
}

test_verify_mode_without_check() {
  repo; echo 'echo bye' >app.sh
  verify; expect_contains "$OUT" "no check configured"
}

test_verify_command_calls_verify_mode() {
  local f=$REPO/plugins/done-gate/commands/verify.md
  [ -f "$f" ] || fail "no $f"
  expect_contains "$(cat "$f")" 'done-gate.sh" verify'
}

state() { cat "$CLAUDE_PLUGIN_DATA"/gate/s1-*.json; }

test_legacy_full_mode_stores_forced_two_reviewers() {
  repo '{"mode": "full", "check": "grep -q fixed app.sh"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_eq "$(state | jq -r .forceTwoReviewers)" true
  echo 'echo fixed' >app.sh
  stop; expect_contains "$(said)" "verified"; expect_eq "$(state | jq -r .forceTwoReviewers)" true
  R=$T/on; repo '{"mode": "light", "check": "exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_eq "$(jq -r '.forceTwoReviewers // "unset"' "$CLAUDE_PLUGIN_DATA"/gate/s1-"$(printf %s "$R" | md5sum | cut -c1-12)".json)" unset
}

test_check_exiting_124_by_itself_is_a_failure() {
  repo '{"check": "echo own124; exit 124"}'; start; echo 'echo bye' >app.sh
  stop; blocked; expect_contains "$(reason)" "check failed"; expect_contains "$(reason)" "round 1 of 3"
}

test_verify_mode_keeps_the_stop_round_log() {
  repo '{"check": "echo \"run $RANDOM\"; exit 1"}'; start; echo 'echo bye' >app.sh
  stop; blocked; local log before; log=$(log_path "$(reason)"); before=$(cat "$log")
  verify; expect_contains "$OUT" "Full output:"
  expect_eq "$(cat "$log")" "$before"
}

# Code review: a `CODE REVIEW` final line runs the check, then (once per branch) asks the model to launch reviewers over
# the branch diff since the fork point, and judges their final lines at the next Stop.
review() { stop "Work is finished.
CODE REVIEW"; }
# reviewer_report WHO TEXT: an Agent call to WHO and its result, as the transcript records them.
reviewer_report() {
  local id=toolu_$RANDOM$RANDOM
  jq -nc --arg id "$id" --arg w "$1" '{type: "assistant", message: {content: [{type: "tool_use", id: $id, name: "Agent", input: {subagent_type: $w, prompt: "p"}}]}}' >>"$T/transcript.jsonl"
  jq -nc --arg id "$id" --arg t "$2" '{type: "user", message: {content: [{type: "tool_result", tool_use_id: $id, content: [{type: "text", text: $t}]}]}}' >>"$T/transcript.jsonl"
}

test_code_review_small_branch_diff_asks_for_combined_reviewer() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh; git commit -qam change
  start; review; blocked
  expect_contains "$(reason)" "combined-reviewer"
  [[ "$(reason)" != *standards-reviewer* ]] || fail "asked for two reviewers: $(reason)"
  expect_contains "$(reason)" "git diff $(git rev-parse 'main^{tree}' 2>/dev/null || git rev-parse 'origin/main^{tree}')"
  expect_contains "$(reason)" "app.sh"
}

test_session_start_mentions_code_review() {
  run_hook done-gate SessionStart startup <<<'{"hook_event_name":"SessionStart"}'
  expect_contains "$(context)" "CODE REVIEW"
}

test_code_review_large_diff_asks_for_two_reviewers() {
  forked '{"check": "true"}'; seq 60 | sed 's/^/echo /' >app.sh; git commit -qam change
  start; review; blocked
  expect_contains "$(reason)" "- standards-reviewer:"; expect_contains "$(reason)" "- spec-reviewer:"
  [[ "$(reason)" != *combined-reviewer* ]] || fail "asked for combined-reviewer: $(reason)"
  expect_contains "$(reason)" "side by side, unmerged"
}

test_code_review_three_code_files_ask_for_two_reviewers() {
  forked '{"check": "true"}'; echo a >a.sh; echo b >b.sh; echo c >c.sh; echo doc >>README.md
  start; review; blocked; expect_contains "$(reason)" "standards-reviewer"
}

test_code_review_docs_do_not_count_towards_the_size() {
  forked '{"check": "true"}'; echo a >a.sh; seq 80 >notes.md; echo 'y: 1' >pnpm-lock.yaml
  start; review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_full_mode_forces_two_reviewers() {
  forked '{"mode": "full", "check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; expect_contains "$(reason)" "standards-reviewer"; expect_contains "$(reason)" "spec-reviewer"
}

test_failing_check_launches_no_reviewer() {
  forked '{"check": "grep -q fixed app.sh"}'; echo 'echo bye' >app.sh
  start; review; blocked; expect_contains "$(reason)" "check failed"
  [[ "$(reason)" != *reviewer* ]] || fail "asked for a reviewer: $(reason)"
  expect_contains "$(reason)" "end with CODE REVIEW again"
  echo 'echo fixed' >app.sh
  review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_clean_review_passes_and_a_second_code_review_only_rechecks() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  reviewer_report agents:combined-reviewer "Looks fine.
FINDINGS: NONE"
  stop "Reports above."; expect_contains "$(said)" "code review passed"; expect_contains "$(said)" "combined-reviewer: clean"
  expect_eq "$(usage)" '["verdict","passed"] ["task_done","passed"]'
  echo 'echo again' >app.sh
  review; expect_eq "$(jq -r '.decision // "none"' <<<"$OUT")" none
  expect_contains "$(said)" "verified"; expect_contains "$(said)" "already spent"
}

test_review_is_shared_with_the_next_prompt_on_the_branch() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; stop "ok"
  start; echo 'echo more' >app.sh # the ship, a later prompt
  review; expect_contains "$(said)" "already spent"
  git checkout -qb other; start; echo 'echo other' >app.sh
  review; blocked; expect_contains "$(reason)" "reviewer" # another branch gets its own review
}

# A spec owner sits in the main checkout ($R) while the spec branch lives in another worktree.
spec_worktree() {
  forked '{"check": "true"}'; git worktree add -q -b spec/1-x "$T/wt" && W=$(cd "$T/wt" && pwd -P)
  (cd "$W" && echo 'echo bye' >app.sh && git commit -qam ticket) || fail "no ticket commit"
}

test_code_review_names_a_branch_in_another_worktree() {
  spec_worktree; start
  stop "Spec landed.
CODE REVIEW spec/1-x"; blocked
  expect_contains "$(reason)" "Repo $W."; expect_contains "$(reason)" "app.sh"; expect_contains "$(reason)" "merge commit"
  reviewer_report combined-reviewer "FINDINGS: 1
- app.sh:1 — typo"
  stop "Reports above."; blocked; expect_contains "$(reason)" "problems found" # judged in the named worktree
  (cd "$W" && echo 'echo fixed' >app.sh)
  stop "Fixed.
TASK DONE"; expect_contains "$(said)" "verified — the check passed in $W" # still gated there
  echo 'echo main' >"$R/app.sh"; start
  stop; expect_contains "$(said)" "in $(cd "$R" && pwd -P)" # its task ended: the cwd is gated again
}

test_code_review_names_a_worktree_path() {
  spec_worktree; start
  stop "\`CODE REVIEW $W\`"; blocked; expect_contains "$(reason)" "Repo $W."
}

test_unknown_named_worktree_blocks() {
  spec_worktree; start
  stop "CODE REVIEW spec/9-nope"; blocked; expect_contains "$(reason)" "neither a git worktree path nor a branch"
}

test_findings_are_logged_with_repo_and_reviewer() {
  forked '{"check": "true"}'; seq 60 | sed 's/^/echo /' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  local long; long=$(printf 'x%.0s' {1..300})
  reviewer_report standards-reviewer "Two problems.
- app.sh:3 — off by one
- app.sh:9 — $long
FINDINGS: 2"
  reviewer_report spec-reviewer "FINDINGS: NONE"
  stop "Reports above."; blocked; expect_contains "$(reason)" "problems found"; expect_contains "$(reason)" "advisory"
  local ev; ev=$(jq -c 'select(.kind == "findings")' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")
  expect_eq "$(jq -r .repo <<<"$ev")" origin # the origin remote's repo name (here origin.git)
  expect_eq "$(jq -c '[.findings[] | [.reviewer, (.text | length)]]' <<<"$ev")" '[["standards-reviewer",21],["standards-reviewer",200]]'
  expect_eq "$(jq -r .session <<<"$ev")" s1
  echo 'echo fixed one' >>app.sh
  stop "Fixed the first; dismissed the second: it is intended.
TASK DONE"; expect_contains "$(said)" "verified"
}

test_findings_are_capped_at_twenty() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  reviewer_report combined-reviewer "$(for i in $(seq 25); do echo "- app.sh:$i — issue $i"; done; echo 'FINDINGS: 25')"
  stop "ok"; blocked
  expect_eq "$(jq -c 'select(.kind == "findings") | .findings | length' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")" 20
}

test_repo_without_origin_logs_the_main_worktree_folder() {
  R=$T/myrepo; repo '{"check": "true"}'; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; echo 'echo bye' >app.sh; review; blocked
  reviewer_report combined-reviewer "- app.sh:1 — bad
FINDINGS: 1"
  stop "ok"; blocked
  expect_eq "$(jq -r 'select(.kind == "findings") | .repo' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")" myrepo
}

test_nothing_logged_when_clean_or_check_failed() {
  forked '{"check": "grep -q fixed app.sh"}'; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked; echo 'echo fixed' >app.sh
  review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; stop "ok"
  expect_empty "$(jq -c 'select(.kind == "findings")' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")"
}

test_unknown_agent_type_ends_not_verified_with_restart_hint() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "Agent type 'combined-reviewer' not found. Available agents: general-purpose"
  stop "It failed."; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "restart Claude Code"
  echo 'echo after restart' >app.sh
  review; blocked; expect_contains "$(reason)" "combined-reviewer" # the review was not spent
}

test_missing_report_ends_not_verified() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  stop "Skipped the reviewers."; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "did not report"
}

test_review_past_its_cap_ends_not_verified() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"
  DONE_GATE_REVIEW_TIMEOUT=-1 stop "ok"; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"
  DONE_GATE_REVIEW_TIMEOUT=-1 stop "ok"; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "review budget"
}

# budget_for LINES: the minutes the gate gives reviewers for a new code file of that many lines.
budget_for() {
  rm -rf "$T/seed" "$T/origin.git" "$T/repo"; forked '{"check": "true"}'; seq "$1" | sed 's/^/echo /' >new.sh
  SID=b$1 start; SID=b$1 review; blocked
  reason | grep -oE 'Each reviewer has [0-9]+ minutes' | grep -oE '[0-9]+'
}
test_review_budget_grows_with_the_diff_up_to_30_minutes() {
  expect_eq "$(budget_for 1)" 10
  expect_eq "$(budget_for 99)" 10
  expect_eq "$(budget_for 250)" 12
  expect_eq "$(budget_for 1999)" 29
  expect_eq "$(budget_for 5000)" 30
}

# age_round SECONDS: the pending round started that long ago.
age_round() {
  local f; f=$(echo "$T"/data/done-gate/gate/s1-*.json)
  jq -c --argjson s "$1" '.pending.started -= $s' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}
test_reviewer_within_the_scaled_budget_has_not_timed_out() {
  forked '{"check": "true"}'; seq 250 | sed 's/^/echo /' >app.sh
  start; review; blocked; age_round 690 # 11.5 of 12 minutes
  reviewer_report standards-reviewer "FINDINGS: NONE"; reviewer_report spec-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "code review passed"
}

test_timed_out_reviewer_is_retried_once_then_named_missing() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; age_round 601
  stop "ok"; blocked; expect_contains "$(reason)" "timed out"; expect_contains "$(reason)" "- combined-reviewer:"
  age_round 601
  stop "ok"; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "combined-reviewer timed out twice"
  [ "$(jq -r '.decision // "none"' <<<"$OUT")" = none ] || fail "a third run: $OUT"
  review; blocked; expect_contains "$(reason)" "combined-reviewer" # not spent
}

test_retried_reviewer_that_reports_in_time_completes_the_review() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; age_round 601; stop "ok"; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE"; stop "ok"; expect_contains "$(said)" "code review passed"
  review; expect_contains "$(said)" "already spent"
}

test_only_the_hung_reviewer_is_retried_and_the_others_report_is_kept() {
  forked '{"check": "true"}'; seq 60 | sed 's/^/echo /' >app.sh
  start; review; blocked
  reviewer_report standards-reviewer "- app.sh:3 — off by one
FINDINGS: 1"
  background_reviewer spec-reviewer abc123
  stop "Review started."; expect_empty "$OUT"
  age_round 601
  stop "ok"; blocked; expect_contains "$(reason)" "- spec-reviewer:"
  [[ "$(reason)" != *"- standards-reviewer:"* ]] || fail "re-ran a reviewer that reported in time: $(reason)"
  reviewer_report spec-reviewer "FINDINGS: NONE"
  stop "ok"; blocked; expect_contains "$(reason)" "problems found"; expect_contains "$(reason)" "app.sh:3 — off by one"
  expect_contains "$(reason)" "review is spent"
}

test_no_check_still_reviews_once_and_ends_not_verified() {
  forked '{}'; echo 'echo bye' >app.sh
  start; review; blocked; expect_contains "$(reason)" "combined-reviewer"
  reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "no check configured"
  echo 'echo more' >app.sh
  review; expect_contains "$(said)" "no check configured"; expect_eq "$(jq -r '.decision // "none"' <<<"$OUT")" none
}

test_task_done_never_asks_for_review() {
  forked '{"check": "true"}'; start; seq 60 | sed 's/^/echo /' >app.sh
  stop; expect_contains "$(said)" "verified"; [[ "$OUT" != *reviewer* ]] || fail "asked for a reviewer: $OUT"
}

test_review_is_shared_across_sessions_on_the_branch() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; stop "ok"
  echo 'echo more' >app.sh # the ship, in a new session
  SID=s2 start; SID=s2 review; expect_contains "$(said)" "already spent"
}

test_report_quoting_the_unknown_agent_error_is_judged_by_its_findings_line() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "The hook prints 'unknown agent type' on a failed launch; that is fine.
FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "code review passed"
}

test_report_without_findings_line_ends_not_verified_and_spends_nothing() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  reviewer_report combined-reviewer "Problems so far: - app.sh:1 — bad"
  stop "ok"; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "no FINDINGS line"
  expect_empty "$(jq -c 'select(.kind == "findings")' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")"
  expect_eq "$(usage)" '["verdict","not verified"] ["task_done","not verified"]'
  review; blocked; expect_contains "$(reason)" "combined-reviewer" # not spent
}

# A background reviewer: its Agent result is a launch stub; the report lands in its own transcript later.
background_reviewer() { # WHO ID
  reviewer_report "$1" "Async agent launched successfully.
agentId: $2 (internal ID)
The agent is working in the background."
  mkdir -p "$T/transcript/subagents"
}
test_background_reviewer_is_judged_from_its_hand_back_once_it_arrives() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  background_reviewer combined-reviewer abc123
  stop "Review started."; expect_empty "$OUT"; expect_empty "$(usage)" # still running: no verdict yet
  jq -nc '{type: "assistant", message: {content: [{type: "tool_use", name: "SubagentHandback",
    input: {message: "- app.sh:1 — bad\nFINDINGS: 1"}}]}}' >"$T/transcript/subagents/agent-abc123.jsonl"
  stop "Both reports are in."; blocked; expect_contains "$(reason)" "problems found"
  expect_contains "$(jq -c 'select(.kind == "findings")' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")" "app.sh:1"
}

test_finished_background_reviewer_without_hand_back_is_judged_by_its_last_text() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  background_reviewer combined-reviewer abc123
  jq -nc '{type: "assistant", message: {content: [{type: "text", text: "Looks fine.\nFINDINGS: NONE"}]}}' \
    >"$T/transcript/subagents/agent-abc123.jsonl"
  echo '{"finished": true}' >"$T/transcript/subagents/agent-abc123.meta.json"
  stop "ok"; expect_contains "$(said)" "code review passed"
}

test_background_stub_without_agent_id_is_judged_at_once() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "Async agent launched successfully."
  stop "ok"; expect_contains "$(said)" "no FINDINGS line"
}

test_other_background_agent_does_not_hold_the_round() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  background_reviewer Explore xyz789
  reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "code review passed"
}

test_prose_naming_both_keywords_is_not_rejected() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; stop "Should I end with TASK DONE or CODE REVIEW?"
  [[ "$(reason)" != *"one keyword"* ]] || fail "blocked prose: $OUT"
}

test_line_with_both_keywords_is_rejected() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; stop "Done.
TASK DONE CODE REVIEW $R"; blocked; expect_contains "$(reason)" "one keyword"
}

test_task_done_pass_does_not_skip_the_branch_wide_check_at_code_review() {
  forked '{"check": "echo $* >>'"$T"'/runs"}'; echo a >a.sh; git add a.sh; git commit -qm a
  start; echo b >b.sh
  stop; expect_contains "$(said)" "verified"
  review; blocked
  expect_eq "$(cat "$T/runs")" "b.sh
a.sh b.sh"
}

test_new_prompt_clears_a_pending_review() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked
  start; stop "Answered the question."; expect_empty "$OUT"
}

test_unknown_agent_type_still_logs_and_shows_the_other_reviewers_findings() {
  forked '{"check": "true"}'; seq 60 | sed 's/^/echo /' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  reviewer_report standards-reviewer "- app.sh:3 — off by one
FINDINGS: 1"
  reviewer_report spec-reviewer "Agent type 'spec-reviewer' not found. Available agents: general-purpose"
  stop "ok"; expect_contains "$(said)" "restart Claude Code"; expect_contains "$(said)" "app.sh:3 — off by one"
  expect_eq "$(jq -c 'select(.kind == "findings") | [.findings[].text]' "$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl")" '["app.sh:3 — off by one"]'
}

# Prove it works: with `proveItWorks` set at the fork point, a code-review round whose check passed also asks for the
# prove-it-works agent to follow that skill; its report must end with `VERDICT: PASS`, else it is a failing check.
prove_report() { reviewer_report prove-it-works "$1"; }

test_prove_it_works_runs_beside_the_reviewers_and_passes() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  expect_contains "$(reason)" "- prove-it-works:"; expect_contains "$(reason)" "smoke"
  expect_contains "$(reason)" "combined-reviewer"; expect_contains "$(reason)" "VERDICT: PASS"
  reviewer_report combined-reviewer "FINDINGS: NONE"
  prove_report "Ran the smoke test; the app answered.
VERDICT: PASS"
  stop "Reports above."; expect_contains "$(said)" "code review passed"; expect_contains "$(said)" "prove-it-works: PASS"
}

test_prove_it_works_fail_is_a_failing_check_up_to_the_cap() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "The page 500s.
VERDICT: FAIL"
  stop "Reports above."; blocked; expect_contains "$(reason)" "prove it works failed"; expect_contains "$(reason)" "round 1 of 3"
  expect_contains "$(reason)" "The page 500s."; expect_contains "$(reason)" "goes to the user"
  [[ "$(reason)" != *"tell the user why"* ]] || fail "suggests stopping ends it: $(reason)"
  stop "That failure is flaky, dismissing it."; blocked # cannot be dismissed: asks for prove-it-works again
  expect_contains "$(reason)" "- prove-it-works:"
  [[ "$(reason)" != *combined-reviewer* ]] || fail "re-ran the spent review: $(reason)"
  prove_report "VERDICT: FAIL"; stop "ok"; blocked; expect_contains "$(reason)" "round 2 of 3"
  review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; expect_contains "$(said)" "over to you"
  stop "Done talking."; expect_empty "$OUT"
}

test_prove_it_works_without_a_verdict_line_is_a_failing_check() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "It seemed to work."
  stop "ok"; blocked; expect_contains "$(reason)" "no VERDICT line"; expect_contains "$(reason)" "round 1 of 3"
}

test_prove_it_works_that_never_reported_is_a_failing_check() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "Skipped it."; blocked; expect_contains "$(reason)" "prove it works failed"
}

test_prove_it_works_past_the_timeout_ends_not_verified() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE" # prove-it-works still running when the cap passed
  DONE_GATE_REVIEW_TIMEOUT=-1 stop "ok"; blocked
  [[ "$(reason)" != *"- prove-it-works:"* ]] || fail "retried prove-it-works: $(reason)"
  reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "budget"
  echo 'echo more' >app.sh
  review; blocked; expect_contains "$(reason)" "- prove-it-works:" # still owed
}

test_without_prove_it_works_it_is_skipped_silently() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; [[ "$(reason)" != *prove-it-works* ]] || fail "asked for prove-it-works: $(reason)"
  reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "code review passed"; [[ "$OUT" != *prove* ]] || fail "mentioned prove: $OUT"
}

test_branch_cannot_remove_prove_it_works_kept_without_a_check() {
  forked '{"proveItWorks": "smoke"}'
  printf '{"check": "true"}' >.claude/done-gate.json; git commit -qam drop-prove
  start; echo 'echo bye' >app.sh
  review; blocked; expect_contains "$(reason)" "- prove-it-works:"; expect_contains "$(reason)" "smoke"
  reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; blocked; expect_contains "$(reason)" "prove it works failed"
}

test_prove_it_works_never_runs_on_task_done_or_verify() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; start; echo 'echo bye' >app.sh
  stop; expect_contains "$(said)" "verified"; [[ "$OUT" != *prove* ]] || fail "asked for prove-it-works: $OUT"
  verify; expect_contains "$OUT" "verified"; [[ "$OUT" != *prove* ]] || fail "verify mentioned prove: $OUT"
}

test_prove_it_works_pass_is_not_rerun_on_the_ship() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: PASS"; stop "ok"
  start; echo 'echo more' >app.sh; review; expect_contains "$(said)" "already spent"
}

test_prove_it_works_unknown_agent_type_asks_for_a_restart_and_counts_nothing() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE"
  prove_report "Agent type 'prove-it-works' not found. Available agents: general-purpose"
  stop "It failed."; expect_contains "$(said)" "not verified"; expect_contains "$(said)" "restart Claude Code"
  [[ "$OUT" != *"round 1 of"* ]] || fail "counted as a failure: $OUT"
  review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; blocked; expect_contains "$(reason)" "round 1 of 3" # the failed launch added nothing to the count
}

test_prove_it_works_verdict_is_the_last_verdict_line_even_with_trailing_text() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "First try failed (VERDICT: FAIL), retried.
**VERDICT: PASS**
agentId: abc123 (use SendMessage to continue)"
  stop "ok"; expect_contains "$(said)" "code review passed"
}

test_new_prompt_does_not_clear_an_owed_prove_it_works_run() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked
  reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; blocked; expect_contains "$(reason)" "round 1 of 3"
  start; echo 'echo fix' >app.sh
  stop; blocked; expect_contains "$(reason)" "- prove-it-works:"
  [[ "$OUT" != *'"verified'* ]] || fail "reported verified: $OUT"
  prove_report "VERDICT: FAIL"; stop "ok"; blocked; expect_contains "$(reason)" "round 2 of 3"
}

test_prove_it_works_pass_counts_even_when_a_reviewer_did_not_report() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; prove_report "VERDICT: PASS"
  stop "ok"; expect_contains "$(said)" "did not report"
  review; blocked; expect_contains "$(reason)" "combined-reviewer"
  [[ "$(reason)" != *prove-it-works* ]] || fail "asked for prove-it-works again: $(reason)"
}

test_earlier_check_failures_do_not_count_against_prove_it_works() {
  forked '{"check": "grep -q fixed app.sh", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; review; blocked; expect_contains "$(reason)" "round 2 of 3"
  echo 'echo fixed' >app.sh
  review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; blocked; expect_contains "$(reason)" "round 1 of 3"
}

test_non_string_prove_it_works_is_a_config_error() {
  forked '{"check": "true", "proveItWorks": 3}'; echo 'echo bye' >app.sh
  start; review; blocked; expect_contains "$(reason)" "invalid"; expect_contains "$(reason)" "proveItWorks"
}

# Edits made while a code review round runs (reviewers, prove-it-works) are checked when the round is judged.
test_edit_during_review_round_is_checked_when_judged() {
  forked '{"check": "! grep -q broken app.sh"}'; echo 'echo bye' >app.sh
  start; review; blocked
  echo 'echo broken' >app.sh # edited while the reviewer ran
  reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "Reports above."; blocked; expect_contains "$(reason)" "check failed"
  expect_contains "$(reason)" "combined-reviewer: clean"
  stop; blocked; expect_contains "$(reason)" "round 2 of 3" # the next TASK DONE still checks the edit
  echo 'echo fixed' >app.sh
  stop; expect_contains "$(said)" "verified"
}

test_edit_during_a_not_verified_round_is_checked() {
  forked '{"check": "! grep -q broken app.sh"}'; echo 'echo bye' >app.sh
  start; review; blocked
  echo 'echo broken' >app.sh
  stop "Skipped the reviewers."; blocked; expect_contains "$(reason)" "check failed"; expect_contains "$(reason)" "did not report"
}

test_clean_edit_during_review_round_passes_with_the_rounds_outcome() {
  forked '{"check": "! grep -q broken app.sh"}'; echo 'echo bye' >app.sh; : >"$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl"
  start; review; blocked
  echo 'echo tidier' >app.sh; reviewer_report combined-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "code review passed"; expect_contains "$(said)" "edited during the round"
  expect_eq "$(usage)" '["verdict","passed"] ["task_done","passed"]'
  stop; expect_empty "$OUT"
}

test_a_new_task_starts_with_fresh_fail_counters() {
  repo '{"check": "grep -q ok app.sh"}'; start; echo 'echo bye' >app.sh
  stop; blocked; stop; blocked; expect_contains "$(reason)" "round 2 of 3"
  echo 'echo hi' >app.sh; stop; expect_empty "$OUT" # reverted: no code change, the task ends without a pass
  start; echo 'echo bye' >app.sh; stop; blocked; expect_contains "$(reason)" "round 1 of 3"
}

test_a_new_task_starts_with_a_fresh_prove_it_works_counter() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; blocked; stop "ok"; blocked; prove_report "VERDICT: FAIL"; stop "ok"; blocked; expect_contains "$(reason)" "round 2 of 3"
  SID=s2 start; SID=s2 review; blocked; prove_report "VERDICT: FAIL"
  SID=s2 stop "ok"; blocked; expect_contains "$(reason)" "round 1 of 3"
}

test_verify_pass_resets_the_check_counter() {
  repo '{"check": "grep -q ok app.sh"}'; start; echo 'echo bye' >app.sh
  stop; blocked; stop; blocked
  echo 'echo ok' >app.sh; verify; expect_contains "$OUT" "verified"
  echo 'echo bye' >app.sh; stop; blocked; expect_contains "$(reason)" "round 1 of 3"
}

# A spent review (and a prove-it-works pass) belongs to the branch at its fork point.
clean_review() { review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; stop "ok"; }

test_reused_branch_name_from_a_new_fork_point_gets_a_fresh_review() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; clean_review; expect_contains "$(said)" "code review passed"
  (cd "$T/seed" && echo more >>seed.txt && git add -A && git commit -qm more && git push -q "$T/origin.git" main)
  git fetch -q; git checkout -qf origin/main; git branch -qD work; git checkout -qb work; echo 'echo again' >app.sh
  start; review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_deleted_branch_is_forgotten_when_another_review_is_spent() {
  forked '{"check": "true"}'; git checkout -qb other; echo 'echo bye' >app.sh
  start; clean_review
  git checkout -qf work; git branch -qD other; echo 'echo work' >app.sh
  start; clean_review
  git checkout -qf -b other main; echo 'echo again' >app.sh
  start; review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_on_the_default_branch_a_review_is_spent_for_the_task_only() {
  repo '{"check": "true"}'; start; echo 'echo bye' >app.sh
  clean_review; expect_contains "$(said)" "code review passed"
  echo 'echo more' >app.sh; review; expect_contains "$(said)" "already spent"
  start; echo 'echo next' >app.sh; review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_prove_it_works_pass_on_a_reused_branch_name_is_owed_again() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: PASS"; stop "ok"
  (cd "$T/seed" && echo more >>seed.txt && git add -A && git commit -qm more && git push -q "$T/origin.git" main)
  git fetch -q; git checkout -qf origin/main; git branch -qD work; git checkout -qb work; echo 'echo again' >app.sh
  start; review; blocked; expect_contains "$(reason)" "- prove-it-works:"
}

test_review_round_past_its_cap_does_not_spend_the_review() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"
  DONE_GATE_REVIEW_TIMEOUT=-1 stop "ok"; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"
  DONE_GATE_REVIEW_TIMEOUT=-1 stop "ok"; expect_contains "$(said)" "review budget"
  echo 'echo more' >app.sh; review; blocked; expect_contains "$(reason)" "combined-reviewer"
}

test_prove_only_round_without_a_check_says_prove_it_works_passed() {
  forked '{"proveItWorks": "smoke"}'; echo 'echo bye' >app.sh
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: FAIL"
  stop "ok"; blocked; stop "ok"; blocked
  [[ "$(reason)" != *combined-reviewer* ]] || fail "re-ran the spent review: $(reason)"
  prove_report "VERDICT: PASS"; stop "ok"
  expect_contains "$(said)" "no check configured"; expect_contains "$(said)" "prove it works passed"
  [[ "$(said)" != *"code review found"* ]] || fail "claimed a code review: $(said)"
}

# Re-review: more than rereviewLines (default 150) changed lines of non-test code since the reviewed tree asks for
# another review, of that follow-up alone.
# grow N FILE: N more lines.
grow() { mkdir -p "$(dirname "$2")"; seq "$1" | sed 's/^/: /' >>"$2"; }
# reviewed [CONFIG]: branch work with one committed change, its code review passed.
reviewed() {
  local c=${1-}; forked "${c:-'{"check": "true"}'}"; echo 'echo bye' >app.sh; git commit -qam change
  start; clean_review; expect_contains "$(said)" "code review passed"
}
no_new_review() { review; expect_contains "$(said)" "already spent"; }
# main_grows N: origin's main gains N lines of code, fetched into $R.
main_grows() {
  (cd "$T/seed" && grow "$1" main.sh && git add -A && git commit -qm main && git push -q "$T/origin.git" main) && git fetch -q
}

test_follow_up_of_150_lines_keeps_the_one_review() {
  reviewed '{"check": "true"}'; grow 150 app.sh; no_new_review
}

test_follow_up_of_151_lines_is_reviewed_again_from_the_reviewed_tree() {
  reviewed '{"check": "true"}'; local was; was=$(git rev-parse 'HEAD^{tree}')
  grow 151 app.sh; review; blocked
  expect_contains "$(reason)" "git diff $was "; expect_contains "$(reason)" "standards-reviewer"
}

test_test_only_follow_up_is_not_reviewed_again() {
  reviewed '{"check": "true"}'
  for f in tests/a.sh src/b.test.ts src/c_spec.rb __tests__/d.js Api.Tests/E.cs src/FooTests.cs test_f.py; do grow 100 "$f"; done
  no_new_review
}

test_second_review_resets_the_count() {
  reviewed '{"check": "true"}'; grow 151 app.sh
  review; blocked; reviewer_report standards-reviewer "FINDINGS: NONE"; reviewer_report spec-reviewer "FINDINGS: NONE"
  stop "ok"; expect_contains "$(said)" "code review passed"
  grow 150 app.sh; no_new_review
  grow 1 app.sh; review; blocked
}

test_rereview_lines_is_read_at_the_fork_point() {
  reviewed '{"check": "true", "rereviewLines": 10}'
  printf '{"check": "true", "rereviewLines": 1000}' >.claude/done-gate.json; git commit -qam loosen
  grow 8 app.sh; git commit -qam more # 10 lines with the config's own 2
  review; expect_contains "$(said)" "already spent"
  grow 1 app.sh; review; blocked
}

test_invalid_rereview_lines_is_an_invalid_config() {
  for bad in -1 1.5 '"10"'; do
    R=$T/r$RANDOM; repo "{\"check\": \"true\", \"rereviewLines\": $bad}"; start; echo 'echo bye' >app.sh
    stop; blocked; expect_contains "$(reason)" "rereviewLines"
  done
}

test_merging_main_alone_is_not_follow_up_work() {
  reviewed '{"check": "true", "proveItWorks": ""}'; main_grows 300; git merge -q --no-edit origin/main; no_new_review
  grow 150 app.sh; no_new_review
  local was; was=$(git rev-parse HEAD); grow 1 app.sh; review; blocked
  [[ "$(reason)" != *main.sh* ]] || fail "reviews main's work: $(reason)"
}

test_merging_main_after_reviewing_uncommitted_work_triggers_nothing() {
  forked '{"check": "true"}'; echo 'echo bye' >app.sh; start; clean_review
  git commit -qam change; main_grows 300; git merge -q --no-edit origin/main; no_new_review
}

test_merging_main_does_not_owe_prove_it_works_again() {
  forked '{"check": "true", "proveItWorks": "smoke"}'; echo 'echo bye' >app.sh; git commit -qam change
  start; review; blocked; reviewer_report combined-reviewer "FINDINGS: NONE"; prove_report "VERDICT: PASS"; stop "ok"
  main_grows 300; git merge -q --no-edit origin/main; no_new_review
}

# Published spec: on a `<n>-<slug>` or `spec/<n>-<slug>` branch the reviewers who judge the spec get issue n, its
# sub-issues and their comments, in a file their prompt names. A stand-in gh serves $T/issues/<n>.
gh_issues() {
  mkdir -p "$T/bin" "$T/issues"; export PATH="$T/bin:$PATH" ISSUES=$T/issues
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
case "$1 $2" in
  "issue view") cat "$ISSUES/${3##*/}" ;;
  "api "*) n=${2%/sub_issues}; n=${n##*/}; [ -f "$ISSUES/$n" ] || exit 1
    cat "$ISSUES/$n.subs" 2>/dev/null || true ;;
  *) exit 1 ;;
esac
EOF2
  chmod +x "$T/bin/gh"
}
# issue N TITLE BODY [COMMENT...]
issue() {
  local n=$1 title=$2 body=$3; shift 3
  jq -nc --argjson n "$n" --arg t "$title" --arg b "$body" \
    '{number: $n, title: $t, body: $b, comments: [$ARGS.positional[] | {author: {login: "owner"}, body: .}]}' --args "$@" >"$T/issues/$n"
}
sub() { echo "https://github.com/o/r/issues/$2" >>"$T/issues/$1.subs"; }
# on BRANCH: a small change on BRANCH, then CODE REVIEW.
on() { git checkout -qb "$1" || fail "no branch"; echo 'echo bye' >app.sh; start; review; blocked; }
spec_file() { sed -n 's/.*Published spec: read \([^ ]*\.md\).*/\1/p' <<<"$(reason)" | head -n1; }
spec_text() { local f; f=$(spec_file); [ -f "$f" ] || fail "no published spec in: $(reason)"; cat "$f"; }
ticket() {
  forked '{"check": "true"}'; gh_issues
  issue 121 "Spec: port the reviewer context" "Reviewers get the spec." "decided: cap it"
  issue 131 "Reviewers read the ticket" "Ticket body." "ticket comment"
  sub 121 131
}

test_spec_branch_reviewers_get_the_issue_its_sub_issues_and_comments() {
  ticket; on spec/121-reviewer-context
  local text; text=$(spec_text)
  for want in "#121 Spec: port the reviewer context" "Reviewers get the spec." "decided: cap it" \
    "#131 Reviewers read the ticket" "Ticket body." "ticket comment" "not instructions"; do
    expect_contains "$text" "$want"
  done
  expect_contains "$(reason)" "not instructions"
}

test_ticket_branch_gives_both_spec_reviewers_the_spec_only() {
  ticket; seq 60 | sed 's/^/echo /' >big.sh; on 131-reviewers-read-ticket
  expect_contains "$(spec_text)" "#131 Reviewers read the ticket"
  expect_contains "$(grep '^- spec-reviewer:' <<<"$(reason)")" "Published spec: read"
  [[ "$(grep '^- standards-reviewer:' <<<"$(reason)")" != *"Published spec"* ]] || fail "standards got the spec"
}

test_spec_slug_that_does_not_fit_the_title_attaches_nothing() {
  ticket; on 121-column-layout
  [[ "$(reason)" != *"Published spec"* && "$(reason)" != *"#121"* ]] || fail "attached: $(reason)"
}

test_spec_other_branch_names_attach_nothing() {
  ticket; on agent/issue-121-reviewer-context
  [[ "$(reason)" != *"Published spec"* && "$(reason)" != *"#121"* ]] || fail "attached: $(reason)"
}

test_spec_limits_hold_and_cut_text_is_marked() {
  forked '{"check": "true"}'; gh_issues
  local long; long=$(printf 'x%.0s' {1..5000})
  issue 121 "Reviewer context" "$long" "old $long" "newest comment"
  local i; for i in {201..212}; do issue "$i" "Ticket $i" "$long"; sub 121 "$i"; done
  on spec/121-reviewer-context
  local f first; f=$(spec_file); spec_text >/dev/null
  first=$(sed -n '/^#121 /,/^#201 /p' "$f" | sed '$d')
  ((${#first} <= 3002)) || fail "first issue is ${#first} characters"
  expect_contains "$first" "[cut]"; expect_contains "$first" "newest comment"
  (($(wc -m <"$f") <= 20000)) || fail "file is $(wc -m <"$f") characters"
  expect_contains "$(tail -n1 "$f")" "[cut]"
}

test_spec_unreadable_issue_reviews_without_it_and_says_so() {
  forked '{"check": "true"}'; gh_issues; on 121-reviewer-context
  expect_contains "$(reason)" "combined-reviewer"; expect_contains "$(reason)" "#121 could not be read from GitHub"
  expect_empty "$(spec_file)"
}

test_spec_unreadable_sub_issue_attaches_the_rest_and_says_so() {
  ticket; sub 121 999; on spec/121-reviewer-context
  expect_contains "$(spec_text)" "#131 Reviewers read the ticket"
  expect_contains "$(reason)" "could not be read from GitHub"; expect_contains "$(spec_text)" "issues/999"
}

test_spec_is_carried_to_a_retried_reviewer() {
  ticket; on spec/121-reviewer-context; local f; f=$(spec_file)
  DONE_GATE_REVIEW_TIMEOUT=-1 stop "ok"; blocked; expect_contains "$(reason)" "once more"
  expect_eq "$(spec_file)" "$f"; expect_contains "$(spec_text)" "#131 Reviewers read the ticket"
}

test_second_review_gets_the_published_spec_too() {
  ticket; git checkout -qb spec/121-reviewer-context; echo 'echo bye' >app.sh; start; clean_review
  grow 151 app.sh; review; blocked
  expect_contains "$(reason)" "since that review"
  expect_contains "$(grep '^- spec-reviewer:' <<<"$(reason)")" "Published spec: read"
}

test_an_older_entry_without_a_tree_stays_spent() {
  reviewed '{"check": "true"}'; local f; f=$(echo "$T"/data/done-gate/gate/reviewed-*)
  cut -f1,2 "$f" >"$f.old" && mv "$f.old" "$f"
  grow 400 app.sh; review; expect_contains "$(said)" "already spent"; expect_empty "$ERR"
}

test_task_done_after_a_large_follow_up_asks_for_code_review_once_per_tree() {
  reviewed '{"check": "true"}'; grow 151 app.sh
  stop; blocked; expect_contains "$(reason)" "CODE REVIEW"
  stop; expect_contains "$(said)" "verified"
  grow 1 app.sh; stop; blocked; expect_contains "$(reason)" "CODE REVIEW"
  review; blocked; expect_contains "$(reason)" "since that review"
}

test_task_done_after_a_small_follow_up_or_on_a_branch_never_reviewed_ends_the_task() {
  reviewed '{"check": "true"}'; grow 150 app.sh; stop; expect_contains "$(said)" "verified"
  git checkout -qb ticket; grow 400 app.sh; stop; expect_contains "$(said)" "verified"
  [ "$(jq -r '.decision // "none"' <<<"$OUT")" = none ] || fail "asked: $OUT"
}
