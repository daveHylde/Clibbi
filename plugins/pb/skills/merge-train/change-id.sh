#!/usr/bin/env bash
# A PR's change id, shared by ready-gate.sh and merge-train.sh: a hash of its diff without the hunk headers, so merging
# the base branch leaves it alone unless that touched the lines around the PR's own.
#   change-id.sh <owner/repo> <pr> <head-sha>
# GitHub sends no patch for a binary or very large file, whose blob counts instead. A list cut at GitHub's 3000 files
# cannot vouch for the rest, so the head commit counts too. Exit 1 when the diff cannot be read.
[ $# -eq 3 ] || { echo "usage: change-id.sh <owner/repo> <pr> <head-sha>" >&2; exit 2; }
list=$(gh api --paginate "repos/$1/pulls/$2/files?per_page=100" --jq '.[] | [.filename, .previous_filename, .status,
  (if .patch then [.patch | split("\n")[] | select(startswith("@@") | not)] else .sha end)] | tojson') || exit 1
[ "$(grep -c . <<<"$list")" -lt 3000 ] || list+=$3
sha256sum <<<"$list" | cut -c1-12
