#!/bin/bash
# SessionStart (source clear): inject the newest handoff doc the auto-handoff skill wrote for this
# project in the last hour, then mark it used (.md -> .md.used) so a later /clear skips it.
# The skill writes docs to $CLAUDE_PLUGIN_DATA/handoffs/ with first line "Project: <cwd>".
input=$(cat)
[ "$(jq -r '.source // empty' <<<"$input")" = clear ] || exit 0
cwd=$(jq -r '.cwd // empty' <<<"$input")
dir="${CLAUDE_PLUGIN_DATA:-}/handoffs"
[ -n "$cwd" ] && [ -d "$dir" ] || exit 0
doc=""
while IFS= read -r f; do
  [ "$(head -n 1 "$f")" = "Project: $cwd" ] && { doc=$f; break; }
done < <(find "$dir" -maxdepth 1 -name '*.md' -mmin -60 -printf '%T@ %p\n' | sort -rn | cut -d' ' -f2-)
[ -n "$doc" ] || exit 0
used="$doc.used"
mv "$doc" "$used" || exit 0
msg="The previous session in this project handed off with this document ($used). Continue the work it describes.

$(cat "$used")"
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
