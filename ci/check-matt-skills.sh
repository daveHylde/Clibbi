#!/bin/bash
# Fails unless plugins/matt-skills/skills is byte for byte mattpocock/skills at the commit pinned in
# plugins/matt-skills/THIRD-PARTY.md: the four maintained suites plus LICENSE, 38 skills; to-spec and
# to-tickets are left out (the skills plugin's commands carry them).
set -o pipefail
cd "$(dirname "$0")/.." || exit 1
dir=plugins/matt-skills
commit=$(grep -oE '`[0-9a-f]{40}`' "$dir/THIRD-PARTY.md" | head -1 | tr -d '`')
[ -n "$commit" ] || { echo "No pinned commit in $dir/THIRD-PARTY.md." >&2; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q up && git -C "$tmp/up" fetch -q --depth 1 https://github.com/mattpocock/skills "$commit" \
  || { echo "Cannot fetch upstream $commit." >&2; exit 2; }
mkdir "$tmp/want"
git -C "$tmp/up" archive FETCH_HEAD skills/engineering skills/productivity skills/misc skills/in-progress |
  tar -x -C "$tmp/want" --strip-components=1
excluded='engineering/(to-spec|to-tickets)/'
(cd "$tmp/want" && rm -rf engineering/to-spec engineering/to-tickets)
git -C "$tmp/up" show FETCH_HEAD:LICENSE >"$tmp/want/LICENSE"
diff -r "$tmp/want" "$dir/skills" || { echo "Snapshot differs from upstream $commit (above)." >&2; exit 1; }
# diff -r ignores file modes; compare the tracked modes and blobs too.
suites=(engineering productivity misc in-progress)
{ git -C "$tmp/up" ls-tree -r FETCH_HEAD "${suites[@]/#/skills/}" | sed 's|\tskills/|\t|'
  git -C "$tmp/up" ls-tree FETCH_HEAD LICENSE; } | awk '{print $1, $3, $4}' | grep -Ev " $excluded" | sort >"$tmp/up.ls"
git ls-files -s "$dir/skills" | sed "s|\t$dir/skills/|\t|" | awk '{print $1, $2, $4}' | sort >"$tmp/ours.ls"
diff "$tmp/up.ls" "$tmp/ours.ls" || { echo "Tracked modes or files differ from upstream $commit (above)." >&2; exit 1; }
n=$(find "$dir/skills" -name SKILL.md | wc -l)
[ "$n" -eq 38 ] || { echo "Expected 38 skills, found $n." >&2; exit 1; }
echo "Snapshot matches upstream $commit, $n skills."
