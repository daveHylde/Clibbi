# pb herr-nilsson skill: dispatch.sh starts plan work in herdr; ci-watch.sh waits for CI and mails the result.

DISPATCH="$REPO/plugins/pb/skills/herr-nilsson/dispatch.sh"
CIWATCH="$REPO/plugins/pb/skills/herr-nilsson/ci-watch.sh"

# A fake herdr answering list calls from $T/herdr/<verb>.json and logging every call to $T/herdr.log;
# `agent rename` fails when $T/herdr/rename-fails exists. A fake gh lists $T/gh-prs.json. Capacity always says go.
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
esac
EOF2
  printf '#!/bin/bash\ncat "$T/gh-prs.json"\n' >"$T/bin/gh"
  printf '#!/bin/bash\nexit 0\n' >"$T/bin/capacity"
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
  chmod +x "$T/bin/herdr" "$T/bin/gh" "$T/bin/capacity" "$T/bin/tingfinn"
}
plan() { jq -n --arg i "$1" '{version: 1, repo: "o/r", plan: [{item: $i}]}' >"$T/board/decisions.json"; }
dispatch() {
  OUT=$(cd "$T" && T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" DISPATCH_CAPACITY="$T/bin/capacity" TINGFINN="$T/bin/tingfinn" \
    bash "$DISPATCH" --notify "${NOTIFY:-herr-nilsson-r}" --decisions "$T/board/decisions.json" --sessions "$T/board/sessions.json" --once 2>&1)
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
  setup_dispatch; echo '{"version":1,"plan":[]}' >"$T/board/decisions.json"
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

# Track: the repo's issues are keys of the queue ABC.
setup_track() { setup_dispatch; echo ABC >"$T/queue"; }
started() { grep -o '^agent start [^ ]*' "$T/herdr.log" | awk '{print $3}' | tr '\n' ' '; }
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
  expect_eq "$(started)" "specabc-22-owner "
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
    jq -n --argjson i "$item" '{version: 1, plan: [$i]}' >"$T/board/decisions.json"
    dispatch
    expect_eq "$(started)" "specabc-22-owner "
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
  expect_eq "$(started)" "specabc-22-owner "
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
  setup_track; echo '{"version":1,"plan":[]}' >"$T/board/decisions.json"; session ABC-22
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
  expect_eq "$(started)" "specabc-2-owner "
  expect_eq "$(kids)" '[["specabc-22-owner","ABC-22","spec/ABC-22-popover",5],["specabc-2-owner","ABC-2",null,null]]'
}

test_a_blocked_item_is_skipped_for_the_next_startable_one() {
  setup_track
  jq -n '{version: 1, plan: [{item: "First (ABC-21)"}, {item: "Second (ABC-22)"}]}' >"$T/board/decisions.json"
  echo '{"ref":"ABC-21","url":"u","blockers":["ABC-9"]}' >"$T/issues/ABC-21"
  dispatch
  expect_eq "$(started)" "specabc-22-owner "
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
    expect_eq "$(started)" "specabc-22-owner "
  done
}

test_without_the_tingfinn_plugin_nothing_starts_and_the_log_says_why() {
  setup_dispatch; plan 'Do the thing (#42)'
  OUT=$(cd "$T" && T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" XDG_CACHE_HOME="$T/cache" DISPATCH_CAPACITY="$T/bin/capacity" \
    TINGFINN= bash "$DISPATCH" --notify herr-nilsson-r --decisions "$T/board/decisions.json" --sessions "$T/board/sessions.json" --once 2>&1)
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
    >"$T/board/decisions.json"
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
  expect_eq "$(started)" "spec42-owner "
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

test_missing_issues_are_asked_for_in_full_once_then_only_the_changed_ones() {
  setup_dispatch; echo '{"version":1,"plan":[]}' >"$T/board/decisions.json"
  echo '{"added":["7"]}' >"$T/added"
  dispatch
  expect_contains "$OUT" "added #7 to the project"
  rm "$T/added"; dispatch
  expect_eq "$(sed -n 1p "$T/writes")" "add-missing"
  [[ $(sed -n 2p "$T/writes") =~ ^add-missing\ --since\ [0-9-]+T[0-9:]+Z$ ]] || fail "second read: $(cat "$T/writes")"
}

ciwatch() { OUT=$(env -u HERDR_PANE_ID T="$T" PATH="$T/bin:$PATH" CI_WATCH_DIR="$T" XDG_STATE_HOME="$T/state" bash "$CIWATCH" "$@" 2>&1); CODE=$?; }

setup_ci() {
  mkdir -p "$T/bin"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
case "$1 $2" in
  "pr view") echo sha1 ;;
  "run list") echo 1 ;;
  "pr checks") echo "${CI_ERR:-}" >&2; exit "${CI_RC:-0}" ;;
esac
EOF2
  printf '#!/bin/bash\nprintf "%%s " "$@" >>"$T/herdr.log"; echo >>"$T/herdr.log"\n' >"$T/bin/herdr"
  chmod +x "$T/bin/gh" "$T/bin/herdr"
}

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
