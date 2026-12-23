# pb attention: which Claude sessions in herdr wait for the user. Hooks record per pane, the command decides.

ATTENTION="$REPO/plugins/pb/bin/attention"
SID=11111111-1111-1111-1111-111111111111

# A stand-in herdr: `agent list` and `pane list` answer from $T/agents.json and $T/panes.json;
# every call fails when $T/herdr-fails exists.
setup_attention() {
  mkdir -p "$T/bin"
  cat >"$T/bin/herdr" <<'EOF2'
#!/bin/bash
[ -f "$T/herdr-fails" ] && { echo "herdr: no server" >&2; exit 1; }
case "$1 $2" in
  "agent list") cat "$T/agents.json" ;;
  "pane list") cat "$T/panes.json" ;;
esac
EOF2
  chmod +x "$T/bin/herdr"
  export T PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" HERDR_PANE_ID=w1:p1 ATTENTION_NOW=1000
  unset CLAUDE_CODE_SESSION_ID
  herdr_shows idle
}

# herdr_shows STATUS [SESSION] [PANE]: one Claude session in that pane.
herdr_shows() {
  local pane=${3:-w1:p1}
  jq -n --arg s "$1" --arg sid "${2-$SID}" --arg p "$pane" '{result: {agents: [
    {agent: "claude", agent_status: $s, name: "kid", workspace_id: "w1", tab_id: "w1:t1", pane_id: $p, focused: false,
     agent_session: {kind: "id", value: $sid}}]}}' >"$T/agents.json"
  jq -n --arg p "$pane" '{result: {panes: [{pane_id: $p}]}}' >"$T/panes.json"
}

# titled TITLE: the terminal title herdr reports for the session.
titled() { jq --arg t "$1" '.result.agents[0].terminal_title = $t' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"; }

# hook EVENT [JSON-fields]: run pb's hooks for EVENT with that input, as Claude Code would.
hook() {
  local input
  input=$(jq -cn --arg e "$1" --arg sid "$SID" "{session_id: \$sid, hook_event_name: \$e} + {${2-}}")
  run_hook pb "$1" "$(jq -r '.tool_name // empty' <<<"$input")" <<<"$input"
  [ "$CODE" = 0 ] || fail "$1 hook exit $CODE: $ERR"
}
prompt() { hook UserPromptSubmit 'prompt: "go"'; }
stop() { # stop [last-message] [background-tasks-json] [crons-json]
  hook Stop "stop_hook_active: false, last_assistant_message: $(jq -n --arg m "${1-Done. What next?}" '$m'), background_tasks: ${2:-[]}, session_crons: ${3:-[]}"
}
ask() { hook PreToolUse 'tool_name: "AskUserQuestion", tool_input: {questions: [{question: "Tea or\ncoffee?"}]}'; }

list() { OUT=$("$ATTENTION" --json 2>"$T/err"); CODE=$?; [ "$CODE" = 0 ] || fail "list exit $CODE: $(cat "$T/err")"; }
waits() { list; expect_eq "$(jq -r '.[] | "\(.kind): \(.about)"' <<<"$OUT")" "$1"; }
quiet() { list; expect_eq "$(jq -c . <<<"$OUT")" "[]"; }

shell_task() { jq -cn --arg c "$1" '[{id: "b1", type: "shell", status: "running", description: "d", command: $c}]'; }

test_an_ended_turn_waits_with_all_the_list_names() {
  setup_attention; prompt; ATTENTION_NOW=1200 stop $'I changed it.\n\nShall I push?\n'
  list
  expect_eq "$(jq -c . <<<"$OUT")" '[{"name":"kid","workspace":"w1","tab":"w1:t1","pane":"w1:p1","since":1200,"kind":"ended","about":"Shall I push?"}]'
  OUT=$(ATTENTION_NOW=1500 "$ATTENTION")
  expect_eq "$OUT" "kid  w1 w1:t1 w1:p1  5m  ended: Shall I push?"
}

# The table's rows, in order.
test_a_dialog_herdr_shows_waits_as_question_or_permission() {
  setup_attention; prompt; ATTENTION_NOW=1100 ask; herdr_shows blocked
  waits "question: Tea or coffee?"
  expect_eq "$(jq '.[0].since' <<<"$OUT")" 1100
  prompt; ATTENTION_NOW=1300 hook PermissionRequest 'tool_name: "Bash", tool_input: {command: "rm x"}'
  waits "permission: permission to use Bash"
  expect_eq "$(jq '.[0].since' <<<"$OUT")" 1300
}
test_a_blocked_session_waits_even_with_no_record() {
  setup_attention; herdr_shows blocked
  waits "permission: a dialog is open"
}
test_a_working_session_does_not_wait() {
  setup_attention; prompt; stop; herdr_shows working
  quiet
}
test_a_session_never_prompted_does_not_wait() {
  setup_attention
  quiet
  "$ATTENTION" declare user "sign the thing" 2>/dev/null
  herdr_shows idle ""
  quiet
}
test_a_session_that_declared_the_user_waits_despite_a_running_job() {
  setup_attention; prompt
  CLAUDE_CODE_SESSION_ID=$SID "$ATTENTION" declare user "run the wizard step" || fail "declare failed"
  stop "Waiting." "$(shell_task 'sleep 900')"
  waits "declared: run the wizard step"
}
# herdr also says working for an idle prompt whose background command still runs; Claude's own title tells.
test_an_idle_title_outweighs_working_once_the_turn_is_over() {
  setup_attention; prompt; stop "Over to you." "$(shell_task 'mail.sh wait box')"
  herdr_shows working; titled "✳ Some work"
  waits "ended: Over to you."
  titled "◐ Some work"
  quiet
  prompt; titled "✳ Some work"
  quiet
}
test_a_session_that_declared_something_else_does_not_wait() {
  setup_attention; prompt
  "$ATTENTION" declare other "the merge train lands it" || fail "declare without CLAUDE_CODE_SESSION_ID failed"
  stop
  quiet
  prompt; stop "Now what?"
  waits "ended: Now what?"
}
test_an_all_done_session_does_not_wait() {
  setup_attention; prompt; stop $'Merged.\n\n⚑ All done, delete session\n'
  quiet
  prompt; stop $'⚑ All done, delete session\nOne more thing?'
  waits "ended: One more thing?"
}
test_a_running_job_or_scheduled_wake_does_not_wait() {
  setup_attention; prompt; stop x "$(shell_task 'npm test')"
  quiet
  stop x '[{"id":"a1","type":"subagent","status":"running","description":"review"}]'
  quiet
  stop x '[]' '[{"id":"c1","schedule":"0 9 * * *","recurring":false,"prompt":"check"}]'
  quiet
}
test_the_mail_listener_alone_does_not_count_as_a_running_job() {
  setup_attention; prompt; stop "Over to you." "$(shell_task 'bash /x/skills/herr-nilsson/mail.sh wait herr-nilsson-r 600')"
  waits "ended: Over to you."
  stop "Over to you." "$(shell_task '"$skill/mail.sh" wait ci-w1_p1')"
  waits "ended: Over to you."
}
test_a_turn_broken_off_by_an_api_error_or_an_interrupt_waits() {
  setup_attention; prompt
  hook StopFailure 'error: "rate_limit", last_assistant_message: "API Error: Rate limit reached"'
  waits "broken off: API Error: Rate limit reached"
  prompt; ATTENTION_NOW=1400 hook Interrupt 'source: "user", reason: "stop"'
  waits "broken off: interrupted"
  expect_eq "$(jq '.[0].since' <<<"$OUT")" 1400
  prompt
  waits "broken off: interrupted"
}

test_an_answered_question_is_gone() {
  setup_attention; prompt; ask; hook PostToolUse 'tool_name: "AskUserQuestion", tool_response: {}'
  herdr_shows blocked
  waits "permission: a dialog is open"
}
test_a_turn_started_by_a_finished_task_clears_the_record_and_declaration() {
  setup_attention; prompt; "$ATTENTION" declare user "old"; stop "old"
  hook UserPromptSubmit 'prompt: "<task-notification>done</task-notification>"'
  herdr_shows working; quiet
  stop "new"; herdr_shows done
  waits "ended: new"
}
test_a_session_sent_on_by_a_stop_hook_is_not_listed() {
  setup_attention; prompt
  mkdir -p "$T/state/herr-nilsson/mail/box/new" "$T/state/herr-nilsson/mail/box/tmp" "$T/state/herr-nilsson/mail/box/cur"
  echo w1:p1 >"$T/state/herr-nilsson/mail/box/pane"; echo hi >"$T/state/herr-nilsson/mail/box/new/1.msg"
  stop
  expect_contains "$OUT" '"block"'
  herdr_shows working
  quiet
}
test_a_cleared_session_in_the_same_pane_starts_quiet() {
  setup_attention; prompt; stop
  herdr_shows idle 22222222-2222-2222-2222-222222222222
  quiet
}
test_a_subagent_changes_nothing_and_outside_herdr_nothing_is_written() {
  setup_attention; prompt; stop "Main?"
  hook UserPromptSubmit 'agent_id: "a1", prompt: "x"'
  hook Stop 'agent_id: "a1", last_assistant_message: "sub", background_tasks: [], session_crons: []'
  hook PermissionRequest 'agent_id: "a1", tool_name: "Bash"'
  waits "ended: Main?"
  rm -rf "$T/state"
  HERDR_PANE_ID="" prompt; HERDR_PANE_ID="" stop; HERDR_PANE_ID="" ask
  [ ! -e "$T/state" ] || fail "wrote outside herdr: $(find "$T/state")"
  HERDR_PANE_ID="" "$ATTENTION" declare user x 2>/dev/null && fail "declared outside herdr"
  true
}
test_with_herdr_failing_the_hooks_exit_0_and_the_command_says_so() {
  setup_attention; touch "$T/herdr-fails"; prompt; stop
  OUT=$("$ATTENTION" 2>&1) && fail "listed without herdr: $OUT"
  expect_contains "$OUT" "herdr"
  rm "$T/herdr-fails"
  waits "ended: Done. What next?"
}
test_a_broken_record_or_input_never_fails_a_hook() {
  setup_attention; prompt
  echo '{oops' >"$T/state/pb/attention/w1:p1/$SID.json"
  stop "Again?"
  waits "ended: Again?"
  run_hook pb Stop <<<'not json'
  expect_eq "$CODE" 0
}
test_records_of_closed_panes_are_removed() {
  setup_attention; prompt; stop
  herdr_shows idle "$SID" w1:p2
  quiet
  [ ! -e "$T/state/pb/attention/w1:p1" ] || fail "record kept"
}
