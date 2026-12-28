#!/usr/bin/env bash
# Ready gate: decides what happens to a PR its author reports ready, without a model.
#   ready-gate.sh [--approved <id>] <pr>
# Run from the repo's checkout. --approved is the user's approval in a verify round, <id> the 12-hex change id that
# round's `verify` line gave: it passes needs-human, and is kept in the merge train's state dir, so later runs need no
# flag. Once the PR is another change, needs-human is back. A needs-human the user put back ends the stored approval.
# One stdout line, its first word the outcome, and an exit code:
#   0 queued #N      CI green, no unresolved thread: `gh pr merge <N> --squash --auto` ran on the judged head
#   1 not-ready #N   lists the failing, pending or missing CI runs (ci-green.sh) and the unresolved thread count
#   4 verify #N      the PR or one of its issues has needs-human, or the PR is not the approved change: run the
#                    verify round; nothing is queued
#   2                bad arguments, or gh or the queue failed
# The PR's issues are those it closes and that of its branch spec/<n>-….
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { echo "usage: ready-gate.sh [--approved <id>] <pr>" >&2; exit 2; }
approved="" pr=""
while [ $# -gt 0 ]; do
  case $1 in
    --approved) [[ ${2:-} =~ ^[0-9a-f]{12}$ ]] || usage; approved=$2; shift ;;
    [0-9]*) [ -z "$pr" ] || usage; pr=$1 ;;
    *) usage ;;
  esac
  shift
done
[ -n "$pr" ] || usage

repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) && [ -n "$repo" ] || { echo "not a GitHub repo checkout" >&2; exit 2; }
# gh writes a usage hint on stderr when an agent calls `gh pr view`: shown only when the call fails.
errors=$(mktemp) || exit 2
trap 'rm -f "$errors"' EXIT
view=$(gh pr view "$pr" --json headRefName,headRefOid,labels,closingIssuesReferences 2>"$errors") ||
  { cat "$errors" >&2; echo "cannot read #$pr" >&2; exit 2; }

labelled=$(jq -r 'if any(.labels[]; .name == "needs-human") then 1 else empty end' <<<"$view")

head=$(jq -r .headRefOid <<<"$view")
change_of() { "$here/change-id.sh" "$repo" "$pr" "$head"; }

# An approval outlives this run, a red check and a pull from the train. The train pulls a labelled PR, so the
# label follows the approval: off while the PR is the approved change, back on once it is not. relabelled-<pr> marks a
# label the gate or the train put back; any other needs-human is the user's and ends a stored approval.
state="${XDG_STATE_HOME:-$HOME/.local/state}/merge-train/${repo//\//_}"
approval=$state/approved-$pr ours=$state/relabelled-$pr
[ -n "$labelled" ] || rm -f "$ours"
if [ -z "$approved" ] && [ -n "$labelled" ] && [ -e "$approval" ] && [ ! -e "$ours" ]; then
  rm -f "$approval" || { echo "cannot drop #$pr's approval" >&2; exit 2; }
fi
change="" altered=""
if [ -n "$approved" ] || [ -e "$approval" ]; then
  change=$(change_of) || { echo "cannot read #$pr's change" >&2; exit 2; }
  [ -n "$approved" ] || approved=$(cat "$approval") || { echo "cannot read #$pr's approval" >&2; exit 2; }
  if [ "$change" = "$approved" ]; then
    { mkdir -p "$state" && echo "$change" >"$approval"; } || { echo "cannot record #$pr's approval" >&2; exit 2; }
    if [ -n "$labelled" ]; then
      # Marked first: should the removal fail, the next run still knows the label may come off.
      { : >"$ours" && gh pr edit "$pr" --remove-label needs-human >/dev/null; } ||
        { echo "cannot take needs-human off #$pr" >&2; exit 2; }
      rm -f "$ours"
    fi
  else
    approved="" altered=1
    [ -n "$labelled" ] || { mkdir -p "$state" && : >"$ours"; } || { echo "cannot record #$pr's label" >&2; exit 2; }
    gh pr edit "$pr" --add-label needs-human >/dev/null || { echo "cannot label #$pr needs-human" >&2; exit 2; }
  fi
fi

# Ready: CI green (ci-green.sh's rule) and no unresolved review thread.
missing=()
ci=$("$here/ci-green.sh" "$pr" "$head" 2>&1)
case $? in
  0) ;;
  2) echo "${ci//$'\n'/, }" >&2; exit 2 ;; # gh failed: no verdict on CI
  *) missing+=("CI: ${ci//$'\n'/, }") ;;
esac
open=$(gh api graphql -F owner="${repo%/*}" -F name="${repo#*/}" -F number="$pr" -f query='
  query($owner: String!, $name: String!, $number: Int!) {
    repository(owner: $owner, name: $name) { pullRequest(number: $number) { reviewThreads(first: 100) { nodes { isResolved } } } }
  }' --jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved | not)] | length') || { echo "cannot read #$pr's review threads" >&2; exit 2; }
[ "$open" = 0 ] || missing+=("$open unresolved review threads")
if [ ${#missing[@]} -gt 0 ]; then
  msg=$(printf '%s; ' "${missing[@]}")
  echo "not-ready #$pr: ${msg%; }"
  exit 1
fi

# needs-human on the PR or one of its issues: the user verifies it first.
flagged=""
if [ -n "$altered" ]; then
  flagged="needs-human on the PR (it is not the change the user approved)"
elif [ -z "$approved" ]; then
  issues=$(jq -r '(.headRefName | capture("^spec/(?<n>[0-9]+)-").n // empty), .closingIssuesReferences[].number' <<<"$view" | sort -u)
  [ -z "$labelled" ] || flagged="the PR"
  for n in $issues; do
    labels=$(gh issue view "$n" --json labels -q '.labels[].name') || { echo "cannot read issue #$n" >&2; exit 2; }
    grep -qx needs-human <<<"$labels" && flagged="${flagged:+$flagged, }issue #$n"
  done
  [ -z "$flagged" ] || flagged="needs-human on $flagged"
fi
if [ -n "$flagged" ]; then
  [ -n "$change" ] || change=$(change_of) || { echo "cannot read #$pr's change" >&2; exit 2; }
  echo "verify #$pr: $flagged; run your verify round on change $change, nothing was queued"
  exit 4
fi

# --match-head-commit: a head that moved since it was judged queues nothing.
gh pr merge "$pr" --squash --auto --match-head-commit "$head" >/dev/null ||
  { echo "gh pr merge $pr --squash --auto failed (head $head judged)" >&2; exit 2; }
# A green PR can merge before the train's next poll: this marker makes the train track it, and so report the merge.
{ mkdir -p "$state" && : >"$state/queued-$pr"; } || echo "cannot tell the merge train about #$pr: its merge may go unreported" >&2
"$here/../../bin/attention" declare other "the merge train lands #$pr" >/dev/null 2>&1 || true
echo "queued #$pr: auto-merge on; the merge train lands it"
