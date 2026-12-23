#!/usr/bin/env bash
# The CI verdict on a PR's current head: exit 0 only when every run on it has finished, the latest run of every
# workflow ended in success, skipped or neutral, and at least one in success.
#   ci-green.sh <pr>
# Mergeable state alone is not enough: an UNSTABLE PR with cancelled runs lets `gh pr merge --auto` land it
# before its CI ran. A cancelled run is re-run (and blocks); a failed, running or missing one only blocks.
# Skipped and neutral pass, so a path-filtered workflow does not block; a head with only those has no CI run.
set -uo pipefail
[ $# -eq 1 ] || { echo "usage: ci-green.sh <pr>" >&2; exit 2; }
# gh writes usage hints on stderr when an agent calls it: shown only when the call fails.
errors=$(mktemp) || exit 2
trap 'rm -f "$errors"' EXIT
sha=$(gh pr view "$1" --json headRefOid -q .headRefOid 2>"$errors") && [ -n "$sha" ] ||
  { cat "$errors" >&2; echo "cannot read #$1's head commit" >&2; exit 2; }
runs=$(gh run list --commit "$sha" --limit 100 --json databaseId,workflowName,status,conclusion,createdAt 2>"$errors") ||
  { cat "$errors" >&2; echo "cannot list runs for $sha" >&2; exit 2; }
# The latest run of every workflow, and any older one still unfinished.
judged=$(jq -c 'group_by(.workflowName) | map(max_by(.createdAt) as $new
  | $new, (.[] | select(.status != "completed" and .databaseId != $new.databaseId)))' <<<"$runs")
jq -e 'any(.[]; .status != "completed" or (.conclusion | IN("skipped", "neutral") | not))' <<<"$judged" >/dev/null ||
  { echo "no CI run on #$1's head $sha" >&2; exit 1; }
bad=$(jq -r '.[] | select(.status != "completed" or (.conclusion | IN("success", "skipped", "neutral") | not))
  | "\(.workflowName) \(.databaseId) \(.status)/\(.conclusion // "-")"' <<<"$judged")
[ -z "$bad" ] || {
  echo "#$1's head $sha is not green: $bad" >&2
  for id in $(jq -r '.[] | select(.conclusion == "cancelled") | .databaseId' <<<"$judged"); do gh run rerun "$id" >/dev/null; done
  exit 1
}
