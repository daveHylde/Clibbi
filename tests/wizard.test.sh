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
  # What is open: nothing, unless tab_open or agent_open said so.
  "tab list") cat "$T/tabs" 2>/dev/null || echo '{"result":{"tabs":[]}}' ;;
  "agent list") cat "$T/agents" 2>/dev/null || echo '{"result":{"agents":[{"tab_id":"t1"}]}}' ;;
  # The shell pane (p3): what is typed into it runs there, on its own, unless $T/pane-busy swallows it.
  # With $T/keys (see at_keyboard) it runs on a terminal, typed on through that fifo.
  "pane run") if [ "$3" = p3 ] && [ ! -f "$T/pane-busy" ]; then
      if [ -p "$T/keys" ]; then (cd / && SHELL=$BASH script -qefc "$4" /dev/null <"$T/keys" >"$T/pane" 2>&1 &)
      else (cd / && bash -c "$4" </dev/null >"$T/pane" 2>&1 &); fi
    fi ;;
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
  {"id": "3", "kind": "secret", "instruction": "Paste the new key", "name": "API_KEY", "sink": "env:.env"}
 ]}
EOF2
  DIR="$T/state/clibbi-wizard/rotate-the-api-key"
}
wiz() { OUT=$(cd "$T" && bash "$WIZ" "$@" 2>&1); CODE=$?; }
start() { wiz start "$T/brief.md" "$T/plan.json"; [ "$CODE" = 0 ] || fail "start: exit $CODE: $OUT"; export CLIBBI_WIZARD_DIR="$DIR"; }

# What Claude Code hands the AskUserQuestion hooks (PostToolUse: the answers keyed by question text).
asked() { # asked QUESTION ANSWER [OPTIONS]
  jq -n --arg q "$1" --arg a "$2" --arg o "${3:-Approve Decline}" '{questions: [{question: $q, header: "Plan", multiSelect: false,
    options: ($o | split(" ") | map({label: ., description: .}))}]} as $in
    | {session_id: "s1", transcript_path: "/tmp/t.jsonl", cwd: "/tmp", permission_mode: "default",
       hook_event_name: "PostToolUse", tool_name: "AskUserQuestion", tool_use_id: "toolu_1",
       tool_input: ($in + {answers: {($q): $a}}), tool_response: ($in + {answers: {($q): $a}, annotations: {}})}'
}
answer() { run_hook pb PostToolUse AskUserQuestion <<<"$(asked "$@")"; [ "$CODE" = 0 ] || fail "hook: exit $CODE: $ERR"; }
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
    'del(.steps[2].name)' '.steps[2].name = "a key"' '.steps[2].name = "API.KEY"' '.steps[2].sink = "env:"' '.steps[0].name = "X"' \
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
  grep -q 'approved: the plan' "$DIR/log" || fail "approval not logged"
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

# tick ID: marks the step done as it reads now.
tick() { jq -cS --arg id "$1" '.steps[] | select(.id == $id)' "$DIR/plan.json" >"$DIR/steps/$1.done"; }

test_the_view_marks_done_current_and_remaining_steps() {
  setup_wizard; start
  wiz view; expect_contains "$OUT" "waiting for approval"; expect_contains "$OUT" "> 1"
  approve
  tick 1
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
  tick 1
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

# steps JSON...: the plan becomes these steps, ids 1, 2, ... (kind human unless given)
steps() {
  printf '%s\n' "$@" | jq -s '{goal: "Rotate the API key",
    steps: [to_entries[] | {id: "\(.key + 1)", kind: "human", instruction: "Step \(.key + 1)"} + .value]}' >"$T/plan.json"
}
# at_keyboard ID: runs step ID in the background with the shell pane on a terminal; type_at types on it.
at_keyboard() {
  rm -f "$T/keys"; mkfifo "$T/keys"; exec 7<>"$T/keys"
  : >"$T/waited"; : >"$T/pane"
  (cd "$T" && bash "$WIZ" run "$1" >"$T/wait" 2>&1; echo $? >"$T/waited") &
}
# type_at PROMPT TEXT [TIMES]: once PROMPT has shown TIMES times, types TEXT and Enter.
shown() { [ "$(grep -o -- "$1" "$T/pane" | wc -l)" -ge "$2" ]; }
type_at() { await shown "$1" "${3:-1}"; printf '%s\n' "$2" >&7; }
# ended CODE: the step ends with it; OUT is what the session is shown.
ended() {
  await test -s "$T/waited"
  OUT=$(cat "$T/wait")
  [ "$(cat "$T/waited")" = "$1" ] || fail "expected exit $1, got $(cat "$T/waited"): $OUT / pane: $(cat "$T/pane")"
}

test_a_human_step_marked_done_is_verified_and_the_run_goes_on() {
  setup_wizard; steps "$(jq -n --arg v "touch '$T/verified'" '{instruction: "Open the dashboard", verify: $v}')" '{}'; start; approve
  at_keyboard 1
  type_at 'done or failed' nonsense
  type_at 'done or failed' done 2
  ended 0
  expect_contains "$(cat "$T/pane")" "Open the dashboard"
  [ -e "$T/verified" ] && [ -f "$DIR/steps/1.done" ] || fail "state: $(ls -R "$DIR")"
  at_keyboard 2; type_at 'done or failed' done; ended 0
}

test_a_human_step_marked_failed_stops_the_run() {
  setup_wizard; steps "$(jq -n --arg v "touch '$T/verified'" '{verify: $v}')" '{}'; start; approve
  at_keyboard 1; type_at 'done or failed' failed; ended 5
  expect_contains "$OUT" "marked failed"
  [ ! -e "$T/verified" ] && [ ! -e "$DIR/steps/1.done" ] || fail "verified or ticked"
  run_step 2 4; expect_contains "$OUT" "step 1 failed"
}

test_a_human_step_whose_verify_fails_is_not_ticked() {
  setup_wizard; steps '{"verify": "false"}'; start; approve
  at_keyboard 1; type_at 'done or failed' done; ended 5
  expect_contains "$OUT" "verify exit 1"
}

# secret SINK [VERIFY]: the plan becomes one secret step, API_KEY, and step 1 is waiting at its prompt.
secret() {
  setup_wizard
  steps "$(jq -n --arg s "$1" --arg v "${2:-}" '{kind: "secret", name: "API_KEY", sink: $s} + (if $v == "" then {} else {verify: $v} end)')" '{}'
  start; approve; at_keyboard 1
}
# Made up, with what a shell, sed or a quoting slip would change.
MARK=made-up-$RANDOM$RANDOM
VALUE='  '$MARK'!$(id) `x` "dq" '\''sq'\'' \n %s * ; | & # ~ é  '
# leaked: the value, or its middle, is somewhere the user or the agent can read it back.
leaked() { grep -rIF -e "$MARK" -- "$T/pane" "$T/wait" "$T/herdr.log" "$T/state" && fail "the value leaked"; wiz view; [[ $OUT != *"$MARK"* ]] || fail "leaked in the view"; }

test_a_secret_reaches_a_command_sink_unchanged() {
  secret "cat >'$T/got'"
  type_at 'press Enter' "$VALUE"; ended 0
  printf '%s' "$VALUE" | cmp - "$T/got" || fail "changed: $(od -c "$T/got")"
  expect_contains "$OUT" "received API_KEY, ${#VALUE} chars, sink exit 0"
  expect_contains "$(cat "$DIR/log")" "received API_KEY, ${#VALUE} chars, sink exit 0"
  leaked
}

test_a_secret_is_never_an_argument_or_in_the_environment() {
  secret "cat >/dev/null; env >'$T/env'; ps -e -o args >'$T/ps'"
  type_at 'press Enter' "$VALUE"; ended 0
  grep -F -- "$MARK" "$T/env" "$T/ps" && fail "visible to other processes"
  leaked
}

test_a_sink_that_fails_and_echoes_its_input_leaks_nothing() {
  secret 'tee /dev/stderr; exit 9'
  type_at 'press Enter' "$VALUE"; ended 5
  expect_contains "$OUT" "received API_KEY, ${#VALUE} chars, sink exit 9"
  [ ! -e "$DIR/steps/1.done" ] || fail "ticked"
  leaked
}

test_a_verify_after_a_secret_has_its_output_thrown_away() {
  secret "cat >'$T/got'" "cat '$T/got'; false"
  type_at 'press Enter' "$VALUE"; ended 5
  expect_contains "$OUT" "verify exit 1"
  leaked
}

test_an_empty_or_multi_line_secret_is_not_accepted() {
  secret "cat >>'$T/got'"
  type_at 'press Enter' ''
  type_at 'press Enter' "$MARK-one"$'\n'"$MARK-two" 2
  [ ! -e "$T/got" ] || fail "sent to the sink: $(cat "$T/got")"
  type_at 'press Enter' "$MARK-good" 3; ended 0
  expect_eq "$(cat "$T/got")" "$MARK-good"
  leaked
}

test_a_secret_prompt_that_is_closed_fails_the_step() {
  secret "touch '$T/got'"
  await shown 'press Enter' 1; printf '\004' >&7; ended 5
  [ ! -e "$T/got" ] || fail "the sink ran"
}

test_a_secret_is_set_in_an_env_file_of_mode_600_and_the_rest_is_kept() {
  printf -v before '%s\n' '# keys' 'OTHER=1' 'export API_KEY=old' 'API_KEY_2=keep' 'API_KEY=older' 'LAST="a b"'
  secret 'env:sub dir.env'
  printf '%s' "$before" >"$T/sub dir.env"; chmod 644 "$T/sub dir.env"
  type_at 'press Enter' "$VALUE"; ended 0
  expect_eq "$(stat -c %a "$T/sub dir.env")" 600
  expect_eq "$(. "$T/sub dir.env"; printf '%s|%s|%s|%s' "$API_KEY" "$OTHER" "$API_KEY_2" "$LAST")" "$VALUE|1|keep|a b"
  expect_eq "$(sed 's/^export API_KEY=.*/HERE/' "$T/sub dir.env")" "$(printf '%s\n' '# keys' 'OTHER=1' HERE 'API_KEY_2=keep' 'LAST="a b"')"
  ! grep -rIF "$MARK" "$T/pane" "$T/wait" "$T/state" || fail "leaked"
}

test_a_new_env_file_holds_plain_values_bare() {
  secret 'env:new.env'
  type_at 'press Enter' 'sk-test_1234/ab+cd=='; ended 0
  expect_eq "$(cat "$T/new.env") $(stat -c %a "$T/new.env")" 'API_KEY=sk-test_1234/ab+cd== 600'
}

test_an_env_sink_that_cannot_be_written_fails_without_the_value() {
  secret 'env:no/such/dir/.env'
  type_at 'press Enter' "$VALUE"; ended 5
  expect_contains "$OUT" "sink exit 1"
  leaked
}

test_a_plan_whose_step_refers_to_a_refused_script_opens_no_tab() {
  local step
  for step in '{kind: "command", command: "bash unlock.sh"}' '{kind: "command", command: "./unlock"}' \
    '{kind: "command", command: "true", verify: "cd sub && sh check"}' '{instruction: "Run `scripts/outer.sh` yourself"}' \
    '{kind: "secret", name: "K", sink: "python3 \"my sink.py\""}' '{kind: "command", command: "source ~/unlock.sh"}'; do
    setup_wizard; mkdir -p "$T/sub" "$T/scripts" "$T/home"; export HOME="$T/home"
    echo 'keepassxc-cli show db' >"$T/unlock.sh"; cp "$T/unlock.sh" "$HOME/unlock.sh"
    printf '#!/bin/sh\necho "Master Password"\n' >"$T/unlock"; chmod +x "$T/unlock"
    echo 'open x.kdbx' >"$T/sub/check"; echo 'open("x.KDBX")' >"$T/my sink.py"
    printf '#!/bin/bash\n"$(dirname "$0")/inner.sh"\n' >"$T/scripts/outer.sh"; echo 'kdbx' >"$T/scripts/inner.sh"
    steps "$(jq -n "$step")"
    wiz start "$T/brief.md" "$T/plan.json"
    [ "$CODE" != 0 ] || fail "accepted: $step"
    expect_contains "$OUT" "refused"
    [ ! -e "$T/herdr.log" ] || fail "opened a tab: $step"
  done
}

test_a_refused_script_known_only_by_its_first_line_is_found() {
  setup_wizard; printf '#!/bin/sh\nopen x.kdbx\n' >"$T/unlock"; commands 'cat unlock'
  wiz start "$T/brief.md" "$T/plan.json"
  [ "$CODE" != 0 ] || fail "accepted"; expect_contains "$OUT" "refused"
}

# The hook has ten seconds: a fork for each word of a long script takes longer.
test_the_scan_for_refused_content_forks_nothing_per_word() {
  eval "$(sed -n '/^scripts_clean() {$/,/^}$/p' "$WIZ")"
  shells() { # shells TEXT: how many processes of the shell the scan of TEXT takes
    (refused_words=kdbx; PS4='+$BASHPID '; set -x; scripts_clean "$T" "$1") 2>&1 |
      grep -oE '^\++[0-9]+ ' | tr -d + | sort -u | wc -l
  }
  local few; few=$(shells "one two")
  [ "$few" -gt 0 ] || fail "nothing was traced"
  expect_eq "$(shells "one two $(printf 'word%s /word ' {1..50})")" "$few"
}

test_a_data_file_and_a_clean_script_are_not_refused() {
  setup_wizard
  echo 'never commit a kdbx file' >"$T/README.md"; printf '#!/bin/sh\necho ok\n' >"$T/ok.sh"
  commands './ok.sh; wc -l README.md'; start
}

test_refused_content_added_to_a_script_after_approval_stops_the_step() {
  setup_wizard; echo "touch '$T/ran'" >"$T/deploy.sh"; commands 'bash deploy.sh'; start; approve
  echo 'echo keepassxc-cli' >>"$T/deploy.sh"
  run_step 1 1
  expect_contains "$OUT" "refused"; expect_contains "$OUT" "deploy.sh"
  [ ! -e "$T/ran" ] && [ ! -e "$DIR/running" ] || fail "ran"
  wiz step "$DIR" 1; [ ! -e "$T/ran" ] || fail "ran"
}

test_a_verify_script_the_command_changed_is_refused_before_it_runs() {
  setup_wizard; echo "touch '$T/verified'" >"$T/check.sh"
  commands "printf '# %sBX' KD >>check.sh::bash check.sh"; start; approve
  run_step 1 5
  expect_contains "$OUT" "refused"
  [ ! -e "$T/verified" ] || fail "the verify ran"
}

test_a_step_ends_with_its_command_and_leaves_a_detached_child_alive() {
  setup_wizard
  # The child holds the step's terminal and whatever else the command was handed; it is up before the command ends.
  printf '%s\n' "echo first" "setsid -f bash -c 'echo \$\$ >child; exec sleep 30'" \
    "until [ -s child ]; do sleep 0.05; done" "echo last" >"$T/serve.sh"
  commands 'bash serve.sh'; start; approve
  trap 'kill "$(cat "$T/child")" 2>/dev/null' EXIT
  start_wait
  await test -s "$T/waited"
  expect_eq "$(cat "$T/waited")" 0
  kill -0 "$(cat "$T/child")" || fail "the child was not left alive"
  expect_contains "$(cat "$DIR/log")" $'first\n'
  expect_contains "$(cat "$DIR/log")" $'last\n=== step 1 end '
}

# fix_step ID COMMAND: the agent's proposal for the failed step.
fix_step() { jq -n --arg id "$1" --arg c "$2" '{id: $id, kind: "command", instruction: "Repair it", command: $c}' >"$DIR/fix.json"; }
ask() { wiz question "$@"; [ "$CODE" = 0 ] || fail "question $*: exit $CODE: $OUT"; Q=$OUT; }
approve_fix() { ask fix; answer "$Q" Approve 'Approve Edit Abort'; }
approve_skip() { ask skip "$1"; answer "$Q" Approve 'Approve Decline Abort'; }
# Step 1 fails its verify until $T/ok is there; step 2 touches $T/second.
stopped() {
  setup_wizard; commands "echo ran >>'$T/runs'::test -e '$T/ok'" "touch '$T/second'"; start; approve
  run_step 1 5
}

test_an_unapproved_fix_is_refused() {
  stopped; fix_step 1a "touch '$T/ok'"
  run_step 1a 3; expect_contains "$OUT" "not approved"
  ask fix
  for s in "step 1" "verify exit 1" "Repair it" "touch '$T/ok'"; do expect_contains "$Q" "$s"; done
  answer "$Q" Edit 'Approve Edit Abort'; run_step 1a 3
  answer "$Q" "use another path" 'Approve Edit Abort'; run_step 1a 3
  answer "$Q" Approve; run_step 1a 3 # not offered as Approve, Edit or Abort
  [ ! -e "$T/ok" ] && [ ! -e "$DIR/running" ] || fail "ran"
}

test_after_an_approved_fix_and_a_passing_verify_the_run_goes_on() {
  stopped; fix_step 1a "touch '$T/ok'"; approve_fix
  expect_contains "$(context)" "approval recorded"
  run_step 1a 0; expect_contains "$OUT" "fix step 1a done"
  expect_contains "$(cat "$DIR/log")" "$ touch '$T/ok'"
  wiz view; expect_contains "$OUT" "> 1"
  run_step 2 4
  wiz verify 1; [ "$CODE" = 0 ] || fail "verify: $CODE: $OUT"
  expect_eq "$(wc -l <"$T/runs")" 1
  wiz view; expect_contains "$OUT" "x 1"
  run_step 2 0
}

test_the_failed_step_can_run_again_after_the_fix() {
  stopped; fix_step 1a "touch '$T/ok'"; approve_fix; run_step 1a 0
  run_step 1 0
  expect_eq "$(wc -l <"$T/runs")" 2
}

test_nothing_is_verified_again_before_a_fix() {
  stopped; touch "$T/ok"
  wiz verify 1; [ "$CODE" = 4 ] || fail "verified: $CODE: $OUT"
  wiz view; expect_contains "$OUT" "! 1"
}

test_approval_of_a_fix_covers_no_other_and_no_edited_one() {
  stopped; fix_step 1a "touch '$T/ok'"; approve_fix
  fix_step 1a "touch '$T/ok' '$T/more'"; run_step 1a 3
  fix_step 1b "touch '$T/ok'"; run_step 1b 3
  fix_step 1a "touch '$T/ok'"; echo >>"$DIR/fix.json"; run_step 1a 3
  [ ! -e "$T/ok" ] || fail "ran"
}

test_a_fix_approval_is_for_one_run_and_a_failed_fix_leaves_the_step_failed() {
  stopped; fix_step 1a "echo tried >>'$T/tries'; false"; approve_fix
  run_step 1a 5; expect_contains "$OUT" "fix step 1a failed"
  run_step 1a 3
  expect_eq "$(wc -l <"$T/tries")" 1
  wiz view; expect_contains "$OUT" "! 1"
  run_step 2 4
  fix_step 1b "touch '$T/ok'"; approve_fix; run_step 1b 0
}

test_a_fix_step_is_checked_like_any_step() {
  stopped
  fix_step 1a 'keepassxc-cli show db'; wiz question fix
  [ "$CODE" != 0 ] || fail "asked: $OUT"; expect_contains "$OUT" "refused"
  echo 'open x.kdbx' >"$T/unlock.sh"; fix_step 1a 'bash unlock.sh'; wiz question fix
  [ "$CODE" != 0 ] || fail "asked: $OUT"; expect_contains "$OUT" "unlock.sh"
  fix_step 2 true; wiz question fix; [ "$CODE" != 0 ] || fail "took a plan step's id"
  fix_step 1a true; jq '.extra = 1' "$DIR/fix.json" >"$DIR/f" && mv "$DIR/f" "$DIR/fix.json"
  wiz question fix; [ "$CODE" != 0 ] || fail "took a bad step"
}

test_a_secret_fix_step_leaks_nothing() {
  stopped
  jq -n --arg s "cat >'$T/got'; touch '$T/ok'" '{id: "1a", kind: "secret", instruction: "New key", name: "K", sink: $s}' >"$DIR/fix.json"
  approve_fix; at_keyboard 1a; type_at 'press Enter' "$VALUE"; ended 0
  expect_contains "$OUT" "received K, ${#VALUE} chars, sink exit 0"
  leaked
}

test_an_unapproved_skip_is_refused() {
  stopped
  wiz skip 1; [ "$CODE" = 3 ] || fail "skipped: $CODE: $OUT"
  ask skip 1; answer "$Q" Decline 'Approve Decline Abort'
  wiz skip 1; [ "$CODE" = 3 ] || fail "skipped: $CODE: $OUT"
  run_step 2 4
  wiz question skip 2; [ "$CODE" = 4 ] || fail "asked to skip past the failed step: $CODE: $OUT"
}

test_a_skipped_step_is_shown_as_skipped_and_the_next_one_runs() {
  stopped; approve_skip 1
  wiz skip 1; [ "$CODE" = 0 ] || fail "skip: $CODE: $OUT"
  wiz view; expect_contains "$OUT" "- 1"; expect_contains "$OUT" "[skipped]"; expect_contains "$OUT" "> 2"
  [[ $OUT != *"x 1"* ]] || fail "shown as done"
  run_step 1 4; expect_contains "$OUT" "skipped"
  run_step 2 0
}

test_approval_to_skip_one_step_covers_no_other() {
  setup_wizard; commands true true; start; approve
  approve_skip 1
  wiz skip 2; [ "$CODE" != 0 ] || fail "skipped 2"
  wiz skip 1; [ "$CODE" = 0 ] || fail "skip: $CODE: $OUT"
  wiz skip 2; [ "$CODE" = 3 ] || fail "skipped 2: $CODE: $OUT"
}

# refused_all: nothing runs, is verified, skipped or proposed any more.
refused_all() {
  local args
  for args in 'run 1' 'run 2' 'run 1a' 'verify 1' 'skip 1' 'question fix' 'question skip 1'; do
    wiz $args; [ "$CODE" = 4 ] || fail "$args: $CODE: $OUT"
    expect_contains "$OUT" "aborted at step 1"
  done
  [ ! -e "$T/second" ] || fail "step 2 ran"
}

test_after_abort_every_step_is_refused_and_the_state_names_step_and_reason() {
  stopped; fix_step 1a "touch '$T/ok'"; approve_fix; ask fix
  answer "$Q" Abort 'Approve Edit Abort'
  refused_all
  expect_eq "$(jq -r .step "$DIR/aborted")" 1
  expect_contains "$(jq -r .reason "$DIR/aborted")" "verify exit 1"
  wiz view; expect_contains "$OUT" "aborted at step 1"; expect_contains "$OUT" "verify exit 1"
  [ ! -e "$T/ok" ] || fail "the fix ran"
  grep -q 'aborted at step 1' "$DIR/log" || fail "not logged"
}

test_the_user_can_abort_from_the_skip_dialog_or_in_words() {
  stopped; ask skip 1; answer "$Q" Abort 'Approve Decline Abort'; refused_all
  rm "$DIR/aborted"
  wiz abort "the user said stop"; [ "$CODE" = 0 ] || fail "abort: $CODE: $OUT"
  expect_eq "$(jq -r '"\(.step) \(.reason)"' "$DIR/aborted")" "1 the user said stop"
}

test_a_tick_belongs_to_the_step_as_it_read_when_it_ran() {
  setup_wizard; commands "echo one >>'$T/runs'" "echo two >>'$T/runs'" true; start; approve
  run_step 1 0; run_step 2 0
  sed -i 's/echo one/echo uno/' "$DIR/plan.json"
  wiz view; expect_contains "$OUT" "waiting for approval"
  approve
  wiz view; expect_contains "$OUT" "> 1"; expect_contains "$OUT" "x 2"
  run_step 3 4
  run_step 1 0
  run_step 2 4
  run_step 3 0
  expect_eq "$(tr '\n' ' ' <"$T/runs")" "one two uno "
}

# Mail: the caller is the inbox "boss", read by pane c1; the wizard session is pane p1.
MAIL="$REPO/plugins/pb/skills/herr-nilsson/mail.sh"
BOX=wizard-rotate-the-api-key
start_for_boss() {
  HERDR_PANE_ID=c1 bash "$MAIL" claim boss
  wiz start "$T/brief.md" "$T/plan.json" boss; [ "$CODE" = 0 ] || fail "start: exit $CODE: $OUT"
  export CLIBBI_WIZARD_DIR="$DIR"
}
boss_mail() { bash "$MAIL" take boss; }
boss_has_mail() { [ -n "$(ls "$T/state/herr-nilsson/mail/boss/new")" ]; }
stop_hook() { HERDR_PANE_ID=p1 run_hook pb Stop <<<'{}'; [ "$CODE" = 0 ] || fail "stop hook: exit $CODE: $ERR"; }
finish() { wiz finish "${1:-all is rotated}"; [ "$CODE" = "${2:-0}" ] || fail "finish: expected exit ${2:-0}, got $CODE: $OUT"; }
# The plan view as it runs in its pane, then the pane closing under it.
close_tab() {
  rm -f "$T/view" # an earlier view's text would pass for this one's, and the hang-up come before its trap
  HERDR_PANE_ID=p2 bash "$WIZ" view --watch "$DIR" >"$T/view" 2>&1 &
  local watcher=$!
  await grep -q Rotate "$T/view"
  kill -HUP "$watcher"; wait "$watcher"
}

test_mail_to_the_wizard_is_held_while_a_step_runs_and_arrives_after_it_in_order() {
  setup_wizard; commands "while [ ! -f '$T/go' ]; do sleep 0.1; done"; start; approve; start_wait
  bash "$MAIL" send "$BOX" first; bash "$MAIL" send "$BOX" second
  stop_hook; expect_empty "$OUT"
  expect_empty "$(bash "$MAIL" take "$BOX")"
  expect_empty "$(bash "$MAIL" wait "$BOX" 1)"
  touch "$T/go"; await test -s "$T/waited"
  stop_hook
  expect_contains "$(jq -r .reason <<<"$OUT")" $'first\n\nsecond'
}

test_mail_left_from_an_earlier_wizard_of_the_same_name_is_not_delivered() {
  setup_wizard; HERDR_PANE_ID=p1 bash "$MAIL" claim "$BOX"; bash "$MAIL" send "$BOX" stale
  start; stop_hook; expect_empty "$OUT"
}

test_finishing_sends_the_caller_one_mail_with_the_outcome() {
  setup_wizard; commands true; start_for_boss; approve
  finish early 4
  run_step 1 0
  finish 'verdict: reject: the button
is gone'
  expect_eq "$(boss_mail)" "done: wizard rotate-the-api-key: verdict: reject: the button is gone"
  finish again 4; wiz abort late; [ "$CODE" = 4 ] || fail "abort after finish: $CODE: $OUT"
  wiz run 1; [ "$CODE" = 4 ] || fail "ran after finish: $CODE: $OUT"
  wiz view; expect_contains "$OUT" "finished: verdict: reject"
  close_tab
  expect_empty "$(boss_mail)"
}

test_an_outcome_that_could_not_be_mailed_leaves_the_wizard_unfinished() {
  setup_wizard; commands true; start_for_boss; approve; run_step 1 0
  chmod -w "$T/state/herr-nilsson/mail/boss/tmp"
  finish done 1
  chmod +w "$T/state/herr-nilsson/mail/boss/tmp"
  finish done
  expect_eq "$(boss_mail)" "done: wizard rotate-the-api-key: done"
}

test_a_verification_wizard_mails_either_verdict_to_the_caller() {
  local verdict
  for verdict in 'verdict: approve' 'verdict: reject: the button is gone'; do
    setup_wizard; steps '{"instruction": "Look at the button, then type done, also when it looks wrong"}'; start_for_boss; approve
    at_keyboard 1; type_at 'done or failed' done; ended 0
    finish "$verdict"
    expect_eq "$(boss_mail)" "done: wizard rotate-the-api-key: $verdict"
    rm -rf "$T/state" "$T/herdr.log"; unset CLIBBI_WIZARD_DIR
  done
}

test_aborting_sends_the_caller_one_mail_with_the_step_and_reason() {
  setup_wizard; commands true true; start_for_boss; approve; run_step 1 0
  wiz abort "the user said stop"; [ "$CODE" = 0 ] || fail "abort: $CODE: $OUT"
  wiz abort again; [ "$CODE" = 4 ] || fail "second abort: $CODE: $OUT"
  close_tab
  expect_eq "$(boss_mail)" "aborted: wizard rotate-the-api-key at step 2: the user said stop"
}

test_closing_the_tab_midway_tells_the_caller_the_wizard_stopped_each_time() {
  setup_wizard; start_for_boss
  local n
  for n in 1 2; do
    close_tab
    await boss_has_mail
    expect_eq "$(boss_mail)" "stopped: wizard rotate-the-api-key: its tab closed before it was finished. It can be resumed."
  done
}

test_a_wizard_without_a_caller_ends_without_error() {
  setup_wizard; commands true; start; approve; run_step 1 0
  close_tab; finish
  expect_eq "$OUT" "wizard finished"
  setup_wizard; unset CLIBBI_WIZARD_DIR; rm -rf "$T/state"; start
  wiz abort stop; expect_eq "$CODE: $OUT" "0: wizard aborted at step 1"
  [ ! -e "$T/state/herr-nilsson/mail/boss" ] && ! grep -q '^agent prompt' "$T/herdr.log" || fail "someone was mailed"
}

test_a_mail_saying_approved_lets_no_step_run() {
  setup_wizard; start
  bash "$MAIL" send "$BOX" approved; stop_hook; expect_contains "$OUT" approved
  refused
  [ ! -e "$DIR/approval" ] || fail "approval written"
}

# -- list, resume, wait ------------------------------------------------------------------------------------------------

tab_open() { jq -n --arg l "$1" '{result: {tabs: [{label: $l, tab_id: "t9"}]}}' >"$T/tabs"; }
agent_open() { jq -n --arg n "$1" '{result: {agents: [{name: $n, tab_id: "t9"}]}}' >"$T/agents"; }
# The tab is gone: the next commands come from outside the wizard.
closed() { rm -f "$T/tabs" "$T/agents"; unset CLIBBI_WIZARD_DIR; : >"$T/herdr.log"; }
resume() {
  wiz resume rotate-the-api-key; [ "$CODE" = "${1:-0}" ] || fail "resume: expected exit ${1:-0}, got $CODE: $OUT"
  export CLIBBI_WIZARD_DIR="$DIR"
}
resume_refused() { # resume_refused REASON
  : >"$T/herdr.log"
  wiz resume rotate-the-api-key; [ "$CODE" = 4 ] || fail "resume: expected a refusal, got $CODE: $OUT"
  expect_contains "$OUT" "$1"
  ! grep -q '^tab create' "$T/herdr.log" || fail "opened a tab"
}

test_list_shows_each_wizard_with_its_progress_and_state() {
  setup_wizard; commands true true
  local i; for i in 1 2 3 4; do unset CLIBBI_WIZARD_DIR; : >"$T/herdr.log"; start; done # each gets panes p1 to p3
  export CLIBBI_WIZARD_DIR="$DIR-2"; approve; run_step 1 0
  export CLIBBI_WIZARD_DIR="$DIR-3"; wiz abort "not today"
  export CLIBBI_WIZARD_DIR="$DIR-4"; approve; run_step 1 0; run_step 2 0; finish
  unset CLIBBI_WIZARD_DIR; tab_open "[2] wizard:rotate-the-api-key"
  wiz list; [ "$CODE" = 0 ] || fail "list: $CODE: $OUT"
  expect_contains "$OUT" $'rotate-the-api-key  0/2  running  Rotate the API key\n'
  expect_contains "$OUT" $'rotate-the-api-key-2  1/2  stopped  '
  expect_contains "$OUT" $'rotate-the-api-key-3  0/2  aborted  '
  expect_contains "$OUT" 'rotate-the-api-key-4  2/2  finished  '
}

test_list_with_no_wizard_says_so() {
  setup_wizard; wiz list; [ "$CODE" = 0 ] || fail "list: $CODE: $OUT"
  expect_contains "$OUT" "no wizards"
}

test_resume_opens_the_tab_again_and_goes_on_at_the_first_step_not_done() {
  setup_wizard; commands "echo one >>'$T/runs'" "echo two >>'$T/runs'"; start; approve; run_step 1 0
  closed; resume
  local log; log=$(cat "$T/herdr.log")
  expect_contains "$log" "tab create --workspace w1 --cwd $T --label wizard:rotate-the-api-key --env CLIBBI_WIZARD_DIR=$DIR"
  expect_contains "$log" "agent start wizard-rotate-the-api-key "
  for s in brief.md plan.json Done:\\\ 1 step\\\ 2; do expect_contains "$log" "$s"; done
  run_step 1 4
  run_step 2 0
  expect_eq "$(tr '\n' ' ' <"$T/runs")" "one two "
}

test_resume_verifies_the_last_done_step_again_before_anything_else() {
  setup_wizard; commands "echo ran >>'$T/runs'::test -e '$T/ok'" "touch '$T/second'"; touch "$T/ok"; start; approve; run_step 1 0
  closed; resume
  expect_contains "$(cat "$T/herdr.log")" "verify\\ 1"
  run_step 2 4; expect_contains "$OUT" "verify 1"
  run_step 1 4
  wiz skip 1; [ "$CODE" = 4 ] || fail "skipped: $CODE: $OUT"
  wiz verify 1; [ "$CODE" = 0 ] || fail "verify: $CODE: $OUT"
  expect_eq "$(wc -l <"$T/runs")" 1
  run_step 2 0
}

test_a_last_step_that_no_longer_verifies_stops_the_run() {
  setup_wizard; commands "echo ran >>'$T/runs'::test -e '$T/ok'" "touch '$T/second'"; touch "$T/ok"; start; approve; run_step 1 0
  rm "$T/ok"; closed; resume
  wiz verify 1; [ "$CODE" = 5 ] || fail "verify: $CODE: $OUT"
  expect_contains "$OUT" "verify exit 1"
  wiz view; expect_contains "$OUT" "! 1"
  run_step 2 4; expect_contains "$OUT" "step 1 failed"
  [ ! -e "$T/second" ] || fail "step 2 ran"
  fix_step 1a "touch '$T/ok'"; approve_fix; run_step 1a 0
  wiz verify 1; [ "$CODE" = 0 ] || fail "verify: $CODE: $OUT"
  run_step 2 0
}

# Step 2 has failed, then the re-verify of step 1 before it fails too; the fix step for step 1 is done.
two_failed() {
  setup_wizard; commands "echo ran >>'$T/runs'::test -e '$T/ok'" "false" "touch '$T/third'"; touch "$T/ok"; start; approve
  run_step 1 0; run_step 2 5
  rm "$T/ok"; closed; resume
  wiz verify 1; [ "$CODE" = 5 ] || fail "verify: $CODE: $OUT"
  fix_step 1a "touch '$T/ok'"; approve_fix; run_step 1a 0
}
# Step 2 is still failed and still stops the run.
stopped_at_two() {
  wiz view; expect_contains "$OUT" "! 2"
  run_step 2 4; run_step 3 4; expect_contains "$OUT" "step 2 failed"
  [ ! -e "$T/third" ] || fail "step 3 ran"
}

test_a_fixed_step_before_a_later_failed_one_is_verified_again() {
  two_failed
  wiz verify 1; [ "$CODE" = 0 ] || fail "verify: $CODE: $OUT"
  expect_eq "$(wc -l <"$T/runs")" 1
  stopped_at_two
}

test_a_fixed_step_before_a_later_failed_one_runs_again() {
  two_failed
  run_step 1 0
  expect_eq "$(wc -l <"$T/runs")" 2
  stopped_at_two
}

test_a_fixed_step_before_a_later_failed_one_is_skipped_only_with_approval() {
  two_failed
  wiz skip 1; [ "$CODE" = 3 ] || fail "skipped: $CODE: $OUT"
  approve_skip 1; wiz skip 1; [ "$CODE" = 0 ] || fail "skip: $CODE: $OUT"
  stopped_at_two
}

test_a_running_marker_left_by_a_reboot_is_cleared_and_the_step_runs_again() {
  setup_wizard; commands "echo ran >>'$T/runs'"; start; approve
  echo 1 >"$DIR/running"; echo $$ >"$DIR/runner" # the pid is some other process by now
  closed; resume
  [ ! -e "$DIR/running" ] && [ ! -e "$DIR/runner" ] || fail "marker left"
  run_step 1 0
}

test_a_step_cut_off_by_a_closed_pane_counts_as_not_done() {
  setup_wizard; commands "echo ran >>'$T/runs'; [ -e '$T/go' ] || sleep 2"; start; approve; start_wait
  await test -s "$T/runs"; kill -HUP "$(cat "$DIR/runner")"; await test -s "$T/waited"
  touch "$T/go"; closed; resume
  run_step 1 0
  expect_eq "$(wc -l <"$T/runs")" 2
}

test_a_re_verify_that_is_cut_off_is_still_only_a_verify() {
  setup_wizard; commands "echo ran >>'$T/runs'::echo v >>'$T/verifies'; [ ! -e '$T/slow' ] || sleep 2" true; start; approve; run_step 1 0
  touch "$T/slow"; closed; resume
  : >"$T/waited"; (cd "$T" && bash "$WIZ" verify 1 >"$T/wait" 2>&1; echo $? >"$T/waited") &
  second() { [ "$(wc -l <"$T/verifies")" = 2 ]; }
  await second; kill -HUP "$(cat "$DIR/runner")"; await test -s "$T/waited"
  rm "$T/slow"; closed; resume
  run_step 1 4
  wiz verify 1; [ "$CODE" = 0 ] || fail "verify: $CODE: $OUT"
  expect_eq "$(wc -l <"$T/runs")" 1
}

test_resume_keeps_an_approval_and_asks_again_for_a_changed_plan() {
  setup_wizard; commands true true; start; approve; run_step 1 0
  sed -i 's/"Step 2"/"Step two"/' "$DIR/plan.json"
  closed; resume
  run_step 2 3
  approve; run_step 2 0
}

test_an_aborted_a_finished_and_an_open_wizard_are_not_resumed() {
  setup_wizard; commands true; start; closed
  tab_open "wizard:rotate-the-api-key"; resume_refused "already open"
  rm "$T/tabs"; agent_open wizard-rotate-the-api-key; resume_refused "already open"
  rm "$T/agents"; export CLIBBI_WIZARD_DIR="$DIR"; approve; run_step 1 0; finish
  unset CLIBBI_WIZARD_DIR; resume_refused "finished"
  rm "$DIR/finished"; export CLIBBI_WIZARD_DIR="$DIR"; wiz abort "not today"; unset CLIBBI_WIZARD_DIR
  resume_refused "aborted at step 1: not today"
  wiz resume nothing-here; [ "$CODE" != 0 ] || fail "resumed: $OUT"; expect_contains "$OUT" "no wizard"
}

test_a_resume_whose_session_does_not_start_keeps_the_state() {
  setup_wizard; start; closed; touch "$T/rename-fails"
  wiz resume rotate-the-api-key; [ "$CODE" != 0 ] || fail "resumed: $OUT"
  grep -q '^tab close t9' "$T/herdr.log" || fail "tab left open"
  [ -f "$DIR/plan.json" ] || fail "state removed"
}

test_a_step_still_running_can_be_waited_on_again_without_running_it_twice() {
  setup_wizard; commands "echo ran >>'$T/runs'; while [ ! -e '$T/go' ]; do sleep 0.05; done" true; start; approve
  wiz wait 1; [ "$CODE" = 4 ] || fail "waited for a step never run: $CODE: $OUT"
  (cd "$T" && exec bash "$WIZ" run 1 >/dev/null 2>&1) & local first=$!
  await test -s "$DIR/runner"; kill "$first"; wait "$first"
  run_step 1 4; expect_contains "$OUT" "wizard.sh wait 1"
  closed; resume
  [ -e "$DIR/running" ] || fail "cleared a step that is running"
  expect_contains "$(cat "$T/herdr.log")" "wait\\ 1"
  : >"$T/waited"; (cd "$T" && bash "$WIZ" wait 1 >"$T/wait" 2>&1; echo $? >"$T/waited") &
  sleep 0.3; expect_empty "$(cat "$T/waited")"
  touch "$T/go"; await test -s "$T/waited"
  expect_eq "$(cat "$T/waited") $(wc -l <"$T/runs")" "0 1"
  expect_contains "$(cat "$T/wait")" "step 1 done"
  wiz wait 1; [ "$CODE" = 0 ] || fail "wait on an ended step: $CODE: $OUT"
}

test_a_running_step_is_not_taken_for_dead_when_COLUMNS_is_narrow() {
  export COLUMNS=20
  setup_wizard; commands 'sleep 0.5' true; start; approve; run_step 1 0
  expect_contains "$OUT" "step 1 done"
}

test_waiting_on_a_failed_step_ends_as_the_run_would() {
  setup_wizard; commands 'exit 7'; start; approve; run_step 1 5
  wiz wait 1; [ "$CODE" = 5 ] || fail "wait: $CODE: $OUT"
  expect_contains "$OUT" "command exit 7"
}

test_a_wizard_with_every_step_done_but_no_outcome_is_resumed_to_finish_it() {
  setup_wizard; commands "echo ran >>'$T/runs'::echo v >>'$T/verifies'" true; start_for_boss; approve; run_step 1 0
  wiz question skip 2; answer "$OUT" Approve 'Approve Decline Abort'; wiz skip 2
  closed; wiz list; expect_contains "$OUT" "1/2 (1 skipped)  stopped"
  tab_open wizard:rotate-the-api-key; wiz list; expect_contains "$OUT" "1/2 (1 skipped)  running"
  rm "$T/tabs"; resume
  expect_contains "$(cat "$T/herdr.log")" "wizard.sh\\ finish"
  run_step 1 4; wiz verify 1; [ "$CODE" = 4 ] || fail "verified again: $CODE: $OUT"
  expect_eq "$(wc -l <"$T/runs") $(wc -l <"$T/verifies")" "1 1"
  finish
  expect_eq "$(boss_mail)" "done: wizard rotate-the-api-key: all is rotated"
}

test_a_resumed_wizard_gets_the_mail_that_waited_and_mails_its_caller_again() {
  setup_wizard; start_for_boss; close_tab; await boss_has_mail; boss_mail >/dev/null
  bash "$MAIL" send "$BOX" "while you were away"
  closed; resume
  expect_contains "$(cat "$T/herdr.log")" "pane run p2 bash\\ "
  expect_eq "$(cat "$T/state/herr-nilsson/mail/$BOX/pane")" p1
  stop_hook; expect_contains "$(jq -r .reason <<<"$OUT")" "while you were away"
  close_tab; await boss_has_mail
  expect_contains "$(boss_mail)" "stopped: wizard rotate-the-api-key"
}

test_a_stale_running_marker_holds_no_mail_after_a_resume() {
  setup_wizard; start
  echo 1 >"$DIR/running"; echo $$ >"$DIR/runner"
  bash "$MAIL" send "$BOX" waiting; stop_hook; expect_empty "$OUT"
  closed; resume
  stop_hook; expect_contains "$(jq -r .reason <<<"$OUT")" waiting
}

test_a_resume_that_fails_to_open_keeps_the_state_and_mails_no_second_stopped() {
  setup_wizard; start_for_boss; closed; touch "$T/rename-fails"
  # The stand-in's closing tab hangs up the plan view it was told to start, as herdr would.
  HERDR_PANE_ID=p2 bash "$WIZ" view --watch "$DIR" >"$T/view" 2>&1 & local watcher=$!
  await grep -q Rotate "$T/view"
  wiz resume rotate-the-api-key; [ "$CODE" != 0 ] || fail "resumed: $OUT"
  kill -HUP "$watcher"; wait "$watcher"; sleep 1
  expect_empty "$(boss_mail)"
  expect_eq "$(cat "$DIR/caller")" boss
}
