# pb merge-train skill: the script levels one PR at a time and pulls stuck ones from the train.

TRAIN="$REPO/plugins/pb/skills/merge-train/merge-train.sh"

# A fake gh answering from JSON fixtures in $T/gh (prs.json, checks-N.json, view-N.json, runs.json),
# applying -q as gh does, and logging every call to $T/gh.log. A fake herdr logs to $T/herdr.log.
setup_train() {
  mkdir -p "$T/bin" "$T/gh"
  echo '{"nameWithOwner":"o/r"}' >"$T/gh/repo.json"
  echo '[]' >"$T/gh/runs.json"
  cat >"$T/bin/gh" <<'EOF'
#!/bin/bash
echo "$*" >>"$T/gh.log"
q=. f=""
args=("$@")
for i in "${!args[@]}"; do [[ ${args[$i]} == @(-q|--jq) ]] && q=${args[$((i + 1))]}; done
[ "$1 $2" = "pr list" ] && [ -f "$T/gh/fail-list" ] && exit 1
case "$1 $2" in
  "repo view") f=repo.json ;;
  "pr list") f=prs.json ;;
  "pr checks") f="checks-$3.json" ;;
  "pr view") f="view-$3.json" ;;
  "run list") f=runs.json ;;
  "api --paginate") [[ $3 == */pulls/*/files* ]] || exit 0; n=${3#*/pulls/}; f="files-${n%%/*}.json"; [ -f "$T/gh/$f" ] || exit 1 ;;
  "api graphql") echo 0; exit 0 ;;
  *) exit 0 ;;
esac
[ -f "$T/gh/$f" ] && jq -r "$q" "$T/gh/$f"
EOF
  printf '#!/bin/bash\necho "$*" >>"$T/herdr.log"\n' >"$T/bin/herdr"
  chmod +x "$T/bin/gh" "$T/bin/herdr"
}

pr() { echo "{\"number\":$1,\"mergeStateStatus\":\"$2\",\"headRefOid\":\"sha$1\",\"autoMergeRequest\":{}}"; }
checks() { local n=$1; shift; printf '%s\n' "$@" | jq -Rn '[inputs | {bucket: .}]' >"$T/gh/checks-$n.json"; }

run_train() {
  OUT=$(T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" bash "$TRAIN" --once "$@" 2>&1)
}

test_levels_the_oldest_behind_pr_when_nothing_is_in_flight() {
  setup_train
  echo "[$(pr 12 BEHIND), $(pr 9 BEHIND)]" >"$T/gh/prs.json"
  checks 12 pass; checks 9 pass
  run_train
  grep -qx 'pr update-branch 9' "$T/gh.log" || fail "did not level #9: $(cat "$T/gh.log")"
  grep -q 'update-branch 12' "$T/gh.log" && fail "levelled #12 too"
  true
}

test_waits_while_a_queued_pr_has_ci_running() {
  setup_train
  echo "[$(pr 9 BLOCKED), $(pr 12 BEHIND)]" >"$T/gh/prs.json"
  checks 9 pass pending; checks 12 pass
  run_train
  grep -q 'update-branch' "$T/gh.log" && fail "levelled a PR while #9 ran CI"
  true
}

test_a_failed_pr_is_rerun_once_then_pulled_and_the_train_moves_on() {
  setup_train
  echo "[$(pr 9 BLOCKED), $(pr 12 BEHIND)]" >"$T/gh/prs.json"
  checks 9 pass fail; checks 12 pass
  echo '[{"databaseId":77,"conclusion":"failure"},{"databaseId":78,"conclusion":"success"}]' >"$T/gh/runs.json"
  run_train
  grep -qx 'run rerun 77 --failed' "$T/gh.log" || fail "did not rerun the failed run: $(cat "$T/gh.log")"
  grep -q 'update-branch' "$T/gh.log" && fail "levelled #12 during the rerun"
  : >"$T/gh.log"
  run_train
  grep -qx 'pr merge 9 --disable-auto' "$T/gh.log" || fail "did not pull #9 after the second failure"
  grep -qx 'pr update-branch 12' "$T/gh.log" || fail "train did not move on to #12"
  grep -q 'pulled #9' <<<"$OUT" || fail "pull not logged: $OUT"
}

test_a_conflicting_pr_is_pulled() {
  setup_train
  echo "[$(pr 9 DIRTY)]" >"$T/gh/prs.json"
  run_train
  grep -qx 'pr merge 9 --disable-auto' "$T/gh.log" || fail "did not pull DIRTY #9"
  grep -q 'conflicts with main' <<<"$OUT" || fail "conflict not logged: $OUT"
}

test_a_needs_human_pr_is_held_for_verification() {
  setup_train
  echo "[$(pr 9 CLEAN | jq -c '.labels = [{"name":"needs-human"}]'), $(pr 12 BEHIND)]" >"$T/gh/prs.json"
  checks 9 pass; checks 12 pass
  run_train
  grep -qx 'pr merge 9 --disable-auto' "$T/gh.log" || fail "did not pull needs-human #9: $(cat "$T/gh.log")"
  grep -qF 'pulled #9 from the train: it is labelled needs-human: a human verifies it first. Auto-merge is off; queue it again once approved.' <<<"$OUT" ||
    fail "hold not logged: $OUT"
  grep -qx 'pr update-branch 12' "$T/gh.log" || fail "the train stopped for the held PR"
  grep -q 'disable-auto' <<<"$(grep -v 'merge 9' "$T/gh.log")" && fail "pulled another PR"
  true
}

test_a_green_but_blocked_pr_is_pulled_after_three_rounds() {
  setup_train
  echo "[$(pr 9 BLOCKED)]" >"$T/gh/prs.json"
  checks 9 pass
  run_train; run_train
  grep -q 'disable-auto' "$T/gh.log" && fail "pulled before the third round"
  run_train
  grep -qx 'pr merge 9 --disable-auto' "$T/gh.log" || fail "did not pull #9 on the third round"
}

test_logs_a_merge() {
  setup_train
  echo "[$(pr 9 CLEAN)]" >"$T/gh/prs.json"
  checks 9 pass
  run_train
  echo '[]' >"$T/gh/prs.json"
  echo '{"state":"MERGED"}' >"$T/gh/view-9.json"
  run_train
  grep -q 'merged #9' <<<"$OUT" || fail "merge not logged: $OUT"
}

test_a_behind_pr_with_old_failures_is_levelled_not_pulled() {
  setup_train
  echo "[$(pr 9 BEHIND)]" >"$T/gh/prs.json"
  checks 9 fail
  run_train
  grep -qx 'pr update-branch 9' "$T/gh.log" || fail "did not level #9"
  grep -qE 'disable-auto|rerun' "$T/gh.log" && fail "judged a stale run"
  true
}

# enqueue: queue one PR, start the train if none runs.
run_enqueue() {
  OUT=$(T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" bash "$TRAIN" enqueue "$@" 2>&1)
}

hold_train_lock() { # a stand-in for a running train: holds the lock until killed
  mkdir -p "$T/state/merge-train/o_r"
  (exec 8>"$T/state/merge-train/o_r/lock"; flock 8; exec sleep 30) &
  HOLDER=$!
  sleep 0.2
}

test_enqueue_turns_on_auto_merge() {
  setup_train
  hold_train_lock
  run_enqueue 9
  kill "$HOLDER"
  grep -qx 'pr merge 9 --squash --auto' "$T/gh.log" || fail "did not queue #9: $(cat "$T/gh.log")"
}

test_enqueue_starts_the_train_when_none_runs() {
  setup_train
  echo "[$(pr 9 CLEAN)]" >"$T/gh/prs.json"
  checks 9 pass
  run_enqueue 9 --once
  grep -q 'started the train' <<<"$OUT" || fail "no train started: $OUT"
  for _ in $(seq 50); do grep -q 'queue: #9' "$T/state/merge-train/o_r/train.log" 2>/dev/null && break; sleep 0.1; done
  grep -q 'queue: #9 CLEAN' "$T/state/merge-train/o_r/train.log" || fail "train did not run a round"
  for _ in $(seq 50); do [ -e "$T/state/merge-train/o_r/pid" ] || break; sleep 0.1; done
  pid=$(cat "$T/state/merge-train/o_r/pid" 2>/dev/null) && kill "$pid" 2>/dev/null && fail "the --once train did not exit"
  true
}

test_enqueue_starts_no_second_train() {
  setup_train
  hold_train_lock
  run_enqueue 9 --once
  kill "$HOLDER"
  grep -q 'already runs' <<<"$OUT" || fail "did not see the running train: $OUT"
  [ ! -e "$T/state/merge-train/o_r/train.log" ] || fail "started a second train"
}

test_a_pr_that_merges_on_enqueue_is_still_logged() {
  setup_train
  hold_train_lock
  echo '{"state":"MERGED"}' >"$T/gh/view-9.json"
  run_enqueue 9
  kill "$HOLDER"; wait "$HOLDER" 2>/dev/null
  echo '[]' >"$T/gh/prs.json"
  run_train
  grep -q 'merged #9' <<<"$OUT" || fail "merge not logged: $OUT"
}

# status.json: the train's state.
status() { jq -c "$1" "$T/state/merge-train/o_r/status.json"; }

test_writes_status_json_in_landing_order() {
  setup_train
  echo "[$(pr 12 BEHIND), $(pr 11 CLEAN), $(pr 9 BLOCKED)]" >"$T/gh/prs.json"
  checks 9 pass pending; checks 11 pass
  run_train
  expect_eq "$(status '[.queue[] | [.pr, .merge_state, .ci]]')" \
    '[[9,"BLOCKED","running"],[11,"CLEAN","passing"],[12,"BEHIND",""]]'
  expect_eq "$(status '[.version, .repo, .next, .running]')" '[1,"o/r",9,false]'
}

test_status_json_records_pulls_and_merges() {
  setup_train
  echo "[$(pr 9 DIRTY), $(pr 12 CLEAN)]" >"$T/gh/prs.json"
  checks 12 pass
  run_train
  expect_eq "$(status '[.queue[].pr, .last_pulled.pr, .last_pulled.reason]')" '[12,9,"it conflicts with main"]'
  echo '[]' >"$T/gh/prs.json"
  echo '{"state":"MERGED"}' >"$T/gh/view-12.json"
  run_train
  expect_eq "$(status '[.queue, .next, .last_merged.pr, .last_pulled.pr]')" '[[],0,12,9]'
}

test_status_json_keeps_the_last_queue_when_the_list_fails() {
  setup_train
  echo "[$(pr 11 CLEAN)]" >"$T/gh/prs.json"
  checks 11 pass
  run_train
  touch "$T/gh/fail-list"
  run_train
  expect_eq "$(status '[.queue[].pr, .next, .running]')" '[11,11,false]'
}

test_checks_without_a_success_are_not_passing() {
  setup_train
  echo "[$(pr 9 BLOCKED), $(pr 11 BLOCKED)]" >"$T/gh/prs.json"
  checks 9 skipping skipping; checks 11 pass skipping
  run_train
  local st=$T/state/merge-train/o_r/status.json
  expect_eq "$(jq -r '[.queue[] | "\(.pr)=\(.ci)"] | join(" ")' "$st")" "9= 11=passing"
}

test_a_pr_merged_before_the_first_poll_is_logged_once_and_its_marker_removed() {
  setup_train
  mkdir -p "$T/state/merge-train/o_r"
  : >"$T/state/merge-train/o_r/queued-9"
  echo '[]' >"$T/gh/prs.json"
  echo '{"state":"MERGED","headRefName":"x"}' >"$T/gh/view-9.json"
  run_train
  expect_eq "$(grep -c 'merged #9' <<<"$OUT")" 1
  [ ! -e "$T/state/merge-train/o_r/queued-9" ] || fail "marker left behind"
  : >"$T/state/merge-train/o_r/queued-9" # the gate run again on the merged PR
  run_train
  expect_eq "$(grep -c 'merged #9' <<<"$OUT")" 0
}

test_a_marked_pr_is_kept_while_github_cannot_be_read() {
  setup_train
  mkdir -p "$T/state/merge-train/o_r"
  : >"$T/state/merge-train/o_r/queued-9"
  touch "$T/gh/fail-list" # and no view-9.json: the view fails too
  run_train
  rm "$T/gh/fail-list"
  echo '[]' >"$T/gh/prs.json"
  echo '{"state":"MERGED"}' >"$T/gh/view-9.json"
  run_train
  grep -q 'merged #9' <<<"$OUT" || fail "merge lost: $OUT"
}

test_enqueue_declares_that_its_session_waits_for_the_train() {
  setup_train
  hold_train_lock
  HERDR_PANE_ID=w1:p2 CLAUDE_CODE_SESSION_ID=s1 run_enqueue 9
  kill "$HOLDER"
  expect_eq "$(XDG_STATE_HOME="$T/state" declared w1:p2 s1)" "other: the merge train lands #9"
}

test_enqueue_is_the_same_outside_herdr_and_when_declaring_fails() {
  setup_train
  hold_train_lock
  run_enqueue 9
  expect_eq "$?" 0
  local plain=$OUT
  printf '#!/bin/bash\nexit 1\n' >"$T/bin/herdr"
  HERDR_PANE_ID=w1:p2 run_enqueue 9
  expect_eq "$?" 0
  expect_eq "$OUT" "$plain"
  kill "$HOLDER"
}

# change N LINE: PR N's diff; approve N: the user approved it as it is now
change() { jq -n --arg p "$2" '[{filename: "a", status: "modified", sha: "blob", patch: $p}]' >"$T/gh/files-$1.json"; }
approve() {
  mkdir -p "$T/state/merge-train/o_r"
  T="$T" PATH="$T/bin:$PATH" bash "$REPO/plugins/pb/skills/merge-train/change-id.sh" o/r "$1" "sha$1" >"$T/state/merge-train/o_r/approved-$1"
}
at_head() { echo "[$(pr 9 "$1" | jq -c --arg s "$2" '.headRefOid = $s')]" >"$T/gh/prs.json"; }
approved_and_queued() { setup_train; change 9 '+new'; approve 9; checks 9 pass; at_head CLEAN sha9; run_train; }
pulled9() { grep -qx 'pr merge 9 --disable-auto' "$T/gh.log"; }

test_a_push_that_changes_an_approved_queued_pr_pulls_it_and_labels_it() {
  for mss in CLEAN BLOCKED BEHIND; do
    approved_and_queued
    pulled9 && fail "pulled the approved change: $OUT"
    change 9 '+unseen'; at_head "$mss" sha-new
    run_train
    pulled9 || fail "$mss: an unseen change stayed queued: $OUT"
    grep -qx 'pr edit 9 --add-label needs-human' "$T/gh.log" || fail "no label: $(cat "$T/gh.log")"
    [ -e "$T/state/merge-train/o_r/relabelled-9" ] || fail "the label looks like the user's"
    grep -q 'pulled #9 .*not the change the user approved' <<<"$OUT" || fail "not logged: $OUT"
    grep -q 'update-branch 9' "$T/gh.log" && fail "levelled it"
    rm -rf "$T/state" "$T/gh.log"
  done
}

test_merging_main_into_an_approved_pr_triggers_nothing() {
  approved_and_queued
  change 9 '+new'; at_head CLEAN sha-levelled
  run_train
  pulled9 && fail "pulled a levelled PR: $OUT"
  grep -q 'pr edit' "$T/gh.log" && fail "labelled it"
  : >"$T/gh.log"
  run_train
  grep -q '/files' "$T/gh.log" && fail "read the change again on a head already checked"
  true
}

test_an_approved_pr_whose_change_cannot_be_read_is_pulled() {
  approved_and_queued
  rm "$T/gh/files-9.json"; at_head CLEAN sha-new
  run_train
  pulled9 || fail "left it queued: $OUT"
  grep -q 'pulled #9 .*change cannot be read' <<<"$OUT" || fail "not logged: $OUT"
}

# The real gate queues a PR that merges at once; the train still logs it (#174).
test_a_pr_the_gate_queued_that_merged_at_once_is_logged() {
  setup_train; checks 9 pass
  echo '{"title":"t","url":"u","headRefName":"x","headRefOid":"sha9","labels":[],"closingIssuesReferences":[]}' >"$T/gh/view-9.json"
  echo '[{"databaseId":1,"workflowName":"ci","status":"completed","conclusion":"success","createdAt":"2026-01-01"}]' >"$T/gh/runs.json"
  OUT=$(T="$T" HOME="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" bash "$REPO/plugins/pb/skills/merge-train/ready-gate.sh" 9 2>&1) ||
    fail "gate: $OUT"
  echo '[]' >"$T/gh/prs.json"
  echo '{"state":"MERGED","headRefName":"x"}' >"$T/gh/view-9.json"
  run_train
  expect_eq "$(grep -c 'merged #9' <<<"$OUT")" 1
}
