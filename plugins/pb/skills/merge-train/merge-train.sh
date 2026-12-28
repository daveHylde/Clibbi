#!/usr/bin/env bash
# Merge train for a GitHub repo whose main requires branches up to date and has no merge queue.
# Lands the open PRs that have auto-merge on, one at a time: brings the oldest BEHIND one level with
# main only while no other queued PR has CI running, so each merges on its own green run.
#   merge-train.sh [--interval <s>] [--hours <h>] [--once]
#   merge-train.sh enqueue <N> [train options]
# Run from the repo's checkout. The train writes one log line per round to stdout.
# enqueue turns on squash auto-merge for PR N and starts the train in the background (train options passed on, log in
# the state dir) if none runs. In a herdr pane it also declares to pb's attention that the session waits for the train.
# A PR is pulled from the train (auto-merge off) when it:
#   - fails a check twice on one head commit level with main (the first failure reruns the failed jobs once);
#   - conflicts with main (DIRTY);
#   - stays BLOCKED with no check failing or running for 3 rounds (review or threads open);
#   - is labelled needs-human: a human verifies it in a verify wizard first, then the label comes off;
#   - was approved by the user (ready-gate.sh --approved) and a push made it another change, or the change cannot be
#     read; needs-human goes back on a changed one.
# Pulled and merged PRs are lines in that log, and status.json's last_pulled and last_merged. A merge the ready gate
# queued is logged even when it happened before the first poll (the gate's queued-<pr> marker, removed here).
# The train writes its state to status.json in the state dir at start, after each round and on exit
# (schema in SKILL.md).
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

cmd=train pr=""
if [ "${1:-}" = enqueue ]; then
  cmd=enqueue pr=${2:-}
  [[ "$pr" =~ ^[0-9]+$ ]] || { echo "usage: merge-train.sh enqueue <N> [train options]" >&2; exit 2; }
  shift 2
fi
interval=60 hours=12 once=0 train_args=()
while [ $# -gt 0 ]; do
  case $1 in
    --interval) interval=$2; train_args+=("$1" "$2"); shift 2 ;;
    --hours) hours=$2; train_args+=("$1" "$2"); shift 2 ;;
    --once) once=1; train_args+=("$1"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) || { echo "not a GitHub repo checkout" >&2; exit 2; }
state="${XDG_STATE_HOME:-$HOME/.local/state}/merge-train/${repo//\//_}"
mkdir -p "$state"

if [ "$cmd" = enqueue ]; then
  # A PR already mergeable may merge at once (or refuse auto-merge because it just did).
  gh pr merge "$pr" --squash --auto || [ "$(gh pr view "$pr" --json state -q .state)" = MERGED ] || exit 1
  # Tracked now, so the train reports the merge even if the PR never shows up in its queue.
  touch "$state/tracked"; grep -qx "$pr" "$state/tracked" || echo "$pr" >>"$state/tracked"
  # The session that queued it waits for the train, not the user (pb's attention); best effort.
  "$here/../../bin/attention" declare other "the merge train lands #$pr" >/dev/null 2>&1 || true
  if flock -n "$state/lock" true; then
    nohup "$0" "${train_args[@]}" >>"$state/train.log" 2>&1 </dev/null &
    echo "queued #$pr; started the train (pid $!, log $state/train.log)"
  else
    echo "queued #$pr; the train already runs (pid $(cat "$state/pid" 2>/dev/null))"
  fi
  exit 0
fi

exec 9>"$state/lock"
flock -n 9 || { echo "a train already runs for $repo" >&2; exit 3; }
echo $$ >"$state/pid"

log() { echo "$(date +%T) $*"; }

now() { date -u +%FT%TZ; }
started=$(now) stops=$(date -u -d "+$hours hours" +%FT%TZ)
last_merged=null last_pulled=null
if [ -s "$state/status.json" ]; then
  last_merged=$(jq -c '.last_merged // null' "$state/status.json" 2>/dev/null) || last_merged=null
  last_pulled=$(jq -c '.last_pulled // null' "$state/status.json" 2>/dev/null) || last_pulled=null
fi
# shown: the PRs status.json lists. Until the first round lists PRs it is the last known queue (CI unknown);
# a failed list keeps it.
shown=$(jq -c '[.queue[]? | {number: .pr, title, autoMergeRequest: {}, mergeStateStatus: .merge_state}]' \
  "$state/status.json" 2>/dev/null) || shown='[]'
[ -n "$shown" ] || shown='[]'
declare -A ci=() pulled=()

write_status() { # write_status true|false: the queue in landing order, atomically
  local n cis=""
  for n in "${!ci[@]}"; do cis+="$n ${ci[$n]}"$'\n'; done
  jq -n --argjson running "$1" --argjson pid $$ --arg repo "$repo" --arg started "$started" --arg stops "$stops" \
    --argjson prs "$shown" --arg cis "$cis" --arg pulls "${!pulled[*]}" --argjson lm "$last_merged" --argjson lp "$last_pulled" '
    def pairs: split("\n") | map(select(. != "") | split(" ") | {(.[0]): .[1]}) | add // {};
    ($cis | pairs) as $ci | ($pulls | split(" ")) as $gone
    | [ $prs[] | select(.autoMergeRequest != null) | (.number | tostring) as $n | select($gone | index($n) | not)
        | {pr: .number, title, merge_state: .mergeStateStatus, ci: ($ci[$n] // "")} ]
    | sort_by([.merge_state == "BEHIND", .pr]) as $q
    | {version: 1, repo: $repo, updated_at: (now | todate), running: $running, pid: $pid,
       started_at: $started, stops_at: $stops, queue: $q, next: ($q[0].pr // 0),
       last_merged: $lm, last_pulled: $lp}' >"$state/status.json.tmp" && mv "$state/status.json.tmp" "$state/status.json"
}
trap 'write_status false; rm -f "$state/pid"' EXIT
write_status true

pull() { # pull N REASON [UNTIL]: UNTIL ends the report's "queue it again once …" (default: fixed)
  gh pr merge "$1" --disable-auto >/dev/null 2>&1
  rm -f "$state/green-blocked-$1"
  pulled[$1]=1
  last_pulled=$(jq -nc --argjson pr "$1" --arg at "$(now)" --arg reason "$2" '{pr: $pr, at: $at, reason: $reason}')
  log "pulled #$1 from the train: $2. Auto-merge is off; queue it again once ${3:-fixed}."
}

vouch() { # vouch N SHA: a queued PR the user approved stays only while it is that change (change-id.sh), else it is pulled
  local approved change
  [ -e "$state/approved-$1" ] || return 0
  # Checked once per head and approval: vouched-<N> holds the pair that passed.
  if approved=$(cat "$state/approved-$1"); then
    [ "$(cat "$state/vouched-$1" 2>/dev/null)" != "$2 $approved" ] || return 0
    if change=$("$here/change-id.sh" "$repo" "$1" "$2"); then
      [ "$change" != "$approved" ] || { echo "$2 $approved" >"$state/vouched-$1"; return 0; }
      # relabelled-<N>: the gate may take this label off again once the PR is the approved change.
      : >"$state/relabelled-$1"
      gh pr edit "$1" --add-label needs-human >/dev/null 2>&1 || log "#$1: cannot label it needs-human"
      pull "$1" "it is not the change the user approved (needs-human is back on it)" "approved"
      return 1
    fi
  fi
  pull "$1" "its change cannot be read, so not whether it is the one the user approved" "the ready gate has passed it"
  return 1
}

end=$((SECONDS + hours * 3600))
touch "$state/tracked" "$state/merged"
while :; do
  # PRs the ready gate queued. Taken before the list below, which then shows each one queued unless it already merged.
  for f in "$state"/queued-*; do
    [ -e "$f" ] || continue
    n=${f##*/queued-}
    grep -qx "$n" "$state/tracked" || echo "$n" >>"$state/tracked"
    rm -f "$f"
  done
  listed=1
  prs=$(gh pr list --state open --limit 100 --json number,title,autoMergeRequest,mergeStateStatus,headRefOid,labels) \
    && shown=$prs || { listed=0 prs='[]'; }
  queued=$(jq -r '.[] | select(.autoMergeRequest != null) | "\(.number) \(.mergeStateStatus) \(.headRefOid)"' <<<"$prs")
  held=$(jq -r '.[] | select(.autoMergeRequest != null) | select([.labels[]?.name | ascii_downcase] | index("needs-human")) | .number' <<<"$prs")
  ci=() pulled=()

  # Tracked PRs that left the queue: merged, closed, or auto-merge turned off by someone.
  while read -r n; do
    [ -z "$n" ] && continue
    grep -q "^$n " <<<"$queued" && continue
    st=$(gh pr view "$n" --json state -q .state 2>/dev/null) || continue # ask again
    if [ "$st" = MERGED ]; then
      # `merged` keeps a PR queued again after its merge from being logged twice.
      if ! grep -qx "$n" "$state/merged"; then
        log "merged #$n."
        echo "$n" >>"$state/merged"
        last_merged=$(jq -nc --argjson pr "$n" --arg at "$(now)" '{pr: $pr, at: $at}')
      fi
    elif [ "$listed" = 0 ]; then
      continue # without the list, an open PR may still be queued
    fi
    sed -i "/^$n\$/d" "$state/tracked"
  done <"$state/tracked"

  in_flight=0 behind=""
  while read -r n mss sha; do
    [ -z "$n" ] && continue
    grep -qx "$n" "$state/tracked" || echo "$n" >>"$state/tracked"
    if grep -qx "$n" <<<"$held"; then pull "$n" "it is labelled needs-human: a human verifies it first" "approved"; continue; fi
    if [ "$mss" = DIRTY ]; then pull "$n" "it conflicts with main"; continue; fi
    vouch "$n" "$sha" || continue
    # A BEHIND PR cannot merge: its checks are levelling's business, so they neither block nor count.
    if [ "$mss" = BEHIND ]; then behind+="$n"$'\n'; continue; fi
    buckets=$(gh pr checks "$n" --json bucket -q '.[].bucket' 2>/dev/null | sort | uniq -c)
    failing=$(awk '$2=="fail"||$2=="cancel"{s+=$1} END{print s+0}' <<<"$buckets")
    pending=$(awk '$2=="pending"{s+=$1} END{print s+0}' <<<"$buckets")
    if [ "$failing" -gt 0 ]; then
      ci[$n]=failing
      if [ -e "$state/rerun-$sha" ]; then
        pull "$n" "$failing check(s) failed again after one rerun on ${sha:0:7}"
      else
        touch "$state/rerun-$sha"
        gh run list --commit "$sha" --json databaseId,conclusion \
          -q '.[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .databaseId' |
          while read -r id; do gh run rerun "$id" --failed >/dev/null 2>&1; done
        log "#$n: $failing check(s) failed on ${sha:0:7}, rerunning the failed jobs once"
        ci[$n]=running
        in_flight=1
      fi
      continue
    fi
    # The verdict ci-green.sh gives: skipped and neutral pass, but passing needs one success.
    if [ "$pending" -gt 0 ]; then ci[$n]=running
    elif awk '$2=="pass"{found=1} END{exit !found}' <<<"$buckets"; then ci[$n]=passing; fi
    case $mss in
      BLOCKED | UNSTABLE)
        if [ "$pending" -gt 0 ]; then in_flight=1; rm -f "$state/green-blocked-$n"
        else
          c=$(($(cat "$state/green-blocked-$n" 2>/dev/null || echo 0) + 1))
          echo "$c" >"$state/green-blocked-$n"
          if [ "$c" -ge 3 ]; then pull "$n" "blocked with no check failing or running (review or open threads?)"
          else in_flight=1; fi
        fi ;;
      *) in_flight=1 ;; # CLEAN, HAS_HOOKS, UNKNOWN: merging or still computing
    esac
  done <<<"$queued"

  next=$(sort -n <<<"$behind" | sed '/^$/d' | head -1)
  if [ "$in_flight" -eq 0 ] && [ -n "$next" ]; then
    gh pr update-branch "$next" >/dev/null 2>&1 && log "brought #$next level with main"
  fi
  log "queue: $(echo $queued | awk '{for(i=1;i<=NF;i+=3) printf "#%s %s ", $i, $(i+1)}')"
  write_status true

  [ "$once" -eq 1 ] && exit 0
  [ $SECONDS -ge $end ] && { log "stopping after ${hours}h"; exit 0; }
  sleep "$interval"
done
