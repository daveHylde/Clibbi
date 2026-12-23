#!/usr/bin/env bash
# Ready gate: decides what happens to a PR its author reports ready, without a model.
#   ready-gate.sh [--yes] <pr>
# Run from the repo's checkout. --yes is the user's override of the merge mode (tingfinn's `e`); it never passes
# needs-human or a PR that is not ready. One stdout line, its first word the outcome, and an exit code:
#   0 queued #N      CI green, no unresolved thread, the mode allows it: `gh pr merge <N> --squash --auto` ran
#   1 not-ready #N   lists the failing, pending or missing CI runs (ci-green.sh) and the unresolved thread count
#   3 decide #N      mailed herr-nilsson-<repo> `decide: merge #N? …`: mode none, or safe-only and a risky path
#   4 verify #N      the PR or one of its issues has needs-human: run the verify round; nothing is queued,
#                    whatever the mode
#   2                bad arguments, or gh, tingfinn, the queue or the mail failed
# The PR's issues are those it closes, that of its branch spec/<n>-… and, in a repo on Track, each key of the repo's
# queue in its branch name or title. Numbers are read with gh; keys with `tingfinn issue` (tingfinn.sh), which also
# names the queue ("" on GitHub) and is asked only when the branch or title has something shaped like a key.
# The merge mode is merge_mode.mode in ~/.claude/herr-nilsson/<owner_repo>.decisions.json; no file or no mode reads
# as none. safe-only's risky paths are built in (risky below); deleted public API is not detected.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mail="$here/../herr-nilsson/mail.sh"
tingfinn="$here/../herr-nilsson/tingfinn.sh"

usage() { echo "usage: ready-gate.sh [--yes] <pr>" >&2; exit 2; }
yes=0 pr=""
while [ $# -gt 0 ]; do
  case $1 in
    --yes) yes=1 ;;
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

repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) && [ -n "$repo" ] || { echo "not a GitHub repo checkout" >&2; exit 2; }
view=$(gh pr view "$pr" --json title,url,headRefName,labels,closingIssuesReferences) || { echo "cannot read #$pr" >&2; exit 2; }

# Ready: CI green (ci-green.sh's rule) and no unresolved review thread.
missing=()
ci=$("$here/ci-green.sh" "$pr" 2>&1)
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
issues=$(jq -r '(.headRefName | capture("^spec/(?<n>[0-9]+)-").n // empty), .closingIssuesReferences[].number' <<<"$view" | sort -u)
keys=""
named=$(jq -r '"\(.headRefName) \(.title)"' <<<"$view" | grep -oiE '\b[a-z]+-[0-9]+\b')
if [ -n "$named" ]; then
  out=$("$tingfinn" issue queue) && queue=$(jq -er '.queue | strings' <<<"$out") ||
    { echo "cannot read the repo's queue, so not whether #$pr names an issue of it" >&2; exit 2; }
  [ -z "$queue" ] || keys=$(grep -ix "$queue-[0-9]*" <<<"$named" | tr '[:lower:]' '[:upper:]' | sort -u)
fi
flagged=$(jq -r 'if any(.labels[]; .name == "needs-human") then "the PR" else empty end' <<<"$view")
for n in $issues; do
  labels=$(gh issue view "$n" --json labels -q '.labels[].name') || { echo "cannot read issue #$n" >&2; exit 2; }
  grep -qx needs-human <<<"$labels" && flagged="${flagged:+$flagged, }issue #$n"
done
for k in $keys; do
  out=$("$tingfinn" issue show "$k") && labels=$(jq -er '.labels | arrays | join("\n")' <<<"$out") ||
    { echo "cannot read issue $k" >&2; exit 2; }
  grep -qx needs-human <<<"$labels" && flagged="${flagged:+$flagged, }issue $k"
done
if [ -n "$flagged" ]; then
  echo "verify #$pr: needs-human on $flagged; run your verify round, nothing was queued"
  exit 4
fi

decisions="$HOME/.claude/herr-nilsson/${repo//\//_}.decisions.json"
mode=$(jq -r '.merge_mode.mode // "none"' "$decisions" 2>/dev/null) || mode=none
ask=""
if [ $yes = 0 ]; then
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

gh pr merge "$pr" --squash --auto >/dev/null || { echo "gh pr merge $pr --squash --auto failed" >&2; exit 2; }
"$here/../../bin/attention" declare other "the merge train lands #$pr" >/dev/null 2>&1 || true
echo "queued #$pr: auto-merge on; the merge train lands it"
