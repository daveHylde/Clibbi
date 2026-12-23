# pb herr-nilsson slots.mts and slot-hook.sh: the machine's slots, against stand-in herdr and gh, in temp dirs, with a set
# clock. Sessions are stand-in processes (SLOTS_OWNER_PID).

SLOTS="$REPO/plugins/pb/skills/herr-nilsson/slots.mts"
NOW=1800000000

# fake_slots: config, state, heavy and HOME under $T, a repo checkout, a fake herdr listing $T/agents.json and a fake
# gh: the spec/ branches in $T/refs-<repo>.json, what issue <n> blocks in $T/blocking-<n>.json, closed issues in
# $T/closed, and every call failing while $T/gh-fails exists.
fake_slots() {
  mkdir -p "$T/bin" "$T/config/slots" "$T/state" "$T/heavy" "$T/home"
  export HOME="$T/home" XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" SLOTS_HEAVY_DIR="$T/heavy"
  export SLOTS_NOW=$NOW PATH="$T/bin:$PATH" T
  printf '#!/bin/bash\n[ "$1 $2" = "agent list" ] && cat "$T/agents.json"\n' >"$T/bin/herdr"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
echo "$*" >>"$T/gh.log"
[ ! -f "$T/gh-fails" ] || { echo "HTTP 502" >&2; exit 1; }
name= number=
for a in "$@"; do case $a in name=*) name=${a#name=} ;; number=*) number=${a#number=} ;; esac; done
case "$*" in
  *refPrefix*) cat "$T/refs-$name.json" 2>/dev/null ||
    echo '{"data":{"repository":{"refs":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}}' ;;
  *blocking*) cat "$T/blocking-$number.json" 2>/dev/null ||
    echo '{"data":{"repository":{"issue":{"blocking":{"nodes":[]},"subIssues":{"nodes":[]}}}}}' ;;
  *issueOrPullRequest*)
    grep -o 'i[0-9]*:' <<<"$*" | tr -d 'i:' | while read -r n; do
      grep -qx "$n" "$T/closed" 2>/dev/null && state=CLOSED || state=OPEN
      echo "{\"i$n\":{\"state\":\"$state\"}}"
    done | jq -sc '{data: {repository: add}}' ;;
esac
EOF2
  chmod +x "$T/bin/herdr" "$T/bin/gh"
  unset PB_SPEC HERDR_PANE_ID CLAUDE_PROJECT_DIR SLOTS_OWNER_PID SLOTS_CMD SLOTS_WAIT_S SLOTS_POLL_S
  echo '{"result":{"agents":[]}}' >"$T/agents.json"
  checkout r; checkout other
  cd "$T/r" || exit 1
}
checkout() { git init -q "$T/$1" && git -C "$T/$1" remote add origin "https://github.com/o/$1.git"; }
machine_file() { printf '%s' "$1" >"$T/config/slots/$(uname -n).json"; }
herdr_names() { # herdr_names PANE NAME
  jq -n --arg p "$1" --arg n "$2" '{result: {agents: [{pane_id: $p, name: $n}]}}' >"$T/agents.json"
}
branches() { # branches REPO NAME[:PR-STATE]...
  local repo=$1; shift
  jq -n '{data: {repository: {refs: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: [$ARGS.positional[] | split(":")
    | {name: .[0], associatedPullRequests: {nodes: [.[1:][] | {state: .}]}}]}}}}' --args "$@" >"$T/refs-$repo.json"
}
# as SPEC PID: the hooks that follow are those of this session; "" is a session that is no spec's.
as() { export PB_SPEC=$1 SLOTS_OWNER_PID=${2:-$BASHPID}; }
hook() { # hook EVENT [MORE-INPUT-JSON] [MATCH]
  local more=${2-} input
  input=$(jq -nc --arg e "$1" --arg cwd "$PWD" --argjson more "${more:-null}" '{hook_event_name: $e, session_id: "s-\(env.PB_SPEC)", cwd: $cwd} + $more')
  run_hook pb "$1" "${3-}" <<<"$input"
}
tasks() { jq -nc '{background_tasks: [$ARGS.positional[] | {id: ., type: "subagent", status: "running"}]}' --args "$@"; }
starts_a_subagent() { SLOTS_WAIT_S=0 hook PreToolUse '{"tool_name":"Agent","tool_input":{}}' Agent; }
denied() { jq -r 'select(.hookSpecificOutput.permissionDecision == "deny") | .hookSpecificOutput.permissionDecisionReason' <<<"$OUT"; }
slots() { OUT=$("$SLOTS" "$@" 2>"$T/err"); CODE=$?; ERR=$(cat "$T/err"); }
claim() { slots claim spec --spec "$1" "${@:2}"; }
used() { slots status --json; jq .spec.used <<<"$OUT"; }
records() { cat "$T/state/slots/specs.json"; }

test_the_machine_file_gives_its_numbers() {
  fake_slots; machine_file '{"spec": 10, "agent": 24, "heavy": 2, "unfinishedSpecs": 20}'
  slots status --json
  expect_eq "$CODE $OUT$ERR" '0 {"spec":{"used":0,"total":10},"agent":{"total":24},"heavy":{"used":0,"total":2},"unfinishedSpecs":{"used":0,"limit":20}}'
}

test_no_machine_file_gives_the_defaults_without_a_warning() {
  fake_slots
  slots status
  expect_eq "$OUT" "spec slots 0/5 · agent slots 12 in all · heavy slots 0/2 · unfinished specs 0/10"
  expect_empty "$ERR"
}

test_a_broken_machine_file_gives_the_defaults_and_a_warning() {
  fake_slots
  for bad in '{nope' '{"spec":-1,"agent":1,"heavy":1,"unfinishedSpecs":1}' '{"spec":1.5,"agent":1,"heavy":1,"unfinishedSpecs":1}' 'null'; do
    machine_file "$bad"
    slots status --json
    expect_eq "$CODE $(jq -c '[.spec.total,.agent.total,.heavy.total,.unfinishedSpecs.limit]' <<<"$OUT")" "0 [5,12,2,10]"
    expect_contains "$ERR" "using 5 spec, 12 agent, 2 heavy, 10 unfinished specs"
  done
}

test_an_unreadable_heavy_directory_leaves_the_heavy_count_out() {
  fake_slots; touch "$T/heavy/slot.1"; chmod 000 "$T/heavy"
  slots status --json
  JSON="$CODE $(jq -c .heavy <<<"$OUT" 2>/dev/null)"
  slots status
  chmod 700 "$T/heavy"
  expect_eq "$JSON" '0 {"used":null,"total":2}'
  expect_eq "$CODE $OUT" "0 spec slots 0/5 · agent slots 12 in all · heavy slots 2 in all · unfinished specs 0/10"
}

test_heavy_slots_in_use_are_read_from_heavys_locks() {
  fake_slots; touch "$T/heavy/slot.1" "$T/heavy/slot.2"
  exec 8<"$T/heavy/slot.2"; flock 8
  slots status --json
  expect_eq "$(jq -c .heavy <<<"$OUT")" '{"used":1,"total":2}'
}

test_a_claim_with_no_free_slot_exits_3_and_says_why() {
  fake_slots; machine_file '{"spec":1,"agent":1,"heavy":1,"unfinishedSpecs":9}'
  claim 1; expect_eq "$CODE" 0
  claim 1; expect_eq "$CODE $(used)" "0 1"
  claim 2; expect_eq "$CODE" 3
  expect_contains "$ERR" "no free spec slot"
  slots release spec --spec 1; expect_eq "$CODE $(used)" "0 0"
  claim abc-22; expect_eq "$CODE $(records)" "0 [{\"repo\":\"o/r\",\"spec\":\"ABC-22\",\"at\":${NOW}000}]"
}

test_a_track_spec_is_written_by_its_key_and_holds_one_slot_with_its_session() {
  fake_slots; machine_file '{"spec":1,"agent":1,"heavy":1,"unfinishedSpecs":1}'
  claim abc-22
  export HERDR_PANE_ID=p1; herdr_names p1 specabc-22-owner
  as ''; hook UserPromptSubmit
  expect_eq "$(used)" 1
  claim abc-23; expect_eq "$CODE" 3
  expect_contains "$ERR" "o/r ABC-23 waits"
  expect_contains "$ERR" "held by o/r ABC-22"
  claim 7; expect_contains "$ERR" "o/r#7 waits"
}

test_the_record_format_is_pibbis() {
  fake_slots; machine_file '{"spec":2,"agent":1,"heavy":1,"unfinishedSpecs":9}'
  mkdir -p "$T/state/slots"
  # As Pibbi writes specs.json: a JSON array of repo, spec and time in milliseconds.
  printf '[{"repo":"O/Pi","spec":7,"at":%s000}]' $((NOW - 30)) >"$T/state/slots/specs.json"
  claim 42
  expect_eq "$CODE $(records)" "0 [{\"repo\":\"O/Pi\",\"spec\":7,\"at\":$((NOW - 30))000},{\"repo\":\"o/r\",\"spec\":42,\"at\":${NOW}000}]"
  claim 43; expect_eq "$CODE" 3
  [ -e "$T/state/slots/lock" ] || fail "no lock file"
}

test_a_spec_with_nothing_working_for_2_minutes_frees_its_slot() {
  fake_slots; machine_file '{"spec":1,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  claim 1
  SLOTS_NOW=$((NOW + 119)); expect_eq "$(used)" 1
  SLOTS_NOW=$((NOW + 120)); expect_eq "$(used)" 0
  claim 1; as 1; hook UserPromptSubmit
  SLOTS_NOW=$((NOW + 600)); expect_eq "$(used)" 1
  # Renewed in the shared records, so Pibbi counts it too.
  expect_eq "$(records)" "[{\"repo\":\"o/r\",\"spec\":1,\"at\":$((NOW + 600))000}]"
  hook Stop "$(tasks)"
  SLOTS_NOW=$((NOW + 719)); claim 2; expect_eq "$CODE" 3
  SLOTS_NOW=$((NOW + 720)); claim 2; expect_eq "$CODE $(used)" "0 1"
}

test_a_session_idle_with_a_running_background_subagent_keeps_its_slot() {
  fake_slots; claim 1; as 1
  hook UserPromptSubmit
  hook SubagentStart '{"agent_id":"a1"}'
  hook Stop "$(tasks a1)"
  SLOTS_NOW=$((NOW + 600)); expect_eq "$(used)" 1
  hook SubagentStop "$(tasks a1 | jq -c '. + {agent_id: "a1"}')"
  SLOTS_NOW=$((NOW + 721)); expect_eq "$(used)" 0
}

test_the_tasks_in_flight_correct_a_missed_start_or_stop() {
  fake_slots; claim 1; as 1
  hook SubagentStart '{"agent_id":"lost-stop"}'
  hook Stop "$(tasks unseen-start)"
  expect_eq "$(jq -r '[.[].id] | join(" ")' "$T/state/slots/slots.json")" unseen-start
}

test_a_spec_that_wakes_to_answer_a_mail_takes_no_slot() {
  fake_slots; as 1
  hook UserPromptSubmit; expect_eq "$CODE $OUT$ERR $(used)" "0  0"
  hook PreToolUse '{"tool_name":"SendMessage","tool_input":{"to":"main"}}' SendMessage
  hook Stop "$(tasks)"; expect_eq "$(used)" 0
}

test_a_killed_sessions_activity_is_gone_at_the_next_reading() {
  fake_slots; claim 1
  sleep 300 & local pid=$!
  as 1 "$pid"; hook UserPromptSubmit
  SLOTS_NOW=$((NOW + 600)); expect_eq "$(used)" 1
  kill "$pid"; wait "$pid"
  SLOTS_NOW=$((NOW + 721)); expect_eq "$(used)" 0
  expect_eq "$(cat "$T/state/slots/slots.json")" "[]"
}

test_an_ended_session_leaves_no_record() {
  fake_slots; claim 1; as 1
  hook UserPromptSubmit; hook SubagentStart '{"agent_id":"a1"}'
  hook SessionEnd '{"reason":"clear"}'
  expect_eq "$(cat "$T/state/slots/slots.json")" "[]"
}

test_the_record_of_a_working_agent_is_pibbis() {
  fake_slots; claim 1; as 1
  hook UserPromptSubmit
  local start; start=$(sed 's/.*) //' "/proc/$SLOTS_OWNER_PID/stat" | cut -d' ' -f20)
  expect_eq "$(jq -c . "$T/state/slots/slots.json")" \
    "[{\"kind\":\"agent\",\"pid\":$SLOTS_OWNER_PID,\"id\":\"main\",\"start\":\"$start\",\"who\":{\"repo\":\"o/r\",\"spec\":1},\"subagent\":false}]"
}

test_the_recorded_process_is_the_one_that_runs_the_hook() {
  fake_slots; mkdir -p "$T/state"
  local out
  out=$(cd "$T/r" && node -e '
    const { spawnSync } = require("node:child_process");
    spawnSync("bash", [process.argv[1]], { input: JSON.stringify({ hook_event_name: "UserPromptSubmit", session_id: "s", cwd: process.cwd() }) });
    const records = JSON.parse(require("node:fs").readFileSync(process.env.XDG_STATE_HOME + "/slots/slots.json"));
    console.log(records.map((r) => r.pid === process.pid).join());
  ' "$REPO/plugins/pb/skills/herr-nilsson/slot-hook.sh")
  expect_eq "$out" true
}

test_a_spec_with_no_free_slot_waits_and_goes_before_a_new_plan_item() {
  fake_slots; machine_file '{"spec":1,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  claim 1; as 2
  hook UserPromptSubmit
  starts_a_subagent
  expect_contains "$(denied)" "o/r#2 waits for a spec slot: 1/1 held by o/r#1"
  expect_contains "$(denied)" "make the same call again"
  SLOTS_NOW=$((NOW + 5)); slots release spec --spec 1
  claim 3; expect_eq "$CODE" 3
  expect_contains "$ERR" "o/r#2 goes first"
  starts_a_subagent
  expect_eq "$CODE [$OUT]" "0 []"
  expect_eq "$(records | jq -c '[.[].spec]')" "[2]"
  expect_eq "$(cat "$T/state/slots/line.json")" "[]"
}

test_a_waiting_subagent_call_goes_on_when_a_slot_is_freed_and_says_it_waited() {
  fake_slots; machine_file '{"spec":1,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  claim 1; as 2
  (SLOTS_WAIT_S=30 SLOTS_POLL_S=0.2 hook PreToolUse '{"tool_name":"Agent","tool_input":{}}' Agent; echo "$OUT" >"$T/waited") &
  local waiter=$!
  for _ in $(seq 100); do grep -q s-2 "$T/state/slots/line.json" 2>/dev/null && break; sleep 0.1; done
  slots release spec --spec 1
  wait "$waiter"
  OUT=$(cat "$T/waited")
  expect_eq "$(denied)" ""
  expect_contains "$(jq -r .systemMessage <<<"$OUT")" "for a spec slot: o/r#2 waits"
  expect_eq "$(records | jq -c '[.[].spec]')" "[2]"
}

test_a_wait_longer_than_the_hooks_time_limit_never_lets_a_spec_past_the_number() {
  fake_slots; machine_file '{"spec":1,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  claim 1; as 2
  SLOTS_WAIT_S=1 SLOTS_POLL_S=0.2 hook PreToolUse '{"tool_name":"Agent","tool_input":{}}' Agent
  expect_contains "$(denied)" "waits for a spec slot"
  hook SubagentStart '{"agent_id":"a1"}'
  expect_eq "$(used)" 1
  # The hook gives its answer before Claude Code cuts it off, which would let the call through.
  local limit; limit=$(jq '[.hooks.PreToolUse[].hooks[] | select(.args) | .timeout] | min' "$REPO/plugins/pb/hooks/hooks.json")
  local wait; wait=$(grep -o 'SLOTS_WAIT_S:-[0-9]*' "$REPO/plugins/pb/skills/herr-nilsson/slot-hook.sh" | grep -o '[0-9]*$')
  [ "$((wait + 15))" -lt "$limit" ] || fail "waits $wait s of $limit"
}

test_a_waiter_that_gave_up_holds_no_one_back() {
  fake_slots; machine_file '{"spec":1,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  claim 1; as 2; starts_a_subagent
  slots release spec --spec 1
  SLOTS_NOW=$((NOW + 30)); claim 3; expect_eq "$CODE" 0
}

test_a_grilling_session_takes_no_spec_slot() {
  fake_slots; machine_file '{"spec":0,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  export HERDR_PANE_ID=p1; herdr_names p1 grill-slots; as ""
  hook UserPromptSubmit; starts_a_subagent; expect_eq "$CODE [$OUT]" "0 []"
  hook SubagentStart '{"agent_id":"a1"}'
  expect_eq "$(used) $(jq -c '[.[].who] | unique' "$T/state/slots/slots.json")" '0 ["own"]'
}

test_a_session_is_a_specs_by_its_herdr_name() {
  fake_slots; export HERDR_PANE_ID=p1; as ""
  herdr_names p1 spec7-t12; starts_a_subagent
  herdr_names p1 specabc-22-owner; cd "$T/other" || exit 1; starts_a_subagent
  expect_eq "$(records | jq -c '[.[] | [.repo, .spec]]')" '[["o/r",7],["o/other","ABC-22"]]'
}

test_a_failing_slot_command_leaves_the_session_working_and_says_so_once() {
  fake_slots; as 1
  mkdir -p "$T/state/slots"; echo garbage >"$T/state/slots/specs.json"
  starts_a_subagent
  expect_eq "$CODE [$(denied)]" "0 []"
  expect_contains "$(jq -r .systemMessage <<<"$OUT")" "works on without it: slots:"
  hook UserPromptSubmit; expect_eq "$CODE [$OUT]" "0 []"
  SLOTS_CMD="$T/bin/nothing" PB_SPEC=9 starts_a_subagent
  expect_eq "$CODE [$(denied)]" "0 []"
}

test_at_the_limit_only_a_spec_that_blocks_a_started_one_starts() {
  fake_slots; machine_file '{"spec":5,"agent":9,"heavy":1,"unfinishedSpecs":2}'
  branches r 5-five 6-six:OPEN 7-merged:MERGED 8-left-behind
  echo 8 >"$T/closed"
  slots status --json; expect_eq "$(jq -c .unfinishedSpecs <<<"$OUT")" '{"used":2,"limit":2}'
  claim 9; expect_eq "$CODE" 4
  expect_contains "$ERR" "limit on unfinished specs (2 of 2)"
  # A ticket of #10 blocks a ticket of #5.
  jq -n '{data: {repository: {issue: {blocking: {nodes: []}, subIssues: {nodes: [{blocking: {nodes: [{number: 51, state: "OPEN",
    repository: {nameWithOwner: "o/r"}, parent: {number: 5, repository: {nameWithOwner: "o/r"}}}]}}]}}}}}' >"$T/blocking-10.json"
  claim 10; expect_eq "$CODE $ERR" "0 "
  claim 5; expect_eq "$CODE" 0
  claim 11 --started; expect_eq "$CODE" 0
}

test_a_count_that_cannot_be_made_starts_no_new_spec() {
  fake_slots; touch "$T/gh-fails"
  claim 1; expect_eq "$CODE" 5
  expect_contains "$ERR" "cannot be counted"
  claim 1 --started; expect_eq "$CODE" 0
  slots status --json; expect_eq "$CODE $(jq -c .unfinishedSpecs <<<"$OUT")" '0 {"used":null,"limit":10}'
}

test_claims_at_once_never_go_over_the_machines_number() {
  fake_slots; machine_file '{"spec":3,"agent":1,"heavy":1,"unfinishedSpecs":99}'
  for i in $(seq 1 12); do
    (cd "$T/$([ $((i % 2)) = 0 ] && echo r || echo other)" && "$SLOTS" claim spec --spec "$i" >/dev/null 2>&1; echo $? >>"$T/codes") &
  done
  wait
  expect_eq "$(sort "$T/codes" | uniq -c | xargs)" "3 0 9 3"
  expect_eq "$(records | jq length)" 3
}

test_unreadable_slots_fail_with_the_reason() {
  fake_slots
  mkdir -p "$T/state/slots"; echo 'garbage' >"$T/state/slots/specs.json"
  claim 1; expect_eq "$CODE" 1
  expect_contains "$ERR" "slots:"
  expect_eq "$(records)" garbage
}

test_pause_prints_the_reason_in_the_repos_standing_orders() {
  fake_slots
  slots pause; expect_eq "$CODE [$OUT]" "0 []"
  mkdir -p "$T/home/.claude/herr-nilsson"
  printf '# orders\n- pause: release freeze\n' >"$T/home/.claude/herr-nilsson/o_r.orders.md"
  slots pause; expect_eq "$OUT" "paused: release freeze"
}

test_bad_arguments_exit_2() {
  fake_slots
  for args in "" "claim spec" "claim spec --spec x" "claim agent --spec 1" "status --yaml" report "gate --pid x"; do
    slots $args; expect_eq "$args: $CODE" "$args: 2"
  done
}

# The heavy line, as `heavy` asks it: a job is a process of its own.
job() { sleep 300 >/dev/null 2>&1 & JOB=$!; }
turn() { # turn PID SPEC HELD [FLAG...]: the job of PID, "" for a session that is no spec's, asks who is next
  PB_SPEC=$2 slots line turn heavy --pid "$1" --id heavy --held "$3" "${@:4}"
}
plan() { # plan REPO REF...: the plan in herr-nilsson's decisions file
  local repo=$1; shift
  mkdir -p "$T/home/.claude/herr-nilsson"
  jq -n '{version: 1, plan: [$ARGS.positional[] | {item: "work (\(.))"}]}' --args "$@" >"$T/home/.claude/herr-nilsson/o_$repo.decisions.json"
}
# line_up SPEC...: a job each, a second apart, while every slot is busy; JOBS holds their processes.
line_up() {
  local spec
  JOBS=()
  for spec; do
    job; JOBS+=("$JOB")
    SLOTS_NOW=$((SLOTS_NOW + 1)); turn "$JOB" "$spec" 9
  done
}
# order SPEC...: the order the jobs of line_up get their one free slot in, as they are told how many are ahead.
order() {
  local i=0 spec answers=""
  for spec; do
    turn "${JOBS[i]}" "$spec" 0
    case $OUT in next*) answers+="${spec:-own}=0 " ;; *) answers+="${spec:-own}=${OUT##* } " ;; esac
    i=$((i + 1))
  done
  echo "$answers"
}

test_the_users_own_jobs_go_first_then_specs_in_plan_order_then_the_rest_by_age() {
  fake_slots; machine_file '{"spec":9,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  plan r '#1' '#2'
  line_up 8 2 7 1 ""
  expect_eq "$(order 8 2 7 1 "")" "8=3 2=2 7=4 1=1 own=0 "
}

test_a_job_that_has_waited_10_minutes_goes_first() {
  fake_slots; machine_file '{"spec":9,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  line_up 8
  job; turn "$JOB" "" 0
  expect_eq "$OUT" "next 1"
  turn "${JOBS[0]}" 8 0 --waited 0; expect_eq "$OUT" "wait 1 1"
  # It has asked all along, and 10 minutes have passed since it came.
  local own=$JOB
  SLOTS_NOW=$((NOW + 601)); turn "${JOBS[0]}" 8 1
  turn "$own" "" 0; expect_eq "$OUT" "wait 1 1"
  turn "${JOBS[0]}" 8 0; expect_eq "$OUT" "next 1"
  # The wait before its first question counts too.
  job; turn "$JOB" 9 0 --waited 700; expect_eq "$OUT" "next 1"
}

test_an_order_that_cannot_be_told_is_first_come_first_served() {
  fake_slots; machine_file '{"spec":9,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  mkdir -p "$T/home/.claude/herr-nilsson"; echo '{nope' >"$T/home/.claude/herr-nilsson/o_r.decisions.json"
  line_up 8 ""
  expect_eq "$(order 8 "")" "8=0 own=1 "
  rm "$T/home/.claude/herr-nilsson/o_r.decisions.json" "$T/state/slots/line.json"
  # herdr cannot say whom a job works for.
  export HERDR_PANE_ID=p1; echo garbage >"$T/agents.json"
  line_up 8 ""
  expect_eq "$(order 8 "")" "8=0 own=1 "
}

test_no_more_jobs_are_next_than_there_are_free_slots() {
  fake_slots; machine_file '{"spec":9,"agent":9,"heavy":2,"unfinishedSpecs":9}'
  line_up "" "" ""
  expect_eq "$(order "" "" "")" "own=0 own=0 own=2 "
  turn "${JOBS[0]}" "" 2; expect_eq "$OUT" "wait 2 0"
  turn "${JOBS[1]}" "" 1; expect_eq "$OUT" "wait 2 1"
}

test_the_machine_file_changes_the_heavy_slots_without_a_restart() {
  fake_slots; machine_file '{"spec":9,"agent":9,"heavy":1,"unfinishedSpecs":9}'
  job; turn "$JOB" "" 1; expect_eq "$OUT" "wait 1 0"
  machine_file '{"spec":9,"agent":9,"heavy":3,"unfinishedSpecs":9}'
  turn "$JOB" "" 1; expect_eq "$OUT" "next 3"
  # A job's own number (HEAVY_SLOTS) counts for it alone.
  turn "$JOB" "" 1 --slots 1; expect_eq "$OUT" "wait 1 0"
}

test_a_heavy_job_of_a_spec_without_a_spec_slot_takes_one_before_it_runs() {
  fake_slots; machine_file '{"spec":1,"agent":9,"heavy":2,"unfinishedSpecs":9}'
  claim 1
  job; turn "$JOB" 2 0; expect_eq "$OUT" "wait 2 1"
  expect_eq "$(records | jq -c '[.[].spec]')" "[1]"
  claim 3; expect_eq "$CODE" 3
  # It holds no one back who needs no spec slot.
  local waiting=$JOB
  job; turn "$JOB" "" 1; expect_eq "$OUT" "next 2"
  slots release spec --spec 1
  turn "$waiting" 2 0; expect_eq "$OUT" "next 2"
  expect_eq "$(records | jq -c '[.[].spec]')" "[2]"
}

test_a_spec_works_while_its_heavy_job_waits_or_runs() {
  fake_slots; claim 1
  job; turn "$JOB" 1 9
  local s
  for s in 25 50 75 100 125 150; do SLOTS_NOW=$((NOW + s)); turn "$JOB" 1 9; done
  expect_eq "$(used)" 1
  turn "$JOB" 1 0; expect_eq "$OUT" "next 2"
  slots line leave heavy --pid "$JOB" --id heavy; expect_eq "$CODE $OUT$ERR" "0 "
  SLOTS_NOW=$((NOW + 3000)); expect_eq "$(used)" 1
  # A running job is ahead of no one.
  local running=$JOB
  job; turn "$JOB" "" 1; expect_eq "$OUT" "next 2"
  kill "$running"; wait "$running"
  SLOTS_NOW=$((NOW + 3121)); expect_eq "$(used)" 0
}

test_the_line_answers_heavys_two_calls_and_nothing_else() {
  fake_slots; job
  local args
  for args in "line" "line size --repo o/r -- true" "line turn heavy --pid $JOB --id heavy" "line turn agent --pid $JOB --id a --held 0" "line leave heavy --id heavy"; do
    slots $args; expect_eq "$args: $CODE [$OUT]" "$args: 2 []"
  done
  turn 999999999 "" 0; expect_eq "$CODE [$OUT]" "1 []"
}

test_at_the_limit_a_track_spec_that_blocks_a_started_one_starts() {
  fake_slots; machine_file '{"spec":5,"agent":9,"heavy":1,"unfinishedSpecs":1}'
  branches r abc-5-five:OPEN
  # tingfinn lists the queue's open issues, with their parents and blockers.
  printf '#!/bin/bash\n[ "$*" = "issue list --repo o/r" ] && cat "$T/issues.json"\n' >"$T/bin/tingfinn"
  chmod +x "$T/bin/tingfinn"; export TINGFINN="$T/bin/tingfinn"
  issue() { jq -nc --arg r "$1" --arg p "${2-}" --arg b "${3-}" '{ref: $r, parent: $p, blockers: ($b | split(" "))}'; }
  { issue ABC-5; issue ABC-51 ABC-5 ABC-101; issue ABC-10; issue ABC-101 ABC-10; issue ABC-11; } | jq -s '{issues: .}' >"$T/issues.json"
  claim ABC-11; expect_eq "$CODE" 4
  claim ABC-10; expect_eq "$CODE $ERR" "0 "
  rm "$T/issues.json"; slots release spec --spec ABC-10
  claim ABC-10; expect_eq "$CODE" 4
}

test_status_says_when_new_work_is_paused_and_what_cannot_be_read() {
  fake_slots; touch "$T/gh-fails"
  mkdir -p "$T/home/.claude/herr-nilsson"
  printf -- '- pause: release freeze\n' >"$T/home/.claude/herr-nilsson/o_r.orders.md"
  slots status --json
  expect_eq "$CODE $(jq -c '[.paused, .unfinishedSpecs, .agent]' <<<"$OUT")" '0 ["release freeze",{"used":null,"limit":10},{"total":12}]'
}
