# marathon: /marathon is blocked before the model and toggles a per-session flag.

test_marathon_toggles_and_never_reaches_the_model() {
  run_hook context-nudge UserPromptExpansion marathon \
    <<<'{"hook_event_name": "UserPromptExpansion", "session_id": "s1"}'
  expect_eq "$(jq -r .decision <<<"$OUT")" block
  expect_contains "$(jq -r .reason <<<"$OUT")" "Marathon on"
  run_hook context-nudge UserPromptExpansion marathon \
    <<<'{"hook_event_name": "UserPromptExpansion", "session_id": "s1"}'
  expect_contains "$(jq -r .reason <<<"$OUT")" "Marathon off: compaction at 150k"
}

# handoff-pickup: /clear injects the newest recent handoff doc written for this project, once.

# handoff NAME PROJECT [AGE-MINUTES]: a handoff doc the auto-handoff skill wrote.
handoff() {
  local dir="$T/data/context-nudge/handoffs"
  mkdir -p "$dir" && printf 'Project: %s\n\n# Goal\ndoc %s\n' "$2" "$1" >"$dir/$1.md"
  touch -d "-${3:-1} minutes" "$dir/$1.md"
}
# start SOURCE [CWD]: a session starting with SOURCE in CWD (default /work/app).
start() {
  run_hook context-nudge SessionStart "$1" <<<"$(jq -nc --arg s "$1" --arg c "${2:-/work/app}" \
    '{hook_event_name: "SessionStart", session_id: "s2", source: $s, cwd: $c}')"
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
}

test_clear_injects_newest_doc_for_project() {
  handoff old /work/app 30; handoff new /work/app 5; handoff other /work/else 1
  start clear; expect_contains "$(context)" "doc new"
  expect_contains "$(context)" "$T/data/context-nudge/handoffs/new.md.used"
  expect_eq "$(jq -r .hookSpecificOutput.hookEventName <<<"$OUT")" SessionStart
  start clear; expect_contains "$(context)" "doc old"
  start clear; expect_empty "$OUT"
}

test_clear_skips_stale_doc() {
  handoff stale /work/app 180; start clear; expect_empty "$OUT"
}

test_clear_skips_other_project() {
  handoff other /work/else 1; start clear; expect_empty "$OUT"
}

test_startup_injects_nothing() {
  handoff new /work/app 1; start startup; expect_empty "$OUT"
  start resume; expect_empty "$OUT"
}

# handoff-switch: inside herdr, `here` clears this pane once the turn ends and submits the kickoff;
# `tab` starts claude with the kickoff in a new tab. Outside herdr it only says to run /clear.

# switch ARGS...: run the script with a stub herdr on PATH that logs each call, one per line.
switch() {
  mkdir -p "$T/bin"
  cat >"$T/bin/herdr" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >>"$HERDR_LOG"
[ "$1 $2" = "tab create" ] && echo '{"result":{"root_pane":{"pane_id":"w1:p9"}}}'
exit 0
STUB
  chmod +x "$T/bin/herdr"
  OUT=$(PATH="$T/bin:$PATH" HERDR_LOG="$T/herdr.log" HANDOFF_SETTLE=0 \
    bash "$REPO/plugins/context-nudge/hooks/handoff-switch.sh" "$@" 2>&1)
}
# calls N: wait up to 5s for N logged herdr calls (the here switch runs detached), then print them.
calls() {
  for _ in $(seq 50); do [ "$(cat "$T/herdr.log" 2>/dev/null | wc -l)" -ge "$1" ] && break; sleep 0.1; done
  cat "$T/herdr.log" 2>/dev/null
}

test_switch_outside_herdr_says_run_clear() {
  HERDR_PANE_ID="" switch here "/implement 7"
  expect_contains "$OUT" "/clear"
  expect_contains "$OUT" "/implement 7"
  expect_empty "$(calls 0)"
}

test_switch_here_clears_this_pane_then_submits_kickoff() {
  HERDR_PANE_ID=w1:p1 switch here "/implement 7"
  expect_contains "$OUT" "Handoff queued"
  expect_eq "$(calls 4)" "agent wait w1:p1 --until idle --until done --timeout 1800000
pane send-text w1:p1 /clear 
pane send-keys w1:p1 enter
agent prompt w1:p1 /implement 7"
}

test_switch_tab_starts_claude_with_kickoff_in_new_tab() {
  HERDR_PANE_ID=w1:p1 CLAUDE_CONFIG_DIR=/cfg switch tab 7-slug "/implement 7"
  expect_contains "$OUT" "w1:p9"
  expect_eq "$(calls 2)" "tab create --cwd $PWD --label 7-slug --focus
pane run w1:p9 CLAUDE_CONFIG_DIR=/cfg command claude /implement\\ 7"
}

test_to_tickets_points_at_the_implementation_switch() {
  run_hook context-nudge UserPromptExpansion matt-skills:to-tickets \
    <<<'{"hook_event_name": "UserPromptExpansion", "session_id": "s1", "command_name": "matt-skills:to-tickets"}'
  expect_contains "$(context)" "auto-handoff"
  expect_eq "$(jq -r .hookSpecificOutput.hookEventName <<<"$OUT")" UserPromptExpansion
  run_hook context-nudge UserPromptExpansion matt-skills:to-spec \
    <<<'{"hook_event_name": "UserPromptExpansion", "session_id": "s1", "command_name": "matt-skills:to-spec"}'
  expect_empty "$OUT"
}
