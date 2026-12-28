# ci-watch.sh: the result files of a PR's checks, and --wait.
CIWATCH="$REPO/plugins/pb/skills/shippediduda/ci-watch.sh"

ciwatch() { OUT=$(env T="$T" PATH="$T/bin:$PATH" CI_WATCH_DIR="$T" XDG_STATE_HOME="$T/state" bash "$CIWATCH" "$@" 2>&1); CODE=$?; }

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
  chmod +x "$T/bin/gh" "$T/bin/sleep"
}
result() { echo "$(cat "$T/ci-o_r-7.exit") $(cat "$T/ci-o_r-7.head")"; }

test_ci_watch_wait_exits_3_while_the_watch_runs() {
  setup_ci
  ciwatch --wait 7 1
  [ "$CODE" = 3 ] || fail "exit $CODE: $OUT"
}

test_ci_watch_records_red() {
  setup_ci
  CI_RC=1 CI_ERR='boom' ciwatch 7
  expect_eq "$(cat "$T/ci-o_r-7.exit")" 1
  ciwatch --wait 7 1
  [ "$CODE" = 0 ] || fail "--wait exit $CODE"
  expect_contains "$OUT" "boom"
}

test_ci_watch_records_green() {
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
