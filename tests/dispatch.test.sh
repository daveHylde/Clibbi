# pb herr-nilsson skill: dispatch.sh starts plan work in herdr; ci-watch.sh waits for CI and mails the result.

DISPATCH="$REPO/plugins/pb/skills/herr-nilsson/dispatch.sh"
CIWATCH="$REPO/plugins/pb/skills/herr-nilsson/ci-watch.sh"

# A fake herdr answering list calls from $T/herdr/<verb>.json and logging every call to $T/herdr.log;
# `agent rename` fails when $T/herdr/rename-fails exists, and `agent start` sources $T/herdr/on-start, then fails when
# $T/herdr/start-fails exists. A fake gh lists $T/gh-prs.json. The slot command is the real one, on an empty machine file and records under $T, in a checkout of o/r.
# A fake tingfinn answers `issue queue` from $T/queue (none: GitHub) and `issue show <ref>` from $T/issues/<ref>:
# JSON, or else an error on stderr; with no file, an issue with a URL and no blockers. `issue status` and
# `issue add-missing` log "<ref> <status>" and "add-missing …" to $T/writes and exit with $T/fail-status or
# $T/fail-add-missing when that exists.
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
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
case "$*" in
  *graphql*)
    [ ! -f "$T/count-fails" ] || exit 1
    cat "$T/gh-refs.json" 2>/dev/null || echo '{"data":{"repository":{"refs":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}}' ;;
  *) cat "$T/gh-prs.json" ;;
esac
EOF2
  mkdir -p "$T/issues"
  cat >"$T/bin/tingfinn" <<'EOF2'
#!/bin/bash
echo "$*" >>"$T/tingfinn.log"
case "$2" in
  status | add-missing)
    w="$3 $4"; [ "$2" = status ] || w="${*:2}"
    echo "$w" >>"$T/writes"
    rc=$(cat "$T/fail-$2" 2>/dev/null) && { echo "tingfinn issue: refused $rc" >&2; exit "$rc"; }
    [ "$2" = status ] && echo '{}' || cat "$T/added" 2>/dev/null || echo '{"added":[]}' ;;
  queue) printf '{"queue":"%s"}\n' "$(cat "$T/queue" 2>/dev/null)" ;;
  show)
    f=$T/issues/$3
    [ -f "$f" ] || { printf '{"ref":"%s","url":"https://example.test/%s","blockers":[]}\n' "$3" "$3"; exit; }
    grep -q '^{' "$f" || { cat "$f" >&2; exit 1; }
    cat "$f" ;;
esac
EOF2
  chmod +x "$T/bin/herdr" "$T/bin/gh" "$T/bin/tingfinn"
  git init -q "$T" && git -C "$T" config remote.origin.url https://github.com/o/r.git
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
label() { grep '^tab create' "$T/herdr.log" | sed 's/.*--label \(.*\) --env .*/\1/; s/\\//g'; }
dispatch() {
  OUT=$(cd "$T" && unset PB_SPEC HERDR_PANE_ID && T="$T" PATH="$T/bin:$PATH" HOME="$T/home" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/config" \
    SLOTS_HEAVY_DIR="$T/heavy" SLOTS_NOW="${NOW:-1800000000}" TINGFINN="$T/bin/tingfinn" \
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
  grep -q '^tab create .*--env PB_SPEC=42 ' "$T/herdr.log" || fail "the tab does not say whose it is: $(cat "$T/herdr.log")"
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

# Track: the repo's issues are keys of the queue ABC.
setup_track() { setup_dispatch; echo ABC >"$T/queue"; }
kids() { jq -c '[.kids[] | [.name, .issue, .branch, .pr]]' "$T/board/sessions.json"; }
# session KEY: a sessions file with KEY's implementation session, whose agent is gone
session() {
  jq -n --arg k "$1" --arg n "spec${1,,}-owner" '{version: 1, repo: "o/r",
    kids: [{name: $n, role: "implementation", issue: ($k | tonumber? // .), title: "Popover", tab: $n}]}' >"$T/board/sessions.json"
}

test_starts_a_track_item_as_its_keys_spec_owner_with_the_url_in_the_kickoff() {
  setup_track; plan 'Popover (ABC-22)'
  dispatch
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_eq "$(started)" "specabc-22-owner"
  local kickoff
  kickoff=$(grep '^agent start' "$T/herdr.log" | sed 's/\\//g')
  expect_contains "$kickoff" "/implement-spec ABC-22 subagents — started by the dispatcher for herr-nilsson-r"
  expect_contains "$kickoff" "claim specabc-22-owner"
  expect_contains "$kickoff" "ABC-22: https://example.test/ABC-22"
  expect_eq "$(kids)" '[["specabc-22-owner","ABC-22",null,null]]'
}

test_a_github_kickoff_names_the_reference_and_url() {
  setup_dispatch; plan 'Do the thing (#42)'
  dispatch
  expect_contains "$(grep '^agent start' "$T/herdr.log" | sed 's/\\//g')" "#42: https://example.test/42"
}

test_a_plan_items_issue_is_its_field_else_its_last_reference_of_this_repo() {
  local item
  for item in '{"item": "After #5 (#7) and (ABC-22)"}' '{"item": "Popover (ABC-22) (XY-3)"}' '{"item": "Popover (#5)", "issue": "ABC-22"}'; do
    setup_track; rm -f "$T/herdr.log" "$T/board/sessions.json"
    jq -n --argjson i "$item" '{version: 1, plan: [$i]}' >"$T/board/o_r.decisions.json"
    dispatch
    expect_eq "$(started)" "specabc-22-owner"
  done
}

test_a_key_of_another_queue_or_in_a_github_repo_is_no_issue() {
  setup_track; plan 'Popover (XY-3)'
  dispatch
  expect_eq "$(started)" ""
  setup_dispatch; rm "$T/queue"; plan 'Popover (ABC-22)'
  dispatch
  expect_eq "$(started)" ""
}

test_a_restarted_track_session_gets_its_branch_and_pr_and_keeps_its_name() {
  setup_track; plan 'Popover (ABC-22)'; session ABC-22
  echo '[{"number":5,"headRefName":"spec/ABC-22-popover","state":"OPEN"}]' >"$T/gh-prs.json"
  dispatch
  expect_eq "$(started)" "specabc-22-owner"
  expect_eq "$(kids)" '[["specabc-22-owner","ABC-22","spec/ABC-22-popover",5]]'
}

test_a_merged_pr_drops_a_track_session_and_keeps_its_item_from_starting() {
  setup_track; plan 'Popover (ABC-22)'; session ABC-22
  echo '[{"number":5,"headRefName":"spec/ABC-22-popover","state":"MERGED"}]' >"$T/gh-prs.json"
  dispatch
  expect_eq "$(started)" ""
  expect_eq "$(kids)" '[]'
}

test_a_track_session_whose_item_left_the_plan_is_dropped() {
  setup_track; echo '{"version":1,"plan":[]}' >"$T/board/o_r.decisions.json"; session ABC-22
  dispatch
  expect_eq "$(started)" ""
  expect_eq "$(kids)" '[]'
}

test_an_unreadable_queue_drops_no_session() {
  setup_track; plan 'Popover (ABC-22)'; session ABC-22
  sed -i 's/^  queue).*/  queue) echo "no token" >\&2; exit 1 ;;/' "$T/bin/tingfinn"
  dispatch
  expect_eq "$(kids)" '[["specabc-22-owner","ABC-22",null,null]]'
  expect_contains "$OUT" "could not read the repo's queue: no token"
}

test_a_key_that_is_a_prefix_of_another_matches_nothing_of_it() {
  setup_track; plan 'Popover (ABC-2)'
  jq '.result.agents += [{"name":"specabc-22-owner","workspace_id":"w1","tab_id":"t1","pane_id":"p2"}]' "$T/herdr/agents.json" >"$T/a" && mv "$T/a" "$T/herdr/agents.json"
  session ABC-22
  echo '[{"number":5,"headRefName":"spec/ABC-22-popover","state":"MERGED"}]' >"$T/gh-prs.json"
  dispatch
  expect_eq "$(started)" "specabc-2-owner"
  expect_eq "$(kids)" '[["specabc-22-owner","ABC-22","spec/ABC-22-popover",5],["specabc-2-owner","ABC-2",null,null]]'
}

test_a_blocked_item_is_skipped_for_the_next_startable_one() {
  setup_track
  jq -n '{version: 1, plan: [{item: "First (ABC-21)"}, {item: "Second (ABC-22)"}]}' >"$T/board/o_r.decisions.json"
  echo '{"ref":"ABC-21","url":"u","blockers":["ABC-9"]}' >"$T/issues/ABC-21"
  dispatch
  expect_eq "$(started)" "specabc-22-owner"
  expect_contains "$OUT" "ABC-21 waits: blocked by ABC-9"
}

test_a_github_issue_blocked_here_or_elsewhere_waits() {
  setup_dispatch; plan 'Do the thing (#42)'
  echo '{"ref":"42","url":"u","blockers":["7","o/other#3"]}' >"$T/issues/42"
  dispatch
  expect_eq "$(started)" ""
  expect_contains "$OUT" "#42 waits: blocked by #7, o/other#3"
}

test_unreadable_blockers_start_nothing_that_round_and_log_why() {
  local answer
  for answer in 'tingfinn issue: HTTP 502' '{"message":"no blockers here"}'; do
    setup_track; plan 'Popover (ABC-22)'
    printf '%s\n' "$answer" >"$T/issues/ABC-22"
    rm -f "$T/herdr.log" "$T/board/sessions.json"
    dispatch
    [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
    expect_eq "$(started)" ""
    expect_contains "$OUT" "could not read the blockers of ABC-22: $answer"
    rm "$T/issues/ABC-22"; dispatch
    expect_eq "$(started)" "specabc-22-owner"
  done
}

test_without_the_tingfinn_plugin_nothing_starts_and_the_log_says_why() {
  setup_dispatch; plan 'Do the thing (#42)'
  OUT=$(cd "$T" && T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" XDG_CACHE_HOME="$T/cache" DISPATCH_CAPACITY="$T/bin/capacity" \
    TINGFINN= bash "$DISPATCH" --notify herr-nilsson-r --decisions "$T/board/o_r.decisions.json" --sessions "$T/board/sessions.json" --once 2>&1)
  expect_eq "$(started)" ""
  expect_contains "$OUT" "tingfinn plugin is not installed"
}

statuses() { grep -v '^add-missing' "$T/writes" 2>/dev/null | tr '\n' ';'; } # the statuses written, in order
pr() { printf '[{"number":5,"headRefName":"spec/%s-thing","state":"%s","isDraft":%s}]' "$1" "$2" "${3:-false}" >"$T/gh-prs.json"; }
live() { # live NAME: NAME's agent is running
  jq --arg n "$1" '.result.agents += [{name: $n, workspace_id: "w1", tab_id: "t1", pane_id: "p2"}]' "$T/herdr/agents.json" >"$T/a" && mv "$T/a" "$T/herdr/agents.json"
}
# setup_status REF: REF's session in the sessions file, its agent alive, its item on the plan
setup_status() {
  if [[ $1 == *-* ]]; then setup_track; else setup_dispatch; fi
  plan "Thing ($([[ $1 == *-* ]] || printf '#')$1)"
  session "$1"; live "spec${1,,}-owner"
}

test_a_status_follows_the_session_and_its_pr_and_is_written_once_per_change() {
  local ref
  for ref in 42 ABC-22; do
    setup_status "$ref"; rm -f "$T/writes" "$T/state/herr-nilsson/dispatch/"*.status
    dispatch; dispatch
    expect_eq "$(statuses)" "$ref in_progress;"
    pr "$ref" OPEN true; dispatch
    expect_eq "$(statuses)" "$ref in_progress;"
    pr "$ref" OPEN; dispatch; dispatch
    expect_eq "$(statuses)" "$ref in_progress;$ref review;"
    pr "$ref" MERGED; dispatch; dispatch
    expect_eq "$(statuses)" "$ref in_progress;$ref review;$ref done;"
    expect_eq "$(jq '.kids | length' "$T/board/sessions.json")" 1 # its agent still lives
    grep -q 'status .* --forward$' "$T/tingfinn.log" || fail "not forward only: $(cat "$T/tingfinn.log")"
    grep 'status ' "$T/tingfinn.log" | grep -qv -- '--forward' && fail "a write without --forward"
    rm "$T/tingfinn.log"
  done
}

test_a_started_session_is_in_progress() {
  setup_dispatch; plan 'Do the thing (#42)'
  dispatch
  expect_eq "$(statuses)" "42 in_progress;"
}

test_adopted_sessions_get_their_status_and_one_without_an_issue_is_skipped() {
  setup_dispatch
  jq -n '{version: 1, plan: [], adopted: [{name: "kid-a", issue: 5}, {name: "kid-b", issue: "ABC-22", pr: 9}, {name: "kid-c", pr: 9}]}' \
    >"$T/board/o_r.decisions.json"
  echo '[{"number":9,"headRefName":"feature/b","state":"MERGED"}]' >"$T/gh-prs.json"
  dispatch; dispatch
  expect_eq "$(statuses)" "5 in_progress;ABC-22 done;"
}

test_a_failed_done_keeps_the_session_unrestarted_and_is_retried() {
  local ref
  for ref in 42 ABC-22; do
    setup_status "$ref"; rm -f "$T/writes" "$T/herdr.log" "$T/state/herr-nilsson/dispatch/"*.status
    jq '.result.agents |= .[:1]' "$T/herdr/agents.json" >"$T/a" && mv "$T/a" "$T/herdr/agents.json" # its agent is gone
    pr "$ref" MERGED; echo 1 >"$T/fail-status"
    dispatch
    expect_contains "$OUT" "could not set $([[ $ref == *-* ]] || printf '#')$ref to done: tingfinn issue: refused 1"
    dispatch
    [[ $OUT != *"could not set"* ]] || fail "logged again: $OUT"
    expect_eq "$(statuses)" "$ref done;$ref done;"
    expect_eq "$(jq '.kids | length' "$T/board/sessions.json")" 1
    expect_eq "$(started)" ""
    rm "$T/fail-status"; dispatch
    expect_eq "$(statuses)" "$ref done;$ref done;$ref done;"
    expect_eq "$(kids)" '[]'
  done
}

test_a_failed_write_does_not_stop_a_start() {
  setup_dispatch; plan 'Do the thing (#42)'; echo 1 >"$T/fail-status"; echo 1 >"$T/fail-add-missing"
  dispatch
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_eq "$(started)" "spec42-owner"
  expect_eq "$(kids)" '[["spec42-owner",42,null,null]]'
  expect_contains "$OUT" "could not add issues to the project: tingfinn issue: refused 1"
  dispatch
  [[ $OUT != *"could not"* ]] || fail "logged again: $OUT"
}

test_without_a_project_writes_are_skipped_logged_once_and_the_session_is_dropped() {
  setup_status 42; echo 3 >"$T/fail-status"; echo 3 >"$T/fail-add-missing"
  dispatch
  expect_eq "$(grep -c 'statuses are not written' <<<"$OUT")" 1
  dispatch
  [[ $OUT != *"not written"* ]] || fail "logged again: $OUT"
  expect_eq "$(grep -c '^add-missing' "$T/writes")" 1 # not asked again within the retry window
  pr 42 MERGED
  jq '.result.agents |= .[:1]' "$T/herdr/agents.json" >"$T/a" && mv "$T/a" "$T/herdr/agents.json"
  dispatch
  [[ $OUT != *"not written"* ]] || fail "logged again: $OUT"
  expect_eq "$(statuses)" "42 in_progress;42 done;"
  expect_eq "$(kids)" '[]'
}

test_statuses_are_written_again_once_the_repo_gets_its_project() {
  setup_status 42; echo 3 >"$T/fail-status"; echo 3 >"$T/fail-add-missing"
  dispatch
  rm "$T/fail-status" "$T/fail-add-missing"
  DISPATCH_RETRY_S=0 dispatch
  expect_eq "$(statuses)" "42 in_progress;42 in_progress;"
}

# The project is there but lacks an option: add-missing works, a status write exits 3.
test_a_skipped_status_is_retried_at_the_retry_pace_and_each_outage_logged_once() {
  setup_status 42; echo 3 >"$T/fail-status"
  dispatch
  expect_eq "$(grep -c 'statuses are not written' <<<"$OUT")" 1
  dispatch
  expect_eq "$(statuses)" "42 in_progress;" # not asked again inside the retry window
  DISPATCH_RETRY_S=0 dispatch
  [[ $OUT != *"not written"* ]] || fail "logged again: $OUT"
  rm "$T/fail-status"
  DISPATCH_RETRY_S=0 dispatch
  expect_eq "$(statuses)" "42 in_progress;42 in_progress;42 in_progress;"
  DISPATCH_RETRY_S=0 dispatch
  expect_eq "$(statuses)" "42 in_progress;42 in_progress;42 in_progress;" # written: nothing more to do
  echo 3 >"$T/fail-status"; pr 42 OPEN
  dispatch
  expect_eq "$(grep -c 'statuses are not written' <<<"$OUT")" 1
}

test_missing_issues_are_asked_for_in_full_once_then_only_the_changed_ones() {
  setup_dispatch; echo '{"version":1,"plan":[]}' >"$T/board/o_r.decisions.json"
  echo '{"added":["7"]}' >"$T/added"
  dispatch
  expect_contains "$OUT" "added #7 to the project"
  rm "$T/added"; dispatch
  expect_eq "$(sed -n 1p "$T/writes")" "add-missing"
  [[ $(sed -n 2p "$T/writes") =~ ^add-missing\ --since\ [0-9-]+T[0-9:]+Z$ ]] || fail "second read: $(cat "$T/writes")"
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

at_the_limit() { # a limit of 1, met by the started spec #5
  printf '{"spec":5,"agent":12,"heavy":2,"unfinishedSpecs":1}' >"$T/config/slots/$(uname -n).json"
  echo '{"data":{"repository":{"refs":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"name":"5-five","associatedPullRequests":{"nodes":[{"state":"OPEN"}]}}]}}}}' >"$T/gh-refs.json"
}

test_at_the_limit_on_unfinished_specs_every_new_plan_item_is_passed_over_with_the_reason() {
  setup_dispatch; at_the_limit; plans 1 2
  dispatch
  expect_eq "$(started)" ""
  expect_contains "$OUT" "o/r#1 waits: limit on unfinished specs (1 of 1)"
  expect_contains "$OUT" "o/r#2 waits: limit on unfinished specs (1 of 1)"
}

test_a_dead_session_restarts_at_the_limit_on_unfinished_specs() {
  setup_dispatch; at_the_limit; plans 5
  echo '{"version":1,"repo":"o/r","kids":[{"name":"spec5-owner","role":"implementation","issue":5,"title":"b","tab":"spec5-owner"}]}' >"$T/board/sessions.json"
  dispatch
  expect_eq "$(started)" "spec5-owner"
}

test_unfinished_specs_that_cannot_be_counted_start_no_new_spec() {
  setup_dispatch; touch "$T/count-fails"; plans 1 2
  dispatch
  expect_eq "$(started)" ""
  expect_contains "$OUT" "no new spec starts this round: slots: unfinished specs cannot be counted"
}

# Track and the slots together.
test_a_track_item_claims_its_keys_spec_slot_and_a_failed_start_gives_it_back() {
  setup_track; machine 1; plan 'Popover (ABC-22)'; touch "$T/herdr/rename-fails"
  dispatch
  expect_eq "$(specs_recorded)" "[]"
  rm "$T/herdr/rename-fails"
  DISPATCH_RETRY_S=0 dispatch
  expect_eq "$(specs_recorded)" '["ABC-22"]'
}

test_a_live_track_session_holds_its_item() {
  setup_track; plan 'Popover (ABC-22)'; live_agent specabc-22-owner w1
  dispatch
  expect_eq "$(started)" ""
}

test_a_blocked_item_claims_no_slot_and_the_items_below_it_fill_the_free_ones() {
  setup_track; machine 2
  jq -n '{version: 1, repo: "o/r", plan: [{item: "a (ABC-1)"}, {item: "b (ABC-2)"}, {item: "c (ABC-3)"}]}' >"$T/board/o_r.decisions.json"
  mkdir -p "$T/issues"; echo '{"ref":"ABC-1","url":"u","blockers":["ABC-9"]}' >"$T/issues/ABC-1"
  dispatch
  expect_eq "$(started)" "specabc-2-owner specabc-3-owner"
  expect_eq "$(specs_recorded)" '["ABC-2","ABC-3"]'
  expect_eq "$(kids | jq -c '[.[][1]]')" '["ABC-2","ABC-3"]'
}

test_a_blocked_item_is_logged_once_until_its_blockers_change() {
  setup_dispatch; plan 'Do the thing (#42)'; mkdir -p "$T/issues"
  echo '{"url":"u","blockers":["7"]}' >"$T/issues/42"
  dispatch
  expect_contains "$OUT" "#42 waits: blocked by #7"
  dispatch
  [[ $OUT != *"waits"* ]] || fail "logged again: $OUT"
  echo '{"url":"u","blockers":["7","8"]}' >"$T/issues/42"
  dispatch
  expect_contains "$OUT" "#42 waits: blocked by #7, #8"
  echo '{"url":"u","blockers":[]}' >"$T/issues/42"; touch "$T/herdr/rename-fails"
  dispatch
  echo '{"url":"u","blockers":["7","8"]}' >"$T/issues/42"
  DISPATCH_RETRY_S=0 dispatch
  expect_contains "$OUT" "#42 waits: blocked by #7, #8"
}

test_a_first_round_says_nothing_of_its_missing_state_files() {
  setup_dispatch; plan 'Do the thing (#42)'
  dispatch
  [[ $OUT != *"No such file"* ]] || fail "$OUT"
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
  "repo view") [ ! -f "$T/repo-fails" ] || { cat "$T/repo-fails" >&2; exit 1; }; jq -rn --arg r "$(of repo o/r)" '{nameWithOwner: $r} | '"$q" ;;
  "pr view")
    [ ! -f "$T/on-view" ] || source "$T/on-view"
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
result() { echo "$(cat "$T/ci-o_r-7.exit") $(cat "$T/ci-o_r-7.head")"; }

test_ci_watch_wait_exits_3_while_the_watch_runs() {
  setup_ci
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
}

test_ci_watch_records_red_and_mails_its_pane_box() {
  setup_ci
  OUT=$(T="$T" PATH="$T/bin:$PATH" CI_WATCH_DIR="$T" XDG_STATE_HOME="$T/state" HERDR_PANE_ID=w1:p3 CI_RC=1 CI_ERR='boom' bash "$CIWATCH" 7 2>&1)
  [ "$(cat "$T/ci-o_r-7.exit")" = 1 ] || fail "exit file: $(cat "$T/ci-o_r-7.exit")"
  MAIL=$(XDG_STATE_HOME="$T/state" "$REPO/plugins/pb/skills/herr-nilsson/mail.sh" take ci-w1_p3)
  expect_contains "$MAIL" "ci #7: red (exit 1): boom"
  ciwatch --wait 7 1
  [ "$CODE" = 0 ] || fail "--wait exit $CODE"
  expect_contains "$OUT" "boom"
}

test_ci_watch_records_green_without_herdr() {
  setup_ci
  ciwatch 7
  [ "$(cat "$T/ci-o_r-7.exit")" = 0 ] || fail "exit file: $(cat "$T/ci-o_r-7.exit")"
}

test_ci_watch_is_green_with_skipped_beside_a_pass_and_red_with_only_skipped() {
  setup_ci; echo 'pass skipping' >"$T/checks-sha1"
  ciwatch 7
  expect_eq "$(result)" "0 sha1"
  echo 'skipping skipping' >"$T/checks-sha1"
  ciwatch 7
  expect_eq "$(result)" "1 sha1"
  expect_contains "$(cat "$T/ci-o_r-7.err")" "no check succeeded"
}

test_ci_watch_is_not_green_until_every_check_and_run_finished() {
  setup_ci
  # The watched checks passed, then a run is still going and a late check is pending: green only once both end.
  echo 'pass pending' >"$T/checks-sha1"; echo 'completed in_progress' >"$T/runs-sha1"
  ciwatch 7 & local watch=$!
  /bin/sleep 1
  [ ! -f "$T/ci-o_r-7.exit" ] || fail "reported with a pending check: $(result)"
  echo pass >"$T/checks-sha1"
  /bin/sleep 1
  [ ! -f "$T/ci-o_r-7.exit" ] || fail "reported with a running run: $(result)"
  echo completed >"$T/runs-sha1"
  wait "$watch"
  expect_eq "$(result)" "0 sha1"
}

test_ci_watch_prints_no_hint_and_keeps_a_failing_calls_error() {
  setup_ci
  ciwatch 7
  expect_empty "$(cat "$T/ci-o_r-7.err")"
  echo 'HTTP 502' >"$T/view-fails"
  ciwatch 7
  expect_eq "$(cat "$T/ci-o_r-7.exit")" 1
  expect_contains "$(cat "$T/ci-o_r-7.err")" "HTTP 502"
  [[ $(cat "$T/ci-o_r-7.err") != *hint:* ]] || fail "hint kept"
}

test_ci_watch_restarts_when_the_head_moves() {
  setup_ci; echo fail >"$T/checks-sha1"
  echo 'echo sha2 >"$T/head"; exit 1' >"$T/on-watch"
  ciwatch 7
  expect_eq "$(result)" "0 sha2"
  expect_empty "$(cat "$T/ci-o_r-7.err")"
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
  expect_empty "$(cat "$T/ci-o_r-7.err")"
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
  rm "$T/view-fails" "$T/ci-o_r-7.head"
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "names no head"
}

test_two_repos_do_not_share_ci_results() {
  setup_ci
  ciwatch 7
  echo p/q >"$T/repo"; echo 'skipping' >"$T/checks-sha1"
  ciwatch 7
  expect_eq "$(cat "$T/ci-o_r-7.exit") $(cat "$T/ci-p_q-7.exit")" "0 1"
  rm "$T/repo"
  ciwatch --wait 7 1
  expect_eq "$CODE $OUT" "0 0"
}

test_ci_watch_without_a_repo_name_says_why() {
  setup_ci; echo 'HTTP 502' >"$T/repo-fails"
  ciwatch 7
  [ "$CODE" = 2 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "HTTP 502"
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "HTTP 502"
}

test_waiting_on_an_old_head_with_no_watch_alive_gives_up_at_once() {
  setup_ci
  ciwatch 7
  echo sha2 >"$T/head"
  local start=$SECONDS
  ciwatch --wait 7 60
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "result is for head sha1"
  [ $((SECONDS - start)) -lt 30 ] || fail "polled to the deadline"
}

test_waiting_allows_for_a_watch_that_has_not_written_its_pid_yet() {
  setup_ci
  ciwatch 7
  echo sha2 >"$T/head"
  # The new watch's result lands on the second look.
  echo 'echo . >>"$T/views"; [ "$(grep -c . "$T/views")" != 2 ] || echo sha2 >"$T/ci-o_r-7.head"' >"$T/on-view"
  ciwatch --wait 7 60
  expect_eq "$CODE $OUT" "0 0"
}

test_waiting_keeps_on_while_a_watch_is_alive() {
  setup_ci
  ciwatch 7
  echo sha2 >"$T/head"; echo "$$" >"$T/ci-o_r-7.pid"
  echo 'echo . >>"$T/views"; [ "$(grep -c . "$T/views")" != 6 ] || echo sha2 >"$T/ci-o_r-7.head"' >"$T/on-view"
  ciwatch --wait 7 60
  expect_eq "$CODE $OUT" "0 0"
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
