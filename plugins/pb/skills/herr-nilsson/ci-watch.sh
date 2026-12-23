#!/bin/bash
# ci-watch.sh: wait for a PR's checks in one background job and mail the session the result, so no model turn
# polls CI. Start it detached, then wake on its result and end the turn:
#
#   setsid nohup <herr-nilsson skill dir>/ci-watch.sh <pr> >/dev/null 2>&1 &
#
# In Claude Code the wake is `ci-watch.sh --wait <pr> 2400` run in the background (the harness reports its exit);
# a session that already keeps a background `mail.sh wait ci-<pane>` or ends turns through pb's Stop hook gets the
# mail instead. `ci-watch.sh --wait <pr> [secs]` blocks until the exit file exists or secs (default 270) pass, then
# prints the exit file and the errors and exits 0, or exits 3, silent, when the watch is still running.
#
# The result is for the PR's current head (its branch's, which gh's PR view can lag). It waits up to 3 minutes for
# the PR to show that head with a workflow run on it, then `gh pr checks <pr> --watch --fail-fast`, retrying gh's
# "no checks reported" for about a minute (checks register a little after their run). Green also needs, 10 s later,
# every check finished, none failed and at least one passed (skipped and neutral pass), and every run on the head
# completed. A head that moved starts over. A head still unsettled after 30 minutes is red (exit 124).
#
# The exit code lands in $CI_WATCH_DIR/ci-<owner_repo>-<pr>.exit (0 is green), the head it is for in
# ci-<owner_repo>-<pr>.head and gh's errors in ci-<owner_repo>-<pr>.err: the directory is shared, so the repo is in the
# name. The newest watch of a PR (ci-<owner_repo>-<pr>.pid, its PID and mailbox) owns these files: an older one writes
# none of them, and mails its own result only to a box the newer one does not mail. `--wait` exits 3 when there is no
# result for the current head: silent while the watch runs, else with the reason on stderr (another head, the head or
# the repo could not be looked up, or a green result that names none). A result for another head with no watch alive
# exits 3 after a short grace, not at the deadline. Inside herdr ($HERDR_PANE_ID set) the watch claims the
# mailbox ci-<pane> for this pane with the sibling mail.sh and sends it one line: `ci #<pr>: green` or
# `ci #<pr>: red (exit <rc>)`, plus `: <last error>` when there is one, which the session reads as mail.
# CI_WATCH_DIR defaults to /tmp.
set -u

usage() {
  echo "usage: ci-watch.sh <pr> | ci-watch.sh --wait <pr> [secs]" >&2
  exit 2
}

num='^[0-9]+$'
dir=${CI_WATCH_DIR:-/tmp}
now() { date +%s; }

# A gh call is cut off after 60 s, or at --wait's deadline (at least 5 s). The one long watch has its own timeout.
wait_end=""
cut_gh() {
  local n=60 rc
  if [ -n "$wait_end" ]; then
    n=$((wait_end - $(now)))
    [ "$n" -gt 5 ] || n=5
  fi
  timeout "$n" gh "$@"
  rc=$?
  [ "$rc" != 124 ] || echo "ci-watch: gh $1 $2 timed out" >&2
  return "$rc"
}

# Sets files, the path its result files start with. $CI_WATCH_DIR is shared, so the name holds the repo.
name_files() {
  local repo
  repo=$(cut_gh repo view --json nameWithOwner --jq .nameWithOwner 2>"$try") && [ -n "$repo" ] || return 1
  files="$dir/ci-${repo//\//_}-$pr"
}

# Sets seen (the head gh shows for the PR, which its checks are read from) and tip (the head of its branch, which a
# push moves first). gh writes usage hints on stderr: it goes to $try, which only a failure's caller reads.
heads() {
  local view branch
  view=$(cut_gh pr view "$pr" --json headRefOid,headRefName,state,isCrossRepository \
    --jq '"\(.headRefOid) \(if .state == "OPEN" and (.isCrossRepository | not) then .headRefName else "" end)"' \
    2>"$try") || return 1
  read -r seen branch <<<"$view"
  tip=$seen
  [ -z "$branch" ] || tip=$(cut_gh api "repos/{owner}/{repo}/git/ref/heads/$branch" --jq .object.sha 2>"$try")
}

if [ "${1:-}" = --wait ]; then
  [[ ${2:-} =~ $num ]] && [[ ${3:-270} =~ $num ]] && [ $# -le 3 ] || usage
  pr=$2
  try=$(mktemp "$dir/ci-$pr.XXXXXX") || exit 2
  trap 'rm -f "$try"' EXIT
  wait_end=$(($(now) + ${3:-270}))
  until name_files; do
    left=$((wait_end - $(now)))
    [ "$left" -gt 0 ] || { cat "$try" >&2; exit 3; }
    sleep $((left < 10 ? left : 10))
  done
  exec {lock}>>"$files.lock" || exit 2
  idle=0
  while :; do
    why="" old=0
    if [ -f "$files.exit" ]; then
      looked=1
      heads || { looked=0; why=$(cat "$try"); why=${why:-ci-watch: the head lookup failed}; }
      flock -s "$lock"
      rc=$(cat "$files.exit" 2>/dev/null)
      head=$(cat "$files.head" 2>/dev/null)
      errors=$(cat "$files.err" 2>/dev/null)
      flock -u "$lock"
      if [ -z "$rc" ]; then
        why="" # a newer watch cleared it: running
      elif [ -z "$head" ]; then
        # A watch that never read a head can only be red.
        [ "$rc" = 0 ] || break
        why="ci-watch: the green result names no head; start a new watch if none is running"
      elif [ "$looked" = 1 ]; then
        [ "$head" != "$tip" ] || break
        why="ci-watch: the result is for head $head but the branch is at $tip; start a new watch if none is running"
        old=1
      fi
    fi
    # An old head's result changes only if a watch runs. One just started may not have written its pid: three looks.
    if [ "$old" = 1 ] && ! { read -r pid _ <"$files.pid" && kill -0 "$pid"; } 2>/dev/null; then
      idle=$((idle + 1))
      [ "$idle" -lt 3 ] || { echo "$why" >&2; exit 3; }
    else
      idle=0
    fi
    left=$((wait_end - $(now)))
    [ "$left" -gt 0 ] || { [ -z "$why" ] || echo "$why" >&2; exit 3; }
    sleep $((left < 10 ? left : 10))
  done
  echo "$rc"
  [ -z "$errors" ] || echo "$errors"
  exit 0
fi

[ $# -eq 1 ] && [[ $1 =~ $num ]] || usage
pr=$1
mail="$(dirname "$0")/mail.sh"
err=$(mktemp "$dir/ci-$pr.XXXXXX") && try=$(mktemp "$dir/ci-$pr.XXXXXX") || exit 2
trap 'rm -f "$err" "$try"' EXIT

box=""
if [ -n "${HERDR_PANE_ID:-}" ]; then
  box="ci-${HERDR_PANE_ID//[^A-Za-z0-9_-]/_}"
  bash "$mail" claim "$box" 2>>"$err" || box=""
fi

for k in $(seq 7); do
  name_files && break
  [ "$k" = 7 ] || { sleep 10; continue; }
  why="cannot name the repo: $(tail -n 1 "$try")"
  echo "ci-watch: $why" >&2
  [ -z "$box" ] || bash "$mail" send "$box" "ci #$pr: red (exit 2): $why"
  exit 2
done
exec {lock}>>"$files.lock" || exit 2

# The newest watch of a PR owns its result files.
flock "$lock"
echo "$$ $box" >"$files.pid" || exit 2
rm -f "$files.exit" "$files.head" "$files.err"
flock -u "$lock"

# heads, retried 10 s apart for about a minute.
lookup() {
  local k
  for k in $(seq 7); do
    heads && return
    [ "$k" = 7 ] || sleep 10
  done
  cat "$try" >>"$err"
  return 1
}

# Judges the checks of $head: 0 green, 124 not settled yet, else red. why says what was wrong.
judge() {
  local j rc left buckets running
  for j in $(seq 7); do
    left=$((deadline - $(now)))
    [ "$left" -gt 0 ] || return 124
    timeout "$left" gh pr checks "$pr" --watch --fail-fast --interval 30 >/dev/null 2>"$try"
    rc=$?
    grep -q 'no checks reported' "$try" && [ "$j" -lt 7 ] || break
    sleep 10
  done
  case $rc in
    0) ;;
    8 | 124) return 124 ;; # still pending, or the watch hit the deadline
    *) why=$(cat "$try"); return "$rc" ;;
  esac
  # Checks and runs that register after the first ones finished show up here.
  sleep 10
  buckets=$(cut_gh pr checks "$pr" --json bucket --jq 'map(.bucket) | join(" ")' 2>"$try") &&
    running=$(cut_gh run list --commit "$head" --limit 100 --json status \
      --jq 'map(select(.status != "completed")) | length' 2>"$try") || { why=$(cat "$try"); return 124; }
  case " $buckets " in
    *" fail "* | *" cancel "*) why="ci-watch: a check failed"; return 1 ;;
    *" pending "*) return 124 ;;
  esac
  [ "$running" = 0 ] || return 124
  [[ " $buckets " == *" pass "* ]] || { why="ci-watch: no check succeeded"; return 1; }
}

# Watches the current head until its CI settles, starting over when it moves. Sets head.
watch() {
  local deadline waited got
  lookup || return 1
  while :; do
    [ "$tip" = "$head" ] || { head=$tip waited=0 why="" deadline=$(($(now) + 1800)); }
    if [ "$(now)" -ge "$deadline" ]; then
      echo "ci-watch: the checks on the PR's current head had not settled after 30 minutes" >>"$err"
      [ -z "$why" ] || echo "$why" >>"$err"
      return 124
    fi
    # Up to 3 minutes for the PR to show the head and a run to register on it, else gh reads an older head's checks.
    if [ "$waited" -lt 18 ] && ! { [ "$seen" = "$head" ] &&
      [ -n "$(cut_gh run list --commit "$head" --limit 1 --json databaseId --jq '.[].databaseId' 2>"$try")" ]; }; then
      waited=$((waited + 1))
      sleep 10
      lookup || return 1
      continue
    fi
    got=124
    if [ "$seen" = "$head" ]; then
      judge
      got=$?
      lookup || return 1
      # A verdict counts only if the head did not move while it was read.
      if [ "$got" != 124 ] && [ "$tip" = "$head" ] && [ "$seen" = "$head" ]; then
        [ "$got" = 0 ] || [ -z "$why" ] || echo "$why" >>"$err"
        return "$got"
      fi
    fi
    sleep 10
    lookup || return 1
  done
}

head=""
watch
rc=$?
if [ "$rc" = 0 ]; then
  msg="ci #$pr: green"
else
  last=$(grep -v '^[[:space:]]*$' "$err" | tail -n 1)
  msg="ci #$pr: red (exit $rc)${last:+: $last}"
fi

flock "$lock"
read -r pid other <"$files.pid"
if [ "$pid" = $$ ]; then
  cat "$err" >"$files.err"
  [ -z "$head" ] || echo "$head" >"$files.head"
  echo "$rc" >"$files.exit"
elif [ "$other" = "$box" ]; then
  box="" # the newer watch mails this box itself
fi
flock -u "$lock"
[ -z "$box" ] || bash "$mail" send "$box" "$msg"
