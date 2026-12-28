# pb merge-train skill: ready-gate.sh decides a ready PR's fate; ci-green.sh judges its CI.

GATE="$REPO/plugins/pb/skills/merge-train/ready-gate.sh"
GREEN="$REPO/plugins/pb/skills/merge-train/ci-green.sh"

# A fake gh answering from $T/gh: view-N.json, runs.json, threads (the unresolved count), issue-N.json,
# files-N.json (the REST file list), applying -q and --jq as gh does and logging every call to $T/gh.log. A fake herdr logs to $T/herdr.log.
setup_gate() {
  mkdir -p "$T/bin" "$T/gh"
  echo 0 >"$T/gh/threads"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
echo "$*" >>"$T/gh.log"
q=. f=""
args=("$@")
for i in "${!args[@]}"; do [[ ${args[$i]} == @(-q|--jq) ]] && q=${args[$((i + 1))]}; done
case "$1 $2" in
  "repo view") echo "${GH_REPO_NAME:-o/R}"; exit 0 ;;
  "pr view") f="view-$3.json" ;;
  "run list") f=runs.json ;;
  "api graphql") cat "$T/gh/threads"; exit 0 ;;
  "api --paginate")
    case $3 in
      */check-runs*) f=check-runs.json; [ -f "$T/gh/$f" ] || exit 0 ;;
      */status\?*) f=status.json; [ -f "$T/gh/$f" ] || exit 0 ;;
      *) n=${3#*/pulls/}; f="files-${n%%/*}.json"; [ -f "$T/gh/$f" ] || exit 1 ;;
    esac ;;
  "pr merge") [ ! -f "$T/gh/merge-fails" ]; exit ;;
  "issue view") f="issue-$3.json" ;;
  *) exit 0 ;;
esac
[ -f "$T/gh/$f" ] && jq -r "$q" "$T/gh/$f"
EOF2
  printf '#!/bin/bash\necho "$*" >>"$T/herdr.log"\n' >"$T/bin/herdr"
  chmod +x "$T/bin/gh" "$T/bin/herdr"
}

view() { # view N [BRANCH] [LABEL]
  jq -n --arg b "${2:-feat}" --arg l "${3:-}" '{title: "A change", url: "https://x/pr", headRefOid: "sha1",
    headRefName: $b, labels: (if $l == "" then [] else [{name: $l}] end), closingIssuesReferences: []}' >"$T/gh/view-$1.json"
}
runs() { # runs STATUS/CONCLUSION ...: one workflow per argument
  local i=0 a
  for a in "$@"; do i=$((i + 1)); echo "{\"databaseId\":$i,\"workflowName\":\"w$i\",\"status\":\"${a%/*}\",\"conclusion\":\"${a#*/}\",\"createdAt\":\"2026-01-01\"}"; done |
    jq -s . >"$T/gh/runs.json"
}

gate() {
  OUT=$(HOME="$T" T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" \
    bash "$GATE" "$@" 2>&1)
  CODE=$?
}

test_a_green_pr_is_queued() {
  setup_gate; view 7; runs completed/success
  gate 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "queued #7"
  grep -qx 'pr merge 7 --squash --auto --match-head-commit sha1' "$T/gh.log" || fail "did not queue: $(cat "$T/gh.log")"
}

test_failing_ci_or_open_threads_are_not_ready() {
  setup_gate; view 7; runs completed/failure; echo 2 >"$T/gh/threads"
  gate 7
  [ "$CODE" = 1 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "not-ready #7"
  expect_contains "$OUT" "2 unresolved review threads"
  grep -q 'pr merge' "$T/gh.log" && fail "queued a PR that is not ready"
  true
}

test_needs_human_on_the_spec_issue_means_verify() {
  setup_gate; view 7 spec/42-thing; runs completed/success; echo '[]' >"$T/gh/files-7.json"
  echo '{"labels":[{"name":"needs-human"}]}' >"$T/gh/issue-42.json"
  gate 7
  [ "$CODE" = 4 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "issue #42"
  grep -q 'pr merge' "$T/gh.log" && fail "queued a needs-human PR"
  true
}

test_bad_arguments_exit_2() {
  setup_gate
  gate
  [ "$CODE" = 2 ] || fail "exit $CODE"
}

ready() { setup_gate; view 7; runs completed/success; }
queued() { grep -q 'pr merge' "$T/gh.log"; }

not_queued() { if grep -q 'pr merge' "$T/gh.log"; then fail "queued: $OUT"; fi; }

test_needs_human_on_a_closed_issue_means_verify() {
  setup_gate; view 7; runs completed/success; echo '[]' >"$T/gh/files-7.json"; echo '{"labels":[{"name":"needs-human"}]}' >"$T/gh/issue-42.json"
  jq '.closingIssuesReferences = [{number: 42}]' "$T/gh/view-7.json" >"$T/v" && mv "$T/v" "$T/gh/view-7.json"
  gate 7
  [ "$CODE" = 4 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "issue #42"
}

green() { OUT=$(T="$T" PATH="$T/bin:$PATH" bash "$GREEN" "$@" 2>&1); CODE=$?; }

test_ci_green_needs_a_run_on_the_head() {
  setup_gate; view 7; echo '[]' >"$T/gh/runs.json"
  green 7
  [ "$CODE" = 1 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "no CI run"
}

test_ci_green_reruns_a_cancelled_run_and_blocks() {
  setup_gate; view 7; runs completed/success completed/cancelled
  green 7
  [ "$CODE" = 1 ] || fail "exit $CODE: $OUT"
  grep -qx 'run rerun 2' "$T/gh.log" || fail "no rerun: $(cat "$T/gh.log")"
}

test_ci_green_passes_when_every_workflow_succeeded() {
  setup_gate; view 7; runs completed/success completed/success
  green 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
}

test_ci_green_passes_skipped_and_neutral_beside_a_success() {
  setup_gate; view 7; runs completed/success completed/skipped completed/neutral
  OUT=$(T="$T" PATH="$T/bin:$PATH" bash "$GREEN" 7 2>&1); CODE=$?
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
}

test_ci_green_needs_one_success() {
  setup_gate; view 7; runs completed/skipped completed/neutral
  OUT=$(T="$T" PATH="$T/bin:$PATH" bash "$GREEN" 7 2>&1); CODE=$?
  [ "$CODE" = 1 ] || fail "exit $CODE: $OUT"
}

test_ci_green_blocks_a_success_beside_a_pending_run() {
  setup_gate; view 7
  # The pending run is an older one of the same workflow, as two events on one head give.
  echo '[{"databaseId":1,"workflowName":"ci","status":"in_progress","conclusion":"","createdAt":"2026-01-01"},
    {"databaseId":2,"workflowName":"ci","status":"completed","conclusion":"success","createdAt":"2026-01-02"}]' >"$T/gh/runs.json"
  OUT=$(T="$T" PATH="$T/bin:$PATH" bash "$GREEN" 7 2>&1); CODE=$?
  [ "$CODE" = 1 ] || fail "exit $CODE: $OUT"
}

# gh writes a usage hint on stderr when an agent calls `gh pr view`.
hinting_gh() {
  mv "$T/bin/gh" "$T/bin/gh.quiet"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
[ "$1 $2" != "pr view" ] || echo "${GH_STDERR:-hint: use --json}" >&2
[ "$1 $2" != "pr view" ] || [ -z "${GH_STDERR:-}" ] || exit 1
exec "$(dirname "$0")/gh.quiet" "$@"
EOF2
  chmod +x "$T/bin/gh"
}

test_a_successful_gh_call_prints_no_hint() {
  setup_gate; view 7; runs completed/success; hinting_gh
  gate 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  [[ $OUT != *hint:* ]] || fail "the hint was printed: $OUT"
}

test_a_failing_gh_call_prints_its_error() {
  setup_gate; view 7; hinting_gh
  GH_STDERR='HTTP 502' gate 7
  [ "$CODE" = 2 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "HTTP 502"
  OUT=$(T="$T" GH_STDERR='HTTP 502' PATH="$T/bin:$PATH" bash "$GREEN" 7 2>&1)
  expect_contains "$OUT" "HTTP 502"
}

# patch LINE...: the diff of PR 7's one file, as the REST file list gives it
patch() {
  printf '%s\n' "$@" | jq -Rs '[{filename: "src/a.ts", status: "modified", sha: "blob", patch: .}]' >"$T/gh/files-7.json"
}
# flagged PR: ready, labelled needs-human on PR 7; its change id in $ID, as the verify line gives it
flagged() {
  ready; patch '@@ -1,2 +1,2 @@' ' same' '-old' '+new'
  view 7 feat needs-human
  gate 7
  [ "$CODE" = 4 ] && [[ $OUT =~ on\ change\ ([0-9a-f]{12}), ]] || fail "no change id ($CODE): $OUT"
  ID=${BASH_REMATCH[1]}
}
relabelled() { grep -qx 'pr edit 7 --add-label needs-human' "$T/gh.log"; }
stored() { cat "$T/state/merge-train/o_R/approved-7" 2>/dev/null; }

test_an_approval_is_remembered_and_passes_needs_human() {
  flagged
  gate --approved "$ID" 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  grep -qx 'pr edit 7 --remove-label needs-human' "$T/gh.log" || fail "left the label for the train to pull"
  view 7
  gate 7
  [ "$CODE" = 0 ] || fail "the rerun asked again ($CODE): $OUT"
}

test_a_changed_diff_asks_again_and_levelling_does_not() {
  flagged
  view 7
  gate --approved "$ID" 7
  patch '@@ -9,2 +9,2 @@ moved by main' ' same' '-old' '+new'
  : >"$T/gh.log"
  gate 7
  [ "$CODE" = 0 ] || fail "levelling lost the approval ($CODE): $OUT"
  patch '@@ -1,2 +1,2 @@' ' same' '-old' '+newer'
  : >"$T/gh.log"
  gate 7
  [ "$CODE" = 4 ] && relabelled || fail "an old approval passed a new change ($CODE): $OUT"
  [[ $OUT != *"$ID"* ]] || fail "printed the old id: $OUT"
  if queued; then fail "queued unseen work"; fi
}

test_a_wrong_change_id_is_refused_and_stores_nothing() {
  flagged
  view 7 # the session removed the label before it ran the gate
  gate --approved 000000000000 7
  [ "$CODE" = 4 ] && relabelled || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "$ID"
  [ -z "$(stored)" ] || fail "stored $(stored)"
  queued && fail "queued"
  for id in "" 7 xyz; do
    gate --approved $id 7
    [ "$CODE" = 2 ] || fail "took '$id' for a change id ($CODE): $OUT"
  done
}

test_a_replaced_binary_file_asks_again() {
  ready; view 7 feat needs-human
  echo '[{"filename":"a.png","sha":"b1"}]' >"$T/gh/files-7.json"
  gate 7; [[ $OUT =~ on\ change\ ([0-9a-f]{12}), ]] || fail "$OUT"
  gate --approved "${BASH_REMATCH[1]}" 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  view 7
  echo '[{"filename":"a.png","sha":"b2"}]' >"$T/gh/files-7.json"
  gate 7
  [ "$CODE" = 4 ] || fail "a new binary kept the approval ($CODE): $OUT"
}

test_an_unreadable_change_stops_the_gate() {
  flagged
  gate --approved "$ID" 7
  rm "$T/gh/files-7.json" "$T/gh.log"
  gate 7
  [ "$CODE" = 2 ] || fail "exit $CODE: $OUT"
  queued && fail "queued"
  true
}

test_a_queued_pr_leaves_a_marker_for_the_merge_train() {
  setup_gate; view 7; runs completed/success
  gate 7
  [ -e "$T/state/merge-train/o_R/queued-7" ] || fail "no marker: $OUT"
}

test_a_pr_that_is_not_queued_leaves_no_marker() {
  setup_gate; view 7; runs completed/failure
  gate 7
  [ ! -e "$T/state/merge-train/o_R/queued-7" ] || fail "marker without a queue: $OUT"
}

test_the_merge_and_its_ci_are_tied_to_the_judged_head() {
  ready
  gate 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  grep -qx 'pr merge 7 --squash --auto --match-head-commit sha1' "$T/gh.log" || fail "not tied: $(cat "$T/gh.log")"
  grep -q '^run list --commit sha1 ' "$T/gh.log" || fail "CI of another head: $(cat "$T/gh.log")"
  [ "$(grep -c '^pr view' "$T/gh.log")" = 1 ] || fail "read the head twice: $(cat "$T/gh.log")"
}

test_a_head_that_moved_during_the_run_queues_nothing() {
  ready; : >"$T/gh/merge-fails"
  gate 7
  [ "$CODE" = 2 ] || fail "exit $CODE: $OUT"
  [ ! -e "$T/state/merge-train/o_R/queued-7" ] || fail "told the train it was queued"
}

# check_runs APP:STATUS/CONCLUSION ...: the head's check runs; statuses STATE ...: its commit statuses
check_runs() {
  local i=0 a b
  for a in "$@"; do i=$((i + 1)); b=${a#*:}; echo "{\"name\":\"c$i\",\"app\":{\"slug\":\"${a%%:*}\"},\"status\":\"${b%/*}\",\"conclusion\":\"${b#*/}\"}"; done |
    jq -s '{check_runs: .}' >"$T/gh/check-runs.json"
}
statuses() {
  local i=0 a
  for a in "$@"; do i=$((i + 1)); echo "{\"context\":\"s$i\",\"state\":\"$a\"}"; done | jq -s '{statuses: .}' >"$T/gh/status.json"
}

test_ci_green_counts_checks_that_are_no_actions_run() {
  setup_gate; view 7; runs completed/success
  for a in other:in_progress/ other:completed/failure other:completed/cancelled; do
    check_runs "$a"; green 7
    [ "$CODE" = 1 ] || fail "$a passed ($CODE): $OUT"
    expect_contains "$OUT" "c1"
  done
  rm "$T/gh/check-runs.json"
  for s in pending failure error; do
    statuses "$s"; green 7
    [ "$CODE" = 1 ] || fail "status $s passed ($CODE): $OUT"
    expect_contains "$OUT" "s1"
  done
  statuses success; check_runs other:completed/neutral other:completed/skipped; green 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
}

test_ci_green_takes_a_third_party_success_as_the_one_success() {
  setup_gate; view 7; echo '[]' >"$T/gh/runs.json"
  statuses success; green 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  rm "$T/gh/status.json"; check_runs other:completed/skipped; green 7
  [ "$CODE" = 1 ] || fail "passed with no success ($CODE): $OUT"
}

test_ci_green_leaves_actions_check_runs_to_the_run_list() {
  setup_gate; view 7
  echo '[{"databaseId":1,"workflowName":"ci","status":"completed","conclusion":"cancelled","createdAt":"2026-01-01"},
    {"databaseId":2,"workflowName":"ci","status":"completed","conclusion":"success","createdAt":"2026-01-02"}]' >"$T/gh/runs.json"
  check_runs github-actions:completed/cancelled github-actions:completed/success
  green 7
  [ "$CODE" = 0 ] || fail "a superseded run turned it red ($CODE): $OUT"
}

unlabelled() { grep -qx 'pr edit 7 --remove-label needs-human' "$T/gh.log"; }

test_a_needs_human_the_user_put_back_ends_the_stored_approval() {
  flagged
  gate --approved "$ID" 7
  : >"$T/gh.log"
  gate 7 # the label is on the PR again, and neither the gate nor the train added it
  [ "$CODE" = 4 ] || fail "exit $CODE: $OUT"
  unlabelled && fail "stripped the user's label"
  [ -z "$(stored)" ] || fail "kept the approval"
  if queued; then fail "queued"; fi
}

test_a_label_the_gate_put_back_comes_off_when_the_approved_change_is_back() {
  flagged
  view 7
  gate --approved "$ID" 7
  patch '@@ -1,2 +1,2 @@' ' same' '-old' '+newer'
  gate 7
  [ "$CODE" = 4 ] && relabelled || fail "exit $CODE: $OUT"
  view 7 feat needs-human
  gate 7 # still another change: the gate's label stays the gate's
  [ "$CODE" = 4 ] || fail "exit $CODE: $OUT"
  patch '@@ -1,2 +1,2 @@' ' same' '-old' '+new'
  : >"$T/gh.log"
  gate 7
  [ "$CODE" = 0 ] && unlabelled || fail "exit $CODE: $OUT $(cat "$T/gh.log")"
}

test_a_wrong_id_on_a_user_labelled_pr_leaves_the_label_the_users() {
  flagged
  gate --approved 000000000000 7
  [ ! -e "$T/state/merge-train/o_R/relabelled-7" ] || fail "claimed the user's label"
}

test_a_queued_pr_declares_that_its_session_waits_for_the_train() {
  setup_gate; view 7; runs completed/success
  HERDR_PANE_ID=w1:p2 CLAUDE_CODE_SESSION_ID=s1 gate 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_eq "$(XDG_STATE_HOME="$T/state" declared w1:p2 s1)" "other: the merge train lands #7"
}
