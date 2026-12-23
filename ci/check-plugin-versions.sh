#!/bin/bash
# Usage: check-plugin-versions.sh [base ref, default origin/main]
# Fails when a plugin changed since the merge base with the base ref does not carry a plugin.json
# version higher than the base ref's tip, or its CHANGELOG.md does not top out at that version.
# Two branches that bump to the same version merge cleanly, so git alone never says so.
cd "$(dirname "$0")/.." || exit 2
base=${1:-origin/main}
die() { echo "$*" >&2; exit 2; }
git rev-parse -q --verify "$base^{commit}" >/dev/null || die "Cannot read base ref $base: fetch it first."
since=$(git merge-base "$base" HEAD) || die "No merge base with $base: fetch the full history."
# Without rename detection a moved file counts for both plugins.
changed=$(git -c core.quotePath=false diff --no-renames --name-only "$since" HEAD -- plugins) || die "git diff failed."

# version REF PLUGIN
version() { git show "$1:plugins/$2/.claude-plugin/plugin.json" | jq -r '.version // empty'; }
failed=0
fail() { echo "$*" >&2; failed=1; }

for name in $(awk -F/ 'NF > 2 {print $2}' <<<"$changed" | sort -u); do
  git cat-file -e "HEAD:plugins/$name" 2>/dev/null || continue # deleted
  json=plugins/$name/.claude-plugin/plugin.json log=plugins/$name/CHANGELOG.md
  old=none
  if git cat-file -e "$base:$json" 2>/dev/null; then
    old=$(version "$base" "$name") && [ -n "$old" ] || die "Cannot read the version of $name on $base."
  fi
  new=$(version HEAD "$name" 2>/dev/null)
  if [[ ! $new =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    fail "$name: version '$new' (on $base: $old) is not x.y.z: fix it in $json."
    continue
  fi
  if [ "$old" != none ] && [ "$(printf '%s\n%s\n' "$new" "$old" | sort -V | tail -n1)" = "$old" ]; then
    fail "$name: version $new is not higher than $old on $base: raise it in $json and put its $log section on top."
  fi
  top=$(git show "HEAD:$log" 2>/dev/null | sed -nE 's/^## ([^ ]+) - [0-9]{4}-[0-9]{2}-[0-9]{2}.*/\1/p' | head -n1)
  [ "$top" = "$new" ] ||
    fail "$name: the top section of $log is ${top:-missing}, plugin.json says $new (on $base: $old): add or move the '## $new - <date>' section to the top."
done
[ "$failed" -eq 0 ] && echo "Plugin versions are ahead of $base."
exit "$failed"
