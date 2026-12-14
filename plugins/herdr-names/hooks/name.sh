#!/bin/bash
# UserPromptSubmit: inside herdr, rename this session's tab and pane to a 1-3 word summary of the work.
# Haiku writes the name in a detached job, so the prompt never waits; the last name per session sits in
# $CLAUDE_PLUGIN_DATA/<session>, so a prompt continuing the same work keeps it.
# HERDR_NAMES_SYNC=1 runs the job in the foreground (tests).
[ -n "${HERDR_PANE_ID:-}" ] && [ -n "${HERDR_TAB_ID:-}" ] || exit 0
command -v herdr >/dev/null && command -v claude >/dev/null || exit 0

input=$(cat)
source=$(jq -r '.source // "user"' <<<"$input")
session=$(jq -r '.session_id // empty' <<<"$input")
prompt=$(jq -r '.prompt // empty' <<<"$input" | head -c 2000)
[ "$source" = user ] && [ -n "$session" ] && [ -n "${prompt//[[:space:]]/}" ] || exit 0

state="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}/herdr-names}/${session//[^A-Za-z0-9_-]/_}"
mkdir -p "$(dirname "$state")"

name_job() {
  local current ask name
  current=$(cat "$state" 2>/dev/null)
  ask="Name what a coding agent is working on, in 1-3 words, Title Case, no punctuation.
Current name: ${current:-none}. If the message below continues that work, reply with the current name.
Reply with the name only.

Message:
$prompt"
  # The child is a headless session: no herdr ids, so its own prompt hook does nothing.
  name=$(env -u HERDR_PANE_ID -u HERDR_TAB_ID timeout 60 claude -p --model haiku --tools "" \
    --no-session-persistence "$ask" </dev/null 2>/dev/null | head -n1 | tr -cd '[:alnum:] -' \
    | awk '{ for (i = 1; i <= NF && i <= 3; i++) printf "%s%s", (i > 1 ? " " : ""), $i }' | cut -c1-30)
  [ -n "$name" ] || return 0
  [ "$name" = "$current" ] && return 0
  printf '%s' "$name" >"$state"
  herdr tab rename "$HERDR_TAB_ID" "$name" >/dev/null
  herdr pane rename "$HERDR_PANE_ID" "$name" >/dev/null
}

if [ "${HERDR_NAMES_SYNC:-}" = 1 ]; then
  name_job
else
  export -f name_job; export state prompt
  setsid -f bash -c name_job </dev/null >/dev/null 2>&1
fi
exit 0
