# pb wizard skill: wizard.sh opens the wizard's herdr tab and gates every step on an approval hook.sh records.

WIZ="$REPO/plugins/pb/skills/wizard/wizard.sh"

# A fake herdr logging every call to $T/herdr.log; `agent rename` fails when $T/rename-fails exists.
setup_wizard() {
  mkdir -p "$T/bin"
  cat >"$T/bin/herdr" <<'EOF2'
#!/bin/bash
printf '%q ' "$@" >>"$T/herdr.log"; echo >>"$T/herdr.log"
case "$1 $2" in
  "tab create") echo '{"result":{"tab":{"tab_id":"t9"},"root_pane":{"pane_id":"p1"}}}' ;;
  "pane split") n=$(grep -c '^pane split' "$T/herdr.log"); echo "{\"result\":{\"pane\":{\"pane_id\":\"p$((n + 1))\"}}}" ;;
  "agent rename") [ ! -f "$T/rename-fails" ] ;;
  # The shell pane (p3): what is typed into it runs there, on its own, unless $T/pane-busy swallows it.
  "pane run") if [ "$3" = p3 ] && [ ! -f "$T/pane-busy" ]; then (cd / && bash -c "$4" </dev/null >"$T/pane" 2>&1 &); fi ;;
esac
EOF2
  chmod +x "$T/bin/herdr"
  export T PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1
  unset CLIBBI_WIZARD_DIR
  printf '# Rotate the API key\n\nThe key leaked.\n' >"$T/brief.md"
  cat >"$T/plan.json" <<'EOF2'
{"goal": "Rotate the API key",
 "steps": [
  {"id": "1", "kind": "human", "instruction": "Open the dashboard"},
  {"id": "2", "kind": "command", "instruction": "Deploy", "command": "make deploy", "verify": "curl -f https://example.test"},
  {"id": "3", "kind": "secret", "instruction": "Paste the new key", "sink": "env:.env"}
 ]}
EOF2
  DIR="$T/state/clibbi-wizard/rotate-the-api-key"
}
wiz() { OUT=$(cd "$T" && bash "$WIZ" "$@" 2>&1); CODE=$?; }
start() { wiz start "$T/brief.md" "$T/plan.json"; [ "$CODE" = 0 ] || fail "start: exit $CODE: $OUT"; export CLIBBI_WIZARD_DIR="$DIR"; }

# What Claude Code hands the AskUserQuestion hooks (PostToolUse: the answers keyed by question text).
asked() { # asked QUESTION ANSWER
  jq -n --arg q "$1" --arg a "$2" '{questions: [{question: $q, header: "Plan", multiSelect: false,
    options: [{label: "Approve", description: "Run it"}, {label: "Decline", description: "Change it"}]}]} as $in
    | {session_id: "s1", transcript_path: "/tmp/t.jsonl", cwd: "/tmp", permission_mode: "default",
       hook_event_name: "PostToolUse", tool_name: "AskUserQuestion", tool_use_id: "toolu_1",
       tool_input: ($in + {answers: {($q): $a}}), tool_response: ($in + {answers: {($q): $a}, annotations: {}})}'
}
answer() { run_hook pb PostToolUse AskUserQuestion <<<"$(asked "$1" "$2")"; [ "$CODE" = 0 ] || fail "hook: exit $CODE: $ERR"; }
question() { wiz question; [ "$CODE" = 0 ] || fail "question: exit $CODE: $OUT"; Q=$OUT; }
approve() { question; answer "$Q" Approve; }
refused() { wiz run "${1:-1}"; [ "$CODE" = 3 ] || fail "expected a refusal, got $CODE: $OUT"; expect_contains "$OUT" "not approved"; }

test_start_keeps_the_state_and_asks_herdr_for_the_tab_three_panes_and_a_sonnet_session() {
  setup_wizard; start
  cmp -s "$T/brief.md" "$DIR/brief.md" || fail "brief not kept"
  cmp -s "$T/plan.json" "$DIR/plan.json" || fail "plan not kept"
  expect_eq "$(jq -r '[.tab, .agent, .plan, .io] | join(" ")' "$DIR/panes.json")" "t9 p1 p2 p3"
  [ -f "$DIR/log" ] && [ -d "$DIR/steps" ] || fail "no log or steps dir: $(ls "$DIR")"
  local log; log=$(cat "$T/herdr.log")
  expect_contains "$log" "tab create --workspace w1 --cwd $T --label wizard:rotate-the-api-key --env CLIBBI_WIZARD_DIR=$DIR"
  expect_contains "$log" "pane split p1 --direction right"
  expect_contains "$log" "pane split p2 --direction down"
  expect_contains "$log" "pane run p2 "
  expect_contains "$log" "agent start wizard-rotate-the-api-key --kind claude --pane p1 -- --model sonnet "
}

test_a_second_wizard_of_one_goal_gets_its_own_state() {
  setup_wizard; start; unset CLIBBI_WIZARD_DIR; start
  [ -f "$DIR-2/plan.json" ] || fail "no second state dir"
}

test_outside_herdr_nothing_is_started() {
  setup_wizard; unset HERDR_ENV
  wiz start "$T/brief.md" "$T/plan.json"
  [ "$CODE" != 0 ] || fail "started outside herdr"
  expect_contains "$OUT" "needs herdr"
  [ ! -e "$T/state/clibbi-wizard" ] && [ ! -e "$T/herdr.log" ] || fail "something was started"
}

test_a_session_that_does_not_start_leaves_no_tab_behind() {
  setup_wizard; touch "$T/rename-fails"
  wiz start "$T/brief.md" "$T/plan.json"
  [ "$CODE" != 0 ] || fail "start passed: $OUT"
  grep -q '^tab close t9' "$T/herdr.log" || fail "tab left open: $(cat "$T/herdr.log")"
}

test_a_plan_with_refused_content_opens_no_tab() {
  local word
  for word in 'keepassxc-cli show db' 'open vault.KDBX' 'type the Master Password' 'keepassxc\u002dcli'; do
    setup_wizard
    sed -i "s|make deploy|${word//\\/\\\\}|" "$T/plan.json"
    wiz start "$T/brief.md" "$T/plan.json"
    [ "$CODE" != 0 ] || fail "[$word] was accepted"
    expect_contains "$OUT" "refused"
    [ ! -e "$T/herdr.log" ] && [ ! -e "$T/state/clibbi-wizard" ] || fail "[$word] started something"
  done
}

test_a_plan_that_is_not_one_is_refused() {
  local edit
  for edit in '.steps = []' 'del(.goal)' '.steps[0].kind = "magic"' '.steps[1].id = "1"' '.steps[0].id = "../x"' \
    'del(.steps[0].instruction)' 'del(.steps[1].command)' 'del(.steps[2].sink)' '.steps[0].extra = "x"' \
    '.steps[1].command = "true\nrm -rf x"'; do
    setup_wizard
    jq "$edit" "$T/plan.json" >"$T/bad.json"
    wiz start "$T/brief.md" "$T/bad.json"
    [ "$CODE" != 0 ] || fail "accepted: $edit"
    [ ! -e "$T/herdr.log" ] || fail "opened a tab: $edit"
  done
}

test_a_step_without_approval_is_refused() {
  setup_wizard; start; refused 1; refused 2
}

test_the_question_shows_the_whole_plan() {
  setup_wizard; start; question
  for s in 'Rotate the API key' 'Open the dashboard' 'make deploy' 'curl -f https://example.test' 'env:.env'; do
    expect_contains "$Q" "$s"
  done
}

test_approving_in_the_dialog_lets_a_step_through() {
  setup_wizard; commands true; start; approve
  expect_contains "$(context)" "approval recorded"
  run_step 1 0
  grep -q 'plan approved' "$DIR/log" || fail "approval not logged"
}

test_declining_approves_nothing_and_withdraws_an_approval() {
  setup_wizard; start; question
  answer "$Q" Decline; refused
  approve; answer "$Q" Decline; refused
}

test_a_free_text_answer_approves_nothing() {
  setup_wizard; start; question; answer "$Q" "Approve, but skip step 2"; refused
}

test_an_answer_to_an_unrelated_question_approves_nothing() {
  setup_wizard; start; question
  answer "Ship the release?" Approve
  answer "Approve the plan?" Approve
  answer "$(sed 's/make deploy/make check/' <<<"$Q")" Approve
  answer "$Q"$'\nAlso delete the database.' Approve
  refused
}

test_a_session_outside_the_wizard_approves_nothing() {
  setup_wizard; start; question
  unset CLIBBI_WIZARD_DIR; answer "$Q" Approve; export CLIBBI_WIZARD_DIR="$DIR"
  refused
}

test_the_model_cannot_fill_in_the_answer_itself() {
  setup_wizard; start; question
  run_hook pb PreToolUse AskUserQuestion <<<"$(asked "$Q" Approve | jq '.hook_event_name = "PreToolUse" | del(.tool_response)')"
  expect_contains "$OUT" '"deny"'
  run_hook pb PreToolUse AskUserQuestion <<<"$(asked "$Q" Approve | jq '.hook_event_name = "PreToolUse" | del(.tool_response, .tool_input.answers)')"
  expect_empty "$OUT"
}

test_editing_one_character_of_the_plan_refuses_again() {
  setup_wizard; commands 'echo deploy' 'echo after'; start; approve
  sed -i 's/echo deploy/echo deployx/' "$DIR/plan.json"; refused 1
  sed -i 's/echo deployx/echo deploy/' "$DIR/plan.json"
  run_step 1 0
  echo >>"$DIR/plan.json"; refused 2
}

test_an_approved_plan_edited_to_refused_content_is_refused() {
  setup_wizard; start; approve
  sed -i 's/make deploy/kdbx/' "$DIR/plan.json"
  wiz run 2; [ "$CODE" != 0 ] || fail "ran: $OUT"
  expect_contains "$OUT" "refused"
}

test_an_unknown_step_is_refused() {
  setup_wizard; start; approve
  wiz run 9; [ "$CODE" != 0 ] || fail "ran step 9"
}

test_the_view_marks_done_current_and_remaining_steps() {
  setup_wizard; start
  wiz view; expect_contains "$OUT" "waiting for approval"; expect_contains "$OUT" "> 1"
  approve
  touch "$DIR/steps/1.done"
  wiz view
  expect_contains "$OUT" "approved"
  expect_contains "$OUT" "x 1"; expect_contains "$OUT" "> 2"; expect_contains "$OUT" "  3"
  echo 3 >"$DIR/running"
  wiz view; expect_contains "$OUT" "  2"; expect_contains "$OUT" "> 3"
}

test_the_watching_view_redraws_when_the_state_changes() {
  setup_wizard; start
  bash "$WIZ" view --watch >"$T/view" 2>&1 & local pid=$!
  local i; for i in {1..50}; do grep -q '> 1' "$T/view" && break; sleep 0.1; done
  touch "$DIR/steps/1.done"
  for i in {1..50}; do grep -q 'x 1' "$T/view" && break; sleep 0.1; done
  kill "$pid"
  grep -q 'x 1' "$T/view" || fail "not redrawn: $(cat "$T/view")"
}

# commands CMD[::VERIFY]...: the plan becomes command steps 1, 2, ...
commands() {
  local c v n=0 steps=()
  for c in "$@"; do
    n=$((n + 1)) v=""
    [[ $c != *::* ]] || v=${c#*::}
    steps+=("$(jq -n --arg id "$n" --arg c "${c%%::*}" --arg v "$v" \
      '{id: $id, kind: "command", instruction: "Step \($id)", command: $c} + (if $v == "" then {} else {verify: $v} end)')")
  done
  printf '%s\n' "${steps[@]}" | jq -s '{goal: "Rotate the API key", steps: .}' >"$T/plan.json"
}
run_step() { wiz run "$1"; [ "$CODE" = "$2" ] || fail "run $1: expected exit $2, got $CODE: $OUT"; }
# Waits up to 5s for a test-side condition.
await() { local i; for i in {1..100}; do "$@" && return; sleep 0.05; done; fail "never true: $*"; }
# Runs step 1 in the background, as the session does: its output in $T/wait, its exit code in $T/waited.
start_wait() {
  : >"$T/waited"
  (cd "$T" && bash "$WIZ" run 1 >"$T/wait" 2>&1; echo $? >"$T/waited") &
  await test -s "$DIR/runner"
}

test_a_passing_command_and_verify_tick_the_step() {
  setup_wizard; commands "echo deploying >'$T/out.txt'; echo deployed::grep -q deploying '$T/out.txt'" true; start; approve
  run_step 1 0
  expect_contains "$OUT" "step 1 done"
  [ -f "$DIR/steps/1.done" ] && [ ! -e "$DIR/running" ] || fail "state: $(ls -R "$DIR")"
  wiz view; expect_contains "$OUT" "x 1"; expect_contains "$OUT" "> 2"
  expect_contains "$(cat "$DIR/log")" "deployed"
  expect_contains "$(cat "$T/pane")" "deployed"
  run_step 2 0
}

test_a_step_runs_in_the_shell_pane_from_the_wizards_directory() {
  setup_wizard; commands 'echo "in $PWD"'; start; approve
  run_step 1 0
  grep -q '^pane run p3 ' "$T/herdr.log" || fail "not typed into the shell pane: $(cat "$T/herdr.log")"
  expect_contains "$(cat "$DIR/log")" "in $T"
}

test_a_failing_verify_leaves_the_step_unticked_and_refuses_the_next() {
  setup_wizard; commands 'true::echo not there; false' "touch '$T/second'"; start; approve
  run_step 1 5
  expect_contains "$OUT" "verify exit 1"
  [ ! -e "$DIR/steps/1.done" ] || fail "ticked"
  wiz view; expect_contains "$OUT" "! 1"
  run_step 2 4; expect_contains "$OUT" "step 1 failed"
  run_step 1 4
  [ ! -e "$T/second" ] || fail "step 2 ran"
}

test_a_failing_command_reports_its_exit_code_and_logs_its_output() {
  setup_wizard; commands "echo boom; echo bang >&2; exit 7::touch '$T/verified'"; start; approve
  run_step 1 5
  expect_contains "$OUT" "command exit 7"
  expect_contains "$OUT" "$DIR/log"
  expect_contains "$(cat "$DIR/log")" "boom"
  expect_contains "$(cat "$DIR/log")" "bang"
  [ ! -e "$T/verified" ] || fail "verified a failed command"
}

test_the_wait_ends_only_when_the_step_does_and_no_second_step_starts_meanwhile() {
  setup_wizard; commands "while [ ! -e '$T/go' ]; do sleep 0.05; done; echo ran >>'$T/runs'" true; start; approve
  start_wait
  expect_eq "$(cat "$DIR/running")" 1
  run_step 2 4; expect_contains "$OUT" "step 1 is running"
  run_step 1 4
  wiz step "$DIR" 1; [ "$CODE" = 4 ] || fail "ran it a second time: $CODE: $OUT"
  expect_empty "$(cat "$T/waited")"
  touch "$T/go"
  await test -s "$T/waited"
  expect_eq "$(cat "$T/waited") $(wc -l <"$T/runs")" "0 1"
}

test_steps_run_in_the_plans_order_and_once() {
  setup_wizard; commands true true; start; approve
  run_step 2 4; expect_contains "$OUT" "step 1 comes first"
  run_step 1 0
  run_step 1 4
  [ ! -e "$DIR/running" ] || fail "a refusal left the running marker"
}

test_the_shell_pane_runs_nothing_that_run_did_not_hand_it() {
  setup_wizard; commands "touch '$T/ran'"; start; approve
  wiz step "$DIR" 1
  [ "$CODE" = 4 ] && [ ! -e "$T/ran" ] || fail "ran: $CODE: $OUT"
}

test_a_step_the_shell_pane_does_not_take_up_is_given_up() {
  setup_wizard; commands true; start; approve; touch "$T/pane-busy"
  export CLIBBI_WIZARD_START_SECONDS=1
  run_step 1 1; expect_contains "$OUT" "did not start"
  [ ! -e "$DIR/running" ] && [ ! -e "$DIR/steps/1.failed" ] || fail "state: $(ls -R "$DIR")"
  rm "$T/pane-busy"
  run_step 1 0
}

cut_off() { # cut_off SIGNAL: the runner gets it mid step
  setup_wizard; commands "sleep 2"; start; approve; start_wait
  kill -"$1" "$(cat "$DIR/runner")"
  await test -s "$T/waited"
  expect_eq "$(cat "$T/waited")" 5
  [ -e "$DIR/steps/1.failed" ] && [ ! -e "$DIR/running" ] || fail "$1: $(ls -R "$DIR")"
}
test_a_step_interrupted_in_the_shell_pane_has_failed() { cut_off TERM; }
test_a_step_whose_shell_is_gone_has_failed() { cut_off KILL; }

test_a_human_step_does_not_run_yet() {
  setup_wizard; start; approve
  run_step 1 4; expect_contains "$OUT" "not built"
  [ ! -e "$DIR/running" ] || fail "marked running"
}
