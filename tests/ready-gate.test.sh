# pb merge-train skill: ready-gate.sh decides a ready PR's fate; ci-green.sh judges its CI.

GATE="$REPO/plugins/pb/skills/merge-train/ready-gate.sh"
GREEN="$REPO/plugins/pb/skills/merge-train/ci-green.sh"

# A fake gh answering from $T/gh: view-N.json, runs.json, threads (the unresolved count), issue-N.json, diff-N,
# applying -q as gh does and logging every call to $T/gh.log. A fake herdr logs to $T/herdr.log.
setup_gate() {
  mkdir -p "$T/bin" "$T/gh" "$T/.claude/herr-nilsson"
  echo 0 >"$T/gh/threads"
  cat >"$T/bin/gh" <<'EOF2'
#!/bin/bash
echo "$*" >>"$T/gh.log"
q=. f=""
args=("$@")
for i in "${!args[@]}"; do [ "${args[$i]}" = -q ] && q=${args[$((i + 1))]}; done
case "$1 $2" in
  "repo view") echo "${GH_REPO_NAME:-o/R}"; exit 0 ;;
  "pr view") f="view-$3.json" ;;
  "run list") f=runs.json ;;
  "api graphql") cat "$T/gh/threads"; exit 0 ;;
  "issue view") f="issue-$3.json" ;;
  "pr diff") cat "$T/gh/diff-$3" 2>/dev/null; exit 0 ;;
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
mode() { echo "{\"merge_mode\":{\"mode\":\"$1\"}}" >"$T/.claude/herr-nilsson/o_R.decisions.json"; }

gate() { OUT=$(HOME="$T" T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" bash "$GATE" "$@" 2>&1); CODE=$?; }

test_a_green_pr_in_mode_all_is_queued() {
  setup_gate; view 7; runs completed/success; mode all
  gate 7
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "queued #7"
  grep -qx 'pr merge 7 --squash --auto' "$T/gh.log" || fail "did not queue: $(cat "$T/gh.log")"
}

test_failing_ci_or_open_threads_are_not_ready() {
  setup_gate; view 7; runs completed/failure; echo 2 >"$T/gh/threads"; mode all
  gate 7
  [ "$CODE" = 1 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "not-ready #7"
  expect_contains "$OUT" "2 unresolved review threads"
  grep -q 'pr merge' "$T/gh.log" && fail "queued a PR that is not ready"
  true
}

test_with_no_merge_mode_it_asks_herr_nilsson() {
  setup_gate; view 7; runs completed/success
  gate 7
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "decide #7"
  grep -q '^agent prompt herr-nilsson-r .*decide: merge #7?' "$T/herdr.log" || fail "no decide mail: $(cat "$T/herdr.log")"
  grep -q 'pr merge' "$T/gh.log" && fail "queued without a yes"
  true
}

test_a_dotted_repo_asks_the_dashed_herr_nilsson_name() {
  setup_gate; view 7; runs completed/success
  GH_REPO_NAME=itfas/Itf.TollService gate 7
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "asked herr-nilsson-itf-tollservice "
  grep -q '^agent prompt herr-nilsson-itf-tollservice .*decide: merge #7?' "$T/herdr.log" || fail "no decide mail: $(cat "$T/herdr.log")"
}

test_safe_only_asks_about_a_risky_path_and_yes_overrides_it() {
  setup_gate; view 7; runs completed/success; mode safe-only
  printf 'src/a.ts\ndb/migrations/1.sql\n' >"$T/gh/diff-7"
  gate 7
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
  expect_contains "$OUT" "db/migrations/1.sql"
  gate --yes 7
  [ "$CODE" = 0 ] || fail "--yes did not queue: $CODE $OUT"
}

test_needs_human_on_the_spec_issue_means_verify_even_with_yes() {
  setup_gate; view 7 spec/42-thing; runs completed/success; mode all
  echo '{"labels":[{"name":"needs-human"}]}' >"$T/gh/issue-42.json"
  gate --yes 7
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
  setup_gate; view 7; runs completed/success; mode all; hinting_gh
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
