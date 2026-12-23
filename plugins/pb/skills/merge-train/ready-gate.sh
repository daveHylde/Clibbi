#!/usr/bin/env bash
# Ready gate: decides what happens to a PR its author reports ready, without a model.
#   ready-gate.sh [--yes] [--approved <id>] <pr>
# Run from the repo's checkout. --yes is the user's override of the merge mode and of a hold (tingfinn's `e`); it never
# passes needs-human or a PR that is not ready. --approved is the user's approval in a verify round, <id> the 12-hex
# change id that round's `verify` line gave: it passes needs-human and the merge mode, never a hold, and is kept in the
# merge train's state dir, so later runs need no flag. Once the PR is another change, needs-human is back. A needs-human
# the user put back ends the stored approval. One stdout
# line, its first word the outcome, and an exit code:
#   0 queued #N      CI green, no unresolved thread, the mode allows it: `gh pr merge <N> --squash --auto` ran on the judged head
#   1 not-ready #N   lists the failing, pending or missing CI runs (ci-green.sh) and the unresolved thread count
#   3 decide #N      mailed herr-nilsson-<repo> `decide: merge #N? …`: mode none, or safe-only and a risky path
#   4 verify #N      the PR or one of its issues has needs-human, or the PR is not the approved change: run the
#                    verify round; nothing is queued, whatever the mode
#   5 held #N        a `- hold: <path globs> <reason>` line in herr-nilsson's standing orders covers a file the PR
#                    touches, or the files cannot all be listed; nothing is queued, whatever the mode
#   2                bad arguments, or gh, tingfinn, the queue or the mail failed, or the standing orders cannot be read
# The PR's issues are those it closes, that of its branch spec/<n>-… and, in a repo on Track, each key of the repo's
# queue in its branch name or title. Numbers are read with gh; keys with `tingfinn issue` (tingfinn.sh), which also
# names the queue ("" on GitHub) and is asked only when the branch or title has something shaped like a key.
# The merge mode is merge_mode.mode in ~/.claude/herr-nilsson/<owner_repo>.decisions.json; no file or no mode reads
# as none. safe-only's risky paths are built in (risky below); deleted public API is not detected.
# The standing orders are <owner_repo>.orders.md beside it. A hold's globs are its leading words that look like paths
# (a `/`, `*`, `?` or `.` before a name); `*` crosses `/`, a directory covers what is in it, brackets are literal. A
# hold with no glob, or with one in syntax the gate does not read, holds every PR.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mail="$here/../herr-nilsson/mail.sh"
tingfinn="$here/../herr-nilsson/tingfinn.sh"

usage() { echo "usage: ready-gate.sh [--yes] [--approved <id>] <pr>" >&2; exit 2; }
yes=0 approved="" pr=""
while [ $# -gt 0 ]; do
  case $1 in
    --yes) yes=1 ;;
    --approved) [[ ${2:-} =~ ^[0-9a-f]{12}$ ]] || usage; approved=$2; shift ;;
    [0-9]*) [ -z "$pr" ] || usage; pr=$1 ;;
    *) usage ;;
  esac
  shift
done
[ -n "$pr" ] || usage

# risky PATH: exit 0 when safe-only must ask about a PR touching PATH
risky() {
  case $1 in
    *[Mm]igrat*) ;;                                                                     # migrations
    .github/*|.gitlab-ci.yml|.circleci/*|.buildkite/*|*azure-pipelines*|*Jenkinsfile) ;; # CI config
    *infra/*|*deploy*|*Deploy*|*terraform/*|*.tf|*.tfvars|*.bicep|*k8s/*|*helm/*|*charts/*|*Dockerfile*|*docker-compose*|*compose.yml|*compose.yaml) ;; # infra/deploy
    *package.json|*package-lock.json|*yarn.lock|*pnpm-lock.yaml|*bun.lock|*bun.lockb|*go.mod|*go.sum|*Cargo.toml|*Cargo.lock) ;; # manifests, lockfiles
    *requirements*.txt|*pyproject.toml|*poetry.lock|*uv.lock|*Pipfile*|*Gemfile*|*.csproj|*.fsproj|*packages.lock.json) ;;
    *Directory.Packages.props|*Directory.Build.props|*[Nn]u[Gg]et.config|*pom.xml|*build.gradle*|*composer.json|*composer.lock|*flake.lock) ;;
    *[Aa]uth*|*[Ss]ecret*|*[Cc]redential*|*[Pp]assword*|*.env|*.env.*|*.pem|*.key) ;;    # auth, secrets
    *) return 1 ;;
  esac
}

# covers HOLD FILES: exit 0 when the hold (the text after `- hold:`) covers one of FILES, one path a line
covers() {
  local words word f re res=()
  read -ra words <<<"${1//\`/}"
  for word in "${words[@]}"; do
    word=${word%[,:;]}
    [[ $word == */* || $word == *[*?]* || $word =~ \.[^.] ]] || break
    word=${word#./} word=${word#/} word=${word%/}
    # Braces, a comma list, escapes and quotes would match nothing: hold every PR rather than let one through.
    [[ -n $word && $word != *[{},\;\\\"\']* ]] || return 0
    re=$(sed -e 's/[].[^$+(){}|]/\\&/g' -e 's|\*\*/|\x01|g' -e 's/\*\**/.*/g' -e 's/?/./g' -e 's|\x01|(.*/)?|g' <<<"$word")
    res+=("^$re(/.*)?\$")
  done
  [ ${#res[@]} -gt 0 ] || return 0
  while read -r f; do
    for re in "${res[@]}"; do [[ $f =~ $re ]] && return 0; done
  done <<<"$2"
  return 1
}

repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) && [ -n "$repo" ] || { echo "not a GitHub repo checkout" >&2; exit 2; }
# gh writes a usage hint on stderr when an agent calls `gh pr view`: shown only when the call fails.
errors=$(mktemp) || exit 2
trap 'rm -f "$errors"' EXIT
view=$(gh pr view "$pr" --json title,url,headRefName,headRefOid,labels,closingIssuesReferences 2>"$errors") ||
  { cat "$errors" >&2; echo "cannot read #$pr" >&2; exit 2; }

labelled=$(jq -r 'if any(.labels[]; .name == "needs-human") then 1 else empty end' <<<"$view")
board="$HOME/.claude/herr-nilsson/${repo//\//_}"
decisions=$board.decisions.json

head=$(jq -r .headRefOid <<<"$view")
change_of() { "$here/change-id.sh" "$repo" "$pr" "$head"; }

# An approval outlives this run, a hold, a red check and a pull from the train. The train pulls a labelled PR, so the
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

# needs-human on the PR or one of its issues: the user verifies it first, whatever the mode.
flagged=""
if [ -n "$altered" ]; then
  flagged="needs-human on the PR (it is not the change the user approved)"
elif [ -z "$approved" ]; then
  issues=$(jq -r '(.headRefName | capture("^spec/(?<n>[0-9]+)-").n // empty), .closingIssuesReferences[].number' <<<"$view" | sort -u)
  keys=""
  named=$(jq -r '"\(.headRefName) \(.title)"' <<<"$view" | grep -oiE '\b[a-z]+-[0-9]+\b')
  if [ -n "$named" ]; then
    out=$("$tingfinn" issue queue) && queue=$(jq -er '.queue | strings' <<<"$out") ||
      { echo "cannot read the repo's queue, so not whether #$pr names an issue of it" >&2; exit 2; }
    [ -z "$queue" ] || keys=$(grep -ix "$queue-[0-9]*" <<<"$named" | tr '[:lower:]' '[:upper:]' | sort -u)
  fi
  [ -z "$labelled" ] || flagged="the PR"
  for n in $issues; do
    labels=$(gh issue view "$n" --json labels -q '.labels[].name') || { echo "cannot read issue #$n" >&2; exit 2; }
    grep -qx needs-human <<<"$labels" && flagged="${flagged:+$flagged, }issue #$n"
  done
  for k in $keys; do
    out=$("$tingfinn" issue show "$k") && labels=$(jq -er '.labels | arrays | join("\n")' <<<"$out") ||
      { echo "cannot read issue $k" >&2; exit 2; }
    grep -qx needs-human <<<"$labels" && flagged="${flagged:+$flagged, }issue $k"
  done
  [ -z "$flagged" ] || flagged="needs-human on $flagged"
fi
if [ -n "$flagged" ]; then
  [ -n "$change" ] || change=$(change_of) || { echo "cannot read #$pr's change" >&2; exit 2; }
  echo "verify #$pr: $flagged; run your verify round on change $change, nothing was queued"
  exit 4
fi

# Holds: the user's standing orders, which only --yes lifts.
if [ $yes = 0 ] && [ -e "$board.orders.md" ]; then
  holds=$(sed -nE 's/^[[:space:]]*[-*] *hold:/hold:/p' "$board.orders.md") || { echo "cannot read the standing orders" >&2; exit 2; }
  if [ -n "$holds" ]; then
    # The PR's paths, a renamed file's old one too. A list that fails or is cut at GitHub's 3000 files may hide a
    # held path: every hold then applies.
    unlisted=""
    if ! list=$(gh api --paginate "repos/$repo/pulls/$pr/files?per_page=100" --jq '.[] | [.filename, .previous_filename // empty] | @tsv'); then
      unlisted="cannot list its files" list=""
    elif [ "$(grep -c . <<<"$list")" -ge 3000 ]; then
      unlisted="GitHub lists only its first 3000 files"
    fi
    files=$(tr '\t' '\n' <<<"$list")
    while IFS= read -r hold; do
      if [ -n "$unlisted" ] || covers "${hold#hold:}" "$files"; then
        echo "held #$pr: $hold${unlisted:+ ($unlisted)}; ${approved:+its approval is kept, }nothing was queued"
        exit 5
      fi
    done <<<"$holds"
  fi
fi
mode=$(jq -r '.merge_mode.mode // "none"' "$decisions" 2>/dev/null) || mode=none
ask=""
if [ $yes = 0 ] && [ -z "$approved" ]; then
  case $mode in
    all) ;;
    safe-only)
      files=$(gh pr diff "$pr" --name-only) || { echo "cannot list #$pr's files" >&2; exit 2; }
      hits=$(while read -r f; do [ -n "$f" ] && risky "$f" && echo "$f"; done <<<"$files" | paste -sd ' ')
      [ -z "$hits" ] || ask="safe-only, it touches $hits"
      ;;
    *) ask="mode ${mode}" ;;
  esac
fi

if [ -n "$ask" ]; then
  nilsson=$("$here/../herr-nilsson/name.sh" "$repo")
  title=$(jq -r .title <<<"$view") url=$(jq -r .url <<<"$view")
  "$mail" send "$nilsson" "decide: merge #$pr? $title $url: CI green, 0 unresolved threads; $ask" >/dev/null ||
    { echo "cannot mail $nilsson" >&2; exit 2; }
  echo "decide #$pr: asked $nilsson ($ask); wait for the yes, nothing was queued"
  exit 3
fi

# --match-head-commit: a head that moved since it was judged queues nothing.
gh pr merge "$pr" --squash --auto --match-head-commit "$head" >/dev/null ||
  { echo "gh pr merge $pr --squash --auto failed (head $head judged)" >&2; exit 2; }
# A green PR can merge before the train's next poll: this marker makes the train track it, and so report the merge.
{ mkdir -p "$state" && : >"$state/queued-$pr"; } || echo "cannot tell the merge train about #$pr: its merge may go unreported" >&2
"$here/../../bin/attention" declare other "the merge train lands #$pr" >/dev/null 2>&1 || true
echo "queued #$pr: auto-merge on; the merge train lands it"
