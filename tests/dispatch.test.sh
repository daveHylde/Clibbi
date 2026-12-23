# pb herr-nilsson skill: dispatch.sh starts plan work in herdr; ci-watch.sh waits for CI and mails the result.

DISPATCH="$REPO/plugins/pb/skills/herr-nilsson/dispatch.sh"
CIWATCH="$REPO/plugins/pb/skills/herr-nilsson/ci-watch.sh"

# A fake herdr answering list calls from $T/herdr/<verb>.json and logging every call to $T/herdr.log;
# `agent rename` fails when $T/herdr/rename-fails exists, and `agent start` sources $T/herdr/on-start, then fails when
# $T/herdr/start-fails exists. A fake gh lists $T/gh-prs.json and answers issue N's blocked_by lookup from
# $T/blocked/N.json (default: none), failing when that file starts with "gh:". The slot command is the real one, on an
# empty machine file and records under $T, in a checkout of o/r.
setup_dispatch() {
  mkdir -p "$T/bin" "$T/herdr" "$T/board"
  echo '{"result":{"agents":[{"name":"herr-nilsson-r","workspace_id":"w1","tab_id":"t1","pane_id":"p1"}]}}' >"$T/herdr/agents.json"
  echo '{"result":{"tabs":[{"tab_id":"t1","label":"herr-nilsson"}]}}' >"$T/herdr/tabs.json"
  echo '[]' >"$T/gh-prs.json"
  cat >"$T/bin/herdr" <<'EOF2'
#!/bin/bash
printf '%q ' "$@" >>"$T/herdr.log"; echo >>"$T/herdr.log"
case "$1 $2" in
  "agent list") cat "$T/herdr/agents.json" ;;
  "tab list") cat "$T/herdr/tabs.json" ;;
  "workspace list") cat "$T/herdr/workspaces.json" 2>/dev/null || echo '{"result":{"workspaces":[]}}' ;;
  "tab create") echo '{"result":{"tab":{"tab_id":"t9"},"root_pane":{"pane_id":"p9"}}}' ;;
  "agent rename") [ ! -f "$T/herdr/rename-fails" ] ;;
  "agent start")
    [ ! -f "$T/herdr/on-start" ] || . "$T/herdr/on-start"
    [ ! -f "$T/herdr/start-fails" ] ;;
esac
EOF2
  mkdir -p "$T/blocked"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
[ "$1" = api ] || exec cat "$T/gh-prs.json"
n=${2#*/issues/} n=${n%%/*}
f=$T/blocked/$n.json
[ -f "$f" ] || { echo '[]'; exit; }
cat "$f"
! grep -q '^gh:' "$f"
EOF2
  chmod +x "$T/bin/herdr" "$T/bin/gh"
  git init -q "$T"
  git -C "$T" config remote.origin.url https://github.com/o/r.git
  mkdir -p "$T/config/slots" "$T/heavy" "$T/home"
}
machine() { printf '{"spec":%s,"agent":12,"heavy":2,"unfinishedSpecs":10}' "$1" >"$T/config/slots/$(uname -n).json"; }
plans() { # plans N...: plan items in this order
  jq -n '{version: 1, repo: "o/r", plan: [$ARGS.positional[] | {item: "Do \(.) (#\(.))"}]}' --args "$@" >"$T/board/o_r.decisions.json"
}
started() { grep -o '^agent start [^ ]*' "$T/herdr.log" 2>/dev/null | awk '{print $3}' | xargs; }
specs_recorded() { jq -c '[.[].spec]' "$T/state/slots/specs.json" 2>/dev/null; }
plan() { jq -n --arg i "$1" '{version: 1, repo: "o/r", plan: [{item: $i}]}' >"$T/board/o_r.decisions.json"; }
# plan_items JSON: a plan of those entries, as herr-nilsson writes them
plan_items() { jq -n --argjson p "$1" '{version: 1, repo: "o/r", plan: $p}' >"$T/board/o_r.decisions.json"; }
label() { grep '^tab create' "$T/herdr.log" | sed 's/.*--label \(.*\) --no-focus.*/\1/; s/\\//g'; }
dispatch() {
  OUT=$(cd "$T" && T="$T" PATH="$T/bin:$PATH" HOME="$T/home" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/config" \
    SLOTS_HEAVY_DIR="$T/heavy" SLOTS_NOW="${NOW:-1800000000}" \
    bash "$DISPATCH" --notify "${NOTIFY:-herr-nilsson-r}" --decisions "$T/board/o_r.decisions.json" --sessions "$T/board/sessions.json" --once 2>&1)
  CODE=$?
}

test_a_dotted_repo_kicks_off_with_the_dashed_herr_nilsson_name() {
  setup_dispatch; plan 'Do the thing (#42)'
  echo '{"result":{"agents":[]}}' >"$T/herdr/agents.json"
  echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"[2] Itf.TollService"}]}}' >"$T/herdr/workspaces.json"
  NOTIFY=herr-nilsson-itf.tollservice dispatch
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  grep -q 'started\\ by\\ the\\ dispatcher\\ for\\ herr-nilsson-itf-tollservice' "$T/herdr.log" || fail "kickoff: $OUT $(cat "$T/herdr.log")"
}

test_a_branch_labelled_workspace_is_not_taken_for_the_repos() {
  setup_dispatch; plan 'Do the thing (#42)'
  echo '{"result":{"agents":[]}}' >"$T/herdr/agents.json"
  echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"feature/r"}]}}' >"$T/herdr/workspaces.json"
  dispatch
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  grep -q '^tab create' "$T/herdr.log" && fail "started in the branch's workspace: $(cat "$T/herdr.log")"
  expect_contains "$OUT" "no herdr workspace for herr-nilsson-r yet"
}

test_starts_the_first_plan_item_as_a_claude_spec_owner_with_its_kickoff() {
  setup_dispatch; plan 'Do the thing (#42)'
  dispatch
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  grep -q '^agent start spec42-owner --kind claude --pane p9 -- .*/implement-spec\\ 42\\ subagents' "$T/herdr.log" ||
    fail "no claude start with the kickoff: $(cat "$T/herdr.log")"
  grep -q 'started\\ by\\ the\\ dispatcher\\ for\\ herr-nilsson-r' "$T/herdr.log" || fail "kickoff lacks the started-by line"
  grep -q '^agent rename p9 spec42-owner' "$T/herdr.log" || fail "not renamed"
  jq -e '.kids[0] | .name == "spec42-owner" and .issue == 42 and .role == "implementation"' "$T/board/sessions.json" >/dev/null ||
    fail "sessions file: $(cat "$T/board/sessions.json" 2>&1)"
}

test_a_failed_rename_closes_the_tab_mails_herr_nilsson_and_records_nothing() {
  setup_dispatch; plan 'Do the thing (#42)'; touch "$T/herdr/rename-fails"
  dispatch
  grep -q '^tab close t9' "$T/herdr.log" || fail "tab left open: $(cat "$T/herdr.log")"
  grep -q 'could\\ not\\ start\\ spec42-owner' "$T/herdr.log" || fail "failure not mailed"
  [ ! -f "$T/board/sessions.json" ] || fail "recorded a session that did not start: $(cat "$T/board/sessions.json")"
}

test_a_failed_start_is_not_retried_inside_the_retry_window() {
  setup_dispatch; plan 'Do the thing (#42)'; touch "$T/herdr/rename-fails"
  dispatch; : >"$T/herdr.log"
  dispatch
  grep -q '^agent start' "$T/herdr.log" && fail "retried at once"
  true
}

test_an_unknown_agent_is_reported_once() {
  setup_dispatch; echo '{"version":1,"plan":[]}' >"$T/board/o_r.decisions.json"
  jq '.result.agents += [{"name":"stray","workspace_id":"w1","tab_id":"t1","pane_id":"p2"}]' "$T/herdr/agents.json" >"$T/a" && mv "$T/a" "$T/herdr/agents.json"
  dispatch; dispatch
  [ "$(grep -c 'new\\ agent\\ stray' "$T/herdr.log")" = 1 ] || fail "not reported exactly once: $(cat "$T/herdr.log")"
}

test_a_merged_spec_pr_keeps_its_item_from_starting() {
  setup_dispatch; plan 'Do the thing (#42)'
  echo '[{"number":5,"headRefName":"spec/42-thing","state":"MERGED"}]' >"$T/gh-prs.json"
  dispatch
  grep -q '^agent start' "$T/herdr.log" && fail "started merged work"
  true
}

test_a_plan_items_issue_is_the_last_one_in_parentheses() {
  setup_dispatch; plan 'Follow up on #5 (#12)'
  dispatch
  expect_eq "$(started)" "spec12-owner"
  setup_dispatch; rm "$T/herdr.log" "$T/board/sessions.json"; plan 'Redo (#5) (#12)'
  dispatch
  expect_eq "$(started)" "spec12-owner"
}

test_an_item_with_an_open_blocker_is_skipped_for_the_next_startable_one() {
  setup_dispatch; machine 1; plan_items '[{"item": "First (#41)"}, {"item": "Second (#42)"}]'
  echo '[{"number":7,"state":"closed"},{"number":8,"state":"open"}]' >"$T/blocked/41.json"
  echo '[{"number":7,"state":"closed"}]' >"$T/blocked/42.json"
  dispatch
  expect_eq "$(started)" "spec42-owner"
  expect_contains "$OUT" "#41 waits: blocked by #8"
  expect_eq "$(specs_recorded)" "[42]"
}

test_a_failed_blocker_lookup_starts_nothing_for_that_item_and_logs_why() {
  local answer
  for answer in 'gh: HTTP 502' '{"message":"Not Found"}' ''; do
    setup_dispatch; plan 'Do the thing (#42)'
    printf '%s' "$answer" >"$T/blocked/42.json"
    dispatch
    [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
    grep -q '^tab create' "$T/herdr.log" && fail "started on [$answer]"
    expect_contains "$OUT" "could not read the blockers of #42: $answer"
  done
}

test_the_tab_is_labelled_with_the_items_short() {
  setup_dispatch; plan_items '[{"item": "Make the dispatcher start only what can start (#42)", "short": "dispatcher start"}]'
  dispatch
  expect_eq "$(label)" "#42 dispatcher start"
  jq -e '.kids[0].tab == "#42 dispatcher start"' "$T/board/sessions.json" >/dev/null || fail "$(cat "$T/board/sessions.json")"
}

test_without_short_the_tab_is_labelled_with_three_words_of_the_title() {
  setup_dispatch; plan 'Make the dispatcher start only what can start (#42)'
  dispatch
  expect_eq "$(label)" "#42 Make the dispatcher"
}

test_a_restart_relabels_the_tab_and_closes_the_old_one() {
  setup_dispatch; plan_items '[{"item": "Do the thing (#42)", "short": "thing"}]'
  jq -n '{version: 1, repo: "o/r", kids: [{name: "spec42-owner", role: "implementation", issue: 42, title: "Do the thing", tab: "spec42-owner"}]}' \
    >"$T/board/sessions.json"
  echo '{"result":{"tabs":[{"tab_id":"t5","label":"[2] spec42-owner"}]}}' >"$T/herdr/tabs.json"
  dispatch
  grep -q '^tab close t5' "$T/herdr.log" || fail "old tab left: $(cat "$T/herdr.log")"
  expect_eq "$(label)" "#42 thing"
  expect_eq "$(jq -r '.kids[0].tab' "$T/board/sessions.json")" "#42 thing"
}

test_the_kickoff_names_the_standing_orders_first_and_before_a_merge() {
  setup_dispatch; plan 'Do the thing (#42)'
  dispatch
  local kickoff
  kickoff=$(grep '^agent start' "$T/herdr.log" | sed 's/\\//g')
  expect_contains "$kickoff" "first read the standing orders in $T/board/o_r.orders.md"
  expect_contains "$kickoff" "read them again before you queue a merge"
  expect_contains "${kickoff%%claim*}" "standing orders"
}

test_a_failed_kickoff_leaves_no_tab_sends_one_mail_and_can_start_later() {
  setup_dispatch; plan 'Do the thing (#42)'; touch "$T/herdr/start-fails" "$T/herdr/rename-fails"
  dispatch
  expect_eq "$(grep -c '^tab close t9' "$T/herdr.log")" 1
  expect_eq "$(grep -c 'could\\ not\\ start\\ spec42-owner' "$T/herdr.log")" 1
  rm "$T/herdr/start-fails" "$T/herdr/rename-fails"; : >"$T/herdr.log"
  DISPATCH_RETRY_S=0 dispatch
  expect_eq "$(started)" "spec42-owner"
}

test_a_tab_without_a_pane_is_closed() {
  setup_dispatch; plan 'Do the thing (#42)'
  sed -i 's/,"root_pane":{"pane_id":"p9"}//' "$T/bin/herdr"
  dispatch
  grep -q '^tab close t9' "$T/herdr.log" || fail "tab left open: $(cat "$T/herdr.log")"
}

test_one_round_fills_every_free_slot_in_plan_order() {
  setup_dispatch; machine 3; plans 3 1 2 4
  dispatch
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_eq "$(started)" "spec3-owner spec1-owner spec2-owner"
  expect_eq "$(specs_recorded)" "[3,1,2]"
  expect_eq "$(jq -c '[.kids[].issue]' "$T/board/sessions.json")" "[3,1,2]"
}

test_a_dead_session_takes_the_last_free_slot_before_a_new_plan_item() {
  setup_dispatch; machine 1; plans 1 2
  echo '{"version":1,"repo":"o/r","kids":[{"name":"spec2-owner","role":"implementation","issue":2,"title":"b","tab":"spec2-owner"}]}' >"$T/board/sessions.json"
  dispatch
  expect_eq "$(started)" "spec2-owner"
}

test_a_restart_as_the_last_candidate_still_writes_the_sessions_file() {
  setup_dispatch; echo '{"version":1,"plan":[]}' >"$T/board/o_r.decisions.json"
  echo '[{"number":5,"headRefName":"spec/2-b","state":"OPEN"}]' >"$T/gh-prs.json"
  echo '{"version":1,"repo":"o/r","kids":[{"name":"spec2-owner","role":"implementation","issue":2,"title":"b","tab":"spec2-owner"}]}' >"$T/board/sessions.json"
  dispatch
  expect_eq "$(started)" "spec2-owner"
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_eq "$(jq -c '[.kids[].pr]' "$T/board/sessions.json")" "[5]"
}

test_each_start_is_in_the_sessions_file_before_the_next_one() {
  setup_dispatch; plans 1 2
  echo '[ ! -f "$T/board/sessions.json" ] || cp "$T/board/sessions.json" "$T/at-second-start"' >"$T/herdr/on-start"
  dispatch
  expect_eq "$(started)" "spec1-owner spec2-owner"
  expect_eq "$(jq -c '[.kids[].issue]' "$T/at-second-start")" "[1]"
}

live_agent() { # live_agent NAME WS: one more agent in herdr's list
  jq --arg n "$1" --arg w "$2" '.result.agents += [{name: $n, workspace_id: $w, tab_id: "t2", pane_id: "p2"}]' \
    "$T/herdr/agents.json" >"$T/a" && mv "$T/a" "$T/herdr/agents.json"
}

test_a_plan_item_whose_session_already_lives_in_the_workspace_is_skipped() {
  setup_dispatch; plans 1 2; live_agent spec1-owner w1
  dispatch
  expect_eq "$(started)" "spec2-owner"
}

test_a_same_named_agent_in_another_repos_workspace_does_not_hold_an_item() {
  setup_dispatch; plans 1; live_agent spec1-owner w2
  dispatch
  expect_eq "$(started)" "spec1-owner"
}

test_cpu_memory_usage_and_a_waiting_heavy_job_hold_nothing() {
  setup_dispatch; machine 2; plans 1 2
  # Every heavy slot busy with a job in line, a full usage window; the capacity script's old signals hold nothing.
  touch "$T/heavy/slot.1" "$T/heavy/slot.2" "$T/heavy/queue"
  exec 7<"$T/heavy/slot.1" 8<"$T/heavy/slot.2" 9<"$T/heavy/queue"; flock 7; flock 8; flock 9
  mkdir -p "$T/home/.claude" "$T/proc/pressure"
  echo '{"used_percentage":100,"resets_at":9999999999}' >"$T/home/.claude/usage-window.json"
  echo 'some avg10=99 avg60=99.00 avg300=99 total=1' >"$T/proc/pressure/cpu"
  echo 'MemAvailable: 1 kB' >"$T/proc/meminfo"
  export CAPACITY_PROC="$T/proc" CAPACITY_HEAVY_DIR="$T/heavy"
  dispatch
  expect_eq "$(started)" "spec1-owner spec2-owner"
}

test_a_pause_line_starts_nothing() {
  setup_dispatch; plans 1
  mkdir -p "$T/home/.claude/herr-nilsson"
  echo '- pause: release freeze' >"$T/home/.claude/herr-nilsson/o_r.orders.md"
  dispatch
  expect_eq "$(started)" ""
  expect_contains "$OUT" "paused: release freeze"
}

test_a_pause_added_during_a_start_stops_the_rest() {
  setup_dispatch; plans 1 2
  mkdir -p "$T/home/.claude/herr-nilsson"
  echo 'echo "- pause: release freeze" >"$T/home/.claude/herr-nilsson/o_r.orders.md"' >"$T/herdr/on-start"
  dispatch
  expect_eq "$(started)" "spec1-owner"
  expect_contains "$OUT" "paused: release freeze"
}

test_unreadable_slots_start_nothing_and_the_reason_is_logged() {
  setup_dispatch; plans 1
  mkdir -p "$T/state/slots"; echo garbage >"$T/state/slots/specs.json"
  dispatch
  expect_eq "$(started)" ""
  expect_contains "$OUT" "slots cannot be read"
  expect_contains "$OUT" "specs.json"
}

test_a_failed_start_gives_its_slot_back() {
  setup_dispatch; machine 1; plans 1; touch "$T/herdr/rename-fails"
  dispatch
  expect_eq "$(specs_recorded)" "[]"
}

test_a_change_to_the_machine_file_applies_in_the_next_round() {
  setup_dispatch; machine 0; plans 1
  dispatch; expect_eq "$(started)" ""
  machine 1
  dispatch; expect_eq "$(started)" "spec1-owner"
}

ciwatch() { OUT=$(env -u HERDR_PANE_ID T="$T" PATH="$T/bin:$PATH" CI_WATCH_DIR="$T" XDG_STATE_HOME="$T/state" bash "$CIWATCH" "$@" 2>&1); CODE=$?; }

# A fake gh for one open PR: its head is $T/head, checks-<head> holds the buckets (default: pass), runs-<head> the
# run statuses (default: completed). `pr checks --watch` runs $T/on-watch once, then exits $CI_RC, or 1 when a bucket
# failed. It applies --jq as gh does and hints on stderr as `gh pr view` does. sleep is cut short.
setup_ci() {
  mkdir -p "$T/bin"
  echo sha1 >"$T/head"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
q=. args=("$@")
for i in "${!args[@]}"; do [ "${args[$i]}" != --jq ] || q=${args[$((i + 1))]}; done
head=$(cat "$T/head")
of() { cat "$T/$1" 2>/dev/null || echo "$2"; }
case "$1 $2" in
  "pr view")
    [ ! -f "$T/view-fails" ] || { cat "$T/view-fails" >&2; exit 1; }
    echo 'hint: use --json' >&2
    jq -rn --arg h "$head" '{headRefOid: $h, headRefName: "feat", state: "OPEN", isCrossRepository: false} | '"$q" ;;
  "api "*) echo "$head" ;;
  "run list")
    sha=$head; for i in "${!args[@]}"; do [ "${args[$i]}" != --commit ] || sha=${args[$((i + 1))]}; done
    of "runs-$sha" completed | tr ' ' '\n' | jq -Rn '[inputs | {databaseId: 1, status: .}]' | jq -r "$q" ;;
  "pr checks")
    buckets=$(of "checks-$head" pass)
    if [[ " $* " == *" --watch "* ]]; then
      echo "${CI_ERR:-}" >&2
      if [ -f "$T/on-watch" ]; then mv "$T/on-watch" "$T/on-watch.ran"; source "$T/on-watch.ran"; fi
      [ -z "${CI_RC:-}" ] || exit "$CI_RC"
      [[ " $buckets " != *" fail "* ]]
    else
      tr ' ' '\n' <<<"$buckets" | jq -Rn '[inputs | {bucket: .}]' | jq -r "$q"
    fi ;;
esac
EOF2
  printf '#!/bin/bash\nexec /bin/sleep 0.02\n' >"$T/bin/sleep"
  printf '#!/bin/bash\nprintf "%%s " "$@" >>"$T/herdr.log"; echo >>"$T/herdr.log"\n' >"$T/bin/herdr"
  chmod +x "$T/bin/gh" "$T/bin/herdr" "$T/bin/sleep"
}
result() { echo "$(cat "$T/ci-7.exit") $(cat "$T/ci-7.head")"; }

test_ci_watch_wait_exits_3_while_the_watch_runs() {
  setup_ci
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
}

test_ci_watch_records_red_and_mails_its_pane_box() {
  setup_ci
  OUT=$(T="$T" PATH="$T/bin:$PATH" CI_WATCH_DIR="$T" XDG_STATE_HOME="$T/state" HERDR_PANE_ID=w1:p3 CI_RC=1 CI_ERR='boom' bash "$CIWATCH" 7 2>&1)
  [ "$(cat "$T/ci-7.exit")" = 1 ] || fail "exit file: $(cat "$T/ci-7.exit")"
  MAIL=$(XDG_STATE_HOME="$T/state" "$REPO/plugins/pb/skills/herr-nilsson/mail.sh" take ci-w1_p3)
  expect_contains "$MAIL" "ci #7: red (exit 1): boom"
  ciwatch --wait 7 1
  [ "$CODE" = 0 ] || fail "--wait exit $CODE"
  expect_contains "$OUT" "boom"
}

test_ci_watch_records_green_without_herdr() {
  setup_ci
  ciwatch 7
  [ "$(cat "$T/ci-7.exit")" = 0 ] || fail "exit file: $(cat "$T/ci-7.exit")"
}

test_ci_watch_is_green_with_skipped_beside_a_pass_and_red_with_only_skipped() {
  setup_ci; echo 'pass skipping' >"$T/checks-sha1"
  ciwatch 7
  expect_eq "$(result)" "0 sha1"
  echo 'skipping skipping' >"$T/checks-sha1"
  ciwatch 7
  expect_eq "$(result)" "1 sha1"
  expect_contains "$(cat "$T/ci-7.err")" "no check succeeded"
}

test_ci_watch_is_not_green_until_every_check_and_run_finished() {
  setup_ci
  # The watched checks passed, then a run is still going and a late check is pending: green only once both end.
  echo 'pass pending' >"$T/checks-sha1"; echo 'completed in_progress' >"$T/runs-sha1"
  ciwatch 7 & local watch=$!
  /bin/sleep 1
  [ ! -f "$T/ci-7.exit" ] || fail "reported with a pending check: $(result)"
  echo pass >"$T/checks-sha1"
  /bin/sleep 1
  [ ! -f "$T/ci-7.exit" ] || fail "reported with a running run: $(result)"
  echo completed >"$T/runs-sha1"
  wait "$watch"
  expect_eq "$(result)" "0 sha1"
}

test_ci_watch_prints_no_hint_and_keeps_a_failing_calls_error() {
  setup_ci
  ciwatch 7
  expect_empty "$(cat "$T/ci-7.err")"
  echo 'HTTP 502' >"$T/view-fails"
  ciwatch 7
  expect_eq "$(cat "$T/ci-7.exit")" 1
  expect_contains "$(cat "$T/ci-7.err")" "HTTP 502"
  [[ $(cat "$T/ci-7.err") != *hint:* ]] || fail "hint kept"
}

test_ci_watch_restarts_when_the_head_moves() {
  setup_ci; echo fail >"$T/checks-sha1"
  echo 'echo sha2 >"$T/head"; exit 1' >"$T/on-watch"
  ciwatch 7
  expect_eq "$(result)" "0 sha2"
  expect_empty "$(cat "$T/ci-7.err")"
}

test_an_older_ci_watch_does_not_overwrite_the_newer_result() {
  setup_ci
  echo 'while [ ! -f "$T/release" ]; do /bin/sleep 0.05; done; exit 1' >"$T/on-watch"
  CI_ERR=old-boom ciwatch 7 & local older=$!
  while [ ! -f "$T/on-watch.ran" ]; do /bin/sleep 0.05; done
  ciwatch 7
  touch "$T/release"
  wait "$older"
  expect_eq "$(result)" "0 sha1"
  expect_empty "$(cat "$T/ci-7.err")"
}

test_waiting_on_an_unusable_ci_result_exits_3_and_says_why() {
  setup_ci
  ciwatch 7
  echo sha2 >"$T/head"
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "result is for head sha1 but the branch is at sha2"
  echo sha1 >"$T/head"; echo 'HTTP 502' >"$T/view-fails"
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "HTTP 502"
  rm "$T/view-fails" "$T/ci-7.head"
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "names no head"
}

# The merge train reads `owners`, so a PR stays its session's after the session is dropped.
test_each_sessions_pr_is_recorded_in_owners_and_outlives_the_session() {
  setup_dispatch; plan 'Do the thing (#42)'
  echo '{"version":1,"kids":[{"name":"spec42-owner","role":"implementation","issue":42},{"name":"spec43-owner","role":"implementation","issue":43}],"owners":{"8":"herr-nilsson"}}' >"$T/board/sessions.json"
  echo '[{"number":9,"headRefName":"spec/42-thing","state":"OPEN"},{"number":10,"headRefName":"spec/43-gone","state":"MERGED"}]' >"$T/gh-prs.json"
  dispatch
  expect_eq "$(jq -cS .owners "$T/board/sessions.json")" '{"10":"spec43-owner","8":"herr-nilsson","9":"spec42-owner"}'
  jq -e '[.kids[].name] == ["spec42-owner"]' "$T/board/sessions.json" >/dev/null || fail "kids: $(cat "$T/board/sessions.json")"
}

test_an_owner_already_recorded_is_not_overwritten() {
  setup_dispatch; plan 'Do the thing (#42)'
  echo '{"version":1,"kids":[{"name":"spec42-owner","role":"implementation","issue":42}],"owners":{"9":"helper"}}' >"$T/board/sessions.json"
  echo '[{"number":9,"headRefName":"spec/42-thing","state":"OPEN"}]' >"$T/gh-prs.json"
  dispatch
  expect_eq "$(jq -r '.owners["9"]' "$T/board/sessions.json")" helper
}
