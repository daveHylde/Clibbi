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
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"Clibbi"}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"w1:t1","label":"spec owner"}]}}' ;;
  "notification show") printf '%s | %s | %s %s\n' "$3" "$5" "$6" "$7" >>"$T/popups" ;;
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

test_a_broken_off_turn_waits_despite_an_earlier_declaration_for_something_else() {
  setup_attention; prompt; "$ATTENTION" declare other "CI"
  hook StopFailure 'error: "rate_limit", last_assistant_message: "API Error"'
  waits "broken off: API Error"
  prompt; "$ATTENTION" declare other "CI"; hook Interrupt 'source: "user", reason: "stop"'
  waits "broken off: interrupted"
  prompt; "$ATTENTION" declare user "sign"; hook Interrupt 'source: "user", reason: "stop"'
  waits "declared: sign"
}
test_an_answered_question_is_gone() {
  setup_attention; prompt; ask; hook PostToolUse 'tool_name: "AskUserQuestion", tool_response: {}'
  herdr_shows blocked
  waits "permission: a dialog is open"
}
test_a_subagents_permission_dialog_is_the_one_that_waits() {
  setup_attention; prompt; ATTENTION_NOW=1100 hook PermissionRequest 'tool_name: "Read"'
  ATTENTION_NOW=1500 hook PermissionRequest 'agent_id: "a1", tool_name: "Bash"'
  herdr_shows blocked
  waits "permission: permission to use Bash"
  expect_eq "$(jq '.[0].since' <<<"$OUT")" 1500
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
  waits "ended: Main?"
  rm -rf "$T/state"
  HERDR_PANE_ID="" prompt; HERDR_PANE_ID="" stop; HERDR_PANE_ID="" ask
  [ ! -e "$T/state/pb" ] || fail "wrote outside herdr: $(find "$T/state/pb")"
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

# round AT: one round of the watcher at that time; OUT is the popups it sent.
round() {
  rm -f "$T/popups"
  ATTENTION_NOW=$1 "$ATTENTION" round 2>"$T/err" || fail "round exit $?: $(cat "$T/err")"
  OUT=$(cat "$T/popups" 2>/dev/null)
}
pops() { round "$1"; expect_eq "$OUT" "$2"; }

# three_sessions: kid (w1:p1, since 1000), ann (w1:p2, since 900) and bob (w1:p3, since 1040), all with an ended turn.
three_sessions() {
  setup_attention
  local n pane name at
  for n in "1 kid 1000" "2 ann 900" "3 bob 1040"; do
    read -r pane name at <<<"$n"
    HERDR_PANE_ID=w1:p$pane prompt; HERDR_PANE_ID=w1:p$pane ATTENTION_NOW=$at stop "$name asks?"
  done
  jq -n --arg sid "$SID" '[["w1:p1","kid"],["w1:p2","ann"],["w1:p3","bob"]] | map({agent: "claude", agent_status: "idle",
    name: .[1], workspace_id: "w1", tab_id: "w1:t1", pane_id: .[0], focused: false, agent_session: {value: $sid}})
    | {result: {agents: .}}' >"$T/agents.json"
  jq -n '{result: {panes: [{pane_id: "w1:p1"}, {pane_id: "w1:p2"}, {pane_id: "w1:p3"}]}}' >"$T/panes.json"
}
focused() { jq --argjson f "$1" '.result.agents[0].focused = $f' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"; }

test_a_wait_is_pinged_after_a_minute_then_every_30_minutes_until_it_ends() {
  setup_attention; prompt; stop "Shall I push?"
  local popup="kid waits for you | ended: Shall I push? | --sound none"
  pops 1059 ""
  pops 1060 "$popup"
  pops 1061 ""
  pops 2859 ""
  pops 2860 "$popup"
  prompt; herdr_shows working
  pops 4660 ""
}
test_a_question_answered_within_a_minute_gives_no_popup() {
  setup_attention; prompt; ask; herdr_shows blocked
  pops 1030 ""
  hook PostToolUse 'tool_name: "AskUserQuestion", tool_response: {}'; herdr_shows working
  pops 1070 ""
}
test_a_new_question_in_the_same_session_is_a_new_wait() {
  setup_attention; prompt; ask; herdr_shows blocked
  pops 1060 "kid waits for you | question: Tea or coffee? | --sound none"
  ATTENTION_NOW=1100 ask
  pops 1159 ""
  pops 1160 "kid waits for you | question: Tea or coffee? | --sound none"
}
test_a_wait_that_ends_and_starts_again_has_its_own_first_minute() {
  setup_attention; prompt; stop "Well?"
  pops 1060 "kid waits for you | ended: Well? | --sound none"
  herdr_shows working; pops 1100 ""
  herdr_shows idle
  pops 1200 ""
  pops 1260 "kid waits for you | ended: Well? | --sound none"
}
test_a_dialog_without_any_record_is_pinged_a_minute_after_it_was_seen() {
  setup_attention; herdr_shows blocked
  pops 1000 ""
  pops 1060 "kid waits for you | permission: a dialog is open | --sound none"
}
test_a_dialog_without_any_record_counts_from_when_it_was_first_seen_not_from_the_turn() {
  setup_attention; prompt; herdr_shows blocked
  local popup="kid waits for you | permission: a dialog is open | --sound none"
  pops 5000 ""
  ATTENTION_NOW=5030 list; expect_eq "$(jq '.[0].since' <<<"$OUT")" 5000
  pops 5059 ""
  pops 5060 "$popup"
  ATTENTION_NOW=5100 list; expect_eq "$(jq '.[0].since' <<<"$OUT")" 5000
  pops 6859 ""
  pops 6860 "$popup"
  herdr_shows working; pops 7000 ""
  herdr_shows blocked
  ATTENTION_NOW=7100 list; expect_eq "$(jq '.[0].since' <<<"$OUT")" 7100
  pops 7100 ""
  pops 7160 "$popup"
}
test_a_focused_pane_is_pinged_only_after_focus_has_left() {
  setup_attention; prompt; stop "Well?"; focused true
  pops 1060 ""
  pops 1200 ""
  focused false
  pops 1201 "kid waits for you | ended: Well? | --sound none"
}
test_several_due_sessions_give_one_popup_longest_wait_first() {
  three_sessions
  pops 1100 "3 sessions wait for you | ann, kid, bob | --sound none"
}
test_the_others_that_wait_are_counted() {
  three_sessions
  pops 960 "ann waits for you | ended: ann asks? (2 others wait) | --sound none"
  rm "$T/state/pb/attention/pinged.json"; three_sessions
  pops 1060 "2 sessions wait for you | ann, kid (1 other waits) | --sound none"
}
test_many_names_are_shortened_to_fit() {
  three_sessions
  jq '.result.agents |= map(.name += "-" + ("x" * 45))' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"
  round 1100
  expect_eq "$OUT" "3 sessions wait for you | ann-$(printf 'x%.0s' {1..45}), kid-$(printf 'x%.0s' {1..45}), +1 more | --sound none"
}
test_a_popup_herdr_refused_is_tried_again() {
  setup_attention; prompt; stop "Well?"
  sed -i 's/"notification show") /"notification show") [ -f "$T\/busy" ] \&\& exit 1; /' "$T/bin/herdr"
  touch "$T/busy"; pops 1060 ""
  rm "$T/busy"; pops 1070 "kid waits for you | ended: Well? | --sound none"
}
# herdr exits 0 when it drops a popup: rate limited, busy, or no one attached.
test_a_popup_herdr_did_not_show_is_tried_again() {
  setup_attention; prompt; stop "Well?"
  sed -i 's/"notification show") /"notification show") [ -f "$T\/busy" ] \&\& { echo "{\\"result\\":{\\"shown\\":false}}"; exit 0; }; /' "$T/bin/herdr"
  touch "$T/busy"; pops 1060 ""
  rm "$T/busy"; pops 1070 "kid waits for you | ended: Well? | --sound none"
}
test_an_unnamed_session_is_called_by_its_workspace_and_tab() {
  setup_attention; prompt; stop "Well?"; titled "✳ Some work"
  jq 'del(.result.agents[0].name)' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"
  list; expect_eq "$(jq -r '.[0].name' <<<"$OUT")" "Clibbi / spec owner"
  pops 1060 "Clibbi / spec owner waits for you | ended: Well? | --sound none"
}

# The watcher itself, against the stand-in herdr, a round every 0.1s; whatever a test starts is killed with it.
setup_watcher() {
  setup_attention
  export ATTENTION_WATCH=1 ATTENTION_EVERY=0.1
  trap 'pkill -f "$T/.*attention watch"' EXIT
}
# watchers: how many watcher processes run here (a setsid session each, its subshells included).
watchers() {
  local pids; pids=$(pgrep -d, -f "$T/.*attention watch") || { echo 0; return; }
  ps -o sid= -p "$pids" | sort -u | wc -l
}
eventually() { local i; for i in {1..50}; do eval "$1" && return; sleep 0.1; done; fail "never: $1"; }
# asked: how often the watcher has asked herdr, once counting_rounds.
counting_rounds() { sed -i 's/"agent list") /"agent list") echo >>"$T\/asked"; /' "$T/bin/herdr"; }
asked() { cat "$T/asked" 2>/dev/null | wc -l; }
running_version() { cut -d' ' -f1 "$T/state/pb/attention/watcher" 2>/dev/null; }
running_pid() { cut -d' ' -f2 "$T/state/pb/attention/watcher" 2>/dev/null; }

test_two_sessions_starting_at_once_leave_one_watcher() {
  setup_watcher
  prompt & HERDR_PANE_ID=w1:p2 prompt & wait
  eventually '[ "$(watchers)" = 1 ]'
  sleep 0.5; prompt
  sleep 0.5; expect_eq "$(watchers)" 1
}
test_the_watcher_pings_and_ends_with_the_last_claude_session() {
  setup_watcher; ATTENTION_WATCH=0 prompt; ATTENTION_WATCH=0 ATTENTION_NOW=900 stop "Well?"
  prompt; ATTENTION_WATCH=0 ATTENTION_NOW=900 stop "Well?"
  eventually '[ -s "$T/popups" ]'
  echo '{"result":{"agents":[]}}' >"$T/agents.json"
  eventually '[ "$(watchers)" = 0 ]'
}
test_the_watcher_survives_one_failed_answer_and_gives_up_on_a_dead_herdr() {
  setup_watcher; counting_rounds
  sed -i '2i [ "$1 $2" = "agent list" ] \&\& [ -f "$T/fail-once" ] \&\& { rm "$T/fail-once"; exit 1; }' "$T/bin/herdr"
  touch "$T/fail-once"; prompt
  eventually '[ ! -e "$T/fail-once" ] && [ "$(asked)" -ge 3 ]'
  expect_eq "$(watchers)" 1
  touch "$T/herdr-fails"
  eventually '[ "$(watchers)" = 0 ]'
}
test_a_newer_plugin_takes_the_watch_over() {
  setup_watcher; prompt
  eventually '[ -n "$(running_version)" ]'
  local old; old=$(running_pid)
  jq '.version = "99.0.0"' "$CLAUDE_PLUGIN_ROOT/.claude-plugin/plugin.json" >"$T/a" &&
    mv "$T/a" "$CLAUDE_PLUGIN_ROOT/.claude-plugin/plugin.json"
  prompt
  eventually '[ "$(running_version)" = 99.0.0 ] && [ "$(watchers)" = 1 ]'
  [ "$(running_pid)" != "$old" ] || fail "same watcher"
}

# herr-nilsson's session and its decisions file; HOME is the test's own, never this machine's.
as_herr_nilsson() { # as_herr_nilsson WAITING-JSON
  export HOME="$T/home"
  mkdir -p "$HOME/.claude/herr-nilsson"
  echo "{\"waiting\": $1}" >"$HOME/.claude/herr-nilsson/o_Itf.Toll.decisions.json"
  jq '.result.agents[0].name = "herr-nilsson-itf-toll"' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"
}

test_herr_nilsson_waits_for_the_user_only_while_its_queue_has_an_item() {
  setup_attention; prompt; ATTENTION_NOW=1200 stop "Queue is empty."
  as_herr_nilsson '[]'
  quiet
  as_herr_nilsson '[{"what": "merge #4?", "since": 1}, {"what": "sign"}]'
  list
  expect_eq "$(jq -c '.[] | {kind, about, since}' <<<"$OUT")" '{"kind":"queue","about":"merge #4?","since":1200}'
  "$ATTENTION" declare other "the merge train lands #4" || fail "declare failed"
  waits "queue: merge #4?"
  herdr_shows working
  as_herr_nilsson '[{"what": "merge #4?"}]'
  quiet
}

# status STATUS: change what herdr shows, keeping the session's name.
status() { jq --arg s "$1" '.result.agents[0].agent_status = $s' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"; }
# mail_turn FROM TO: a turn that mail woke, leaving the queue as it is.
mail_turn() { ATTENTION_NOW=$1 prompt; status working; round "$1"; expect_eq "$OUT" ""; ATTENTION_NOW=$2 stop "Noted."; status idle; }
since() { ATTENTION_NOW=$1 list; expect_eq "$(jq '.[0].since' <<<"$OUT")" "$2"; }

test_herr_nilssons_first_item_is_one_wait_across_its_working_turns() {
  setup_attention; prompt; stop "Noted."
  as_herr_nilsson '[{"what": "merge #4?", "since": "2026-12-23T09:00:00Z"}]'
  local popup="herr-nilsson-itf-toll waits for you | queue: merge #4? | --sound none"
  pops 1000 ""
  mail_turn 1020 1040
  since 1050 1000
  pops 1060 "$popup"
  mail_turn 1100 1200
  since 1250 1000
  pops 1300 ""
  mail_turn 2800 2850
  pops 2860 "$popup"
  as_herr_nilsson '[{"what": "sign", "since": "2026-12-23T10:00:00Z"}]'
  mail_turn 2900 3000
  since 3010 3000
  pops 3059 ""
  pops 3060 "herr-nilsson-itf-toll waits for you | queue: sign | --sound none"
}

test_a_session_that_mailed_waiting_waits_with_that_text_despite_a_dev_server() {
  setup_attention; prompt
  CLAUDE_CODE_SESSION_ID=$SID "$REPO/plugins/pb/skills/herr-nilsson/mail.sh" send herr-nilsson-r "from kid: waiting: run the wizard" >/dev/null 2>&1
  stop "Waiting." "$(shell_task 'npm run dev')"
  waits "declared: from kid: waiting: run the wizard"
}

test_a_named_herdr_server_keeps_its_own_records() {
  setup_attention; export HERDR_SOCKET_PATH="$T/herdr/sessions/named/herdr.sock"; prompt; stop "Named?"
  # The default server does not have this pane: it neither lists it nor prunes its record.
  herdr_shows idle "$SID" w1:p2
  HERDR_SOCKET_PATH="" quiet
  herdr_shows idle
  waits "ended: Named?"
}
test_the_default_herdr_server_keeps_the_default_state_folder() {
  setup_attention; export HERDR_SOCKET_PATH="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/herdr.sock"; prompt; stop
  [ -e "$T/state/pb/attention/w1:p1/$SID.json" ] || fail "moved: $(find "$T/state")"
}
