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
prompt=$(jq -r '.prompt // empty' <<<"$input")
prompt=${prompt:0:2000}
[ "$source" = user ] && [ -n "$session" ] && [ -n "${prompt//[[:space:]]/}" ] || exit 0

state="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}/herdr-names}/${session//[^A-Za-z0-9_-]/_}"
mkdir -p "$(dirname "$state")"
find "$(dirname "$state")" -maxdepth 1 -type f -mtime +30 -delete 2>/dev/null
# Only the newest prompt's job may rename: each hook writes its own token, a job whose token was replaced stops.
job="$$.$(date +%s%N)"
printf '%s' "$job" >"$state.job"

# A named herdr agent's tab is labelled on purpose: by an orchestrator (spec-owner's `owner`, `#<t> <slug>`) or by
# the agent itself (herr-nilsson's `herr-nilsson-<repo>`, which may name itself while Haiku is still answering).
# Where this pane sits now: a moved pane keeps its old HERDR_PANE_ID and HERDR_TAB_ID, which herdr still resolves for
# it, so `pane current` gives the live ids (falling back to the env when herdr does not answer).
where() {
  local ids
  ids=$(herdr pane current 2>/dev/null | jq -r '.result.pane | "\(.pane_id) \(.tab_id)"' 2>/dev/null)
  read -r pane tab <<<"$ids"
  [ -n "$pane" ] && [ "$pane" != null ] && [ -n "$tab" ] && [ "$tab" != null ] || { pane=$HERDR_PANE_ID tab=$HERDR_TAB_ID; }
}

named() {
  where
  herdr agent list 2>/dev/null | jq -e --arg p "$pane" \
    '.result.agents[]? | select(.pane_id == $p and (.name // "") != "")' >/dev/null
}

name_job() {
  local current ask name pane tab
  named && return 0
  current=$(cat "$state" 2>/dev/null)
  ask="Name what a coding agent is working on, in 1-3 words, Title Case, no punctuation.
Current name: ${current:-none}. If the message below continues that work, reply with the current name.
Reply with the name only.

Message:
$prompt"
  # The child is a bare headless session: no settings, plugins, hooks, MCP servers or skills, and no herdr ids.
  # A leading dash would read as a herdr flag, so each word loses its leading dashes.
  name=$(env -u HERDR_PANE_ID -u HERDR_TAB_ID timeout 60 claude -p --model haiku --tools "" \
    --no-session-persistence --setting-sources= --strict-mcp-config --disable-slash-commands "$ask" \
    </dev/null 2>/dev/null | head -n1 | sed 's/[^[:alnum:] -]//g' \
    | awk '{ n = 0; for (i = 1; i <= NF && n < 3; i++) { sub(/^-+/, "", $i); if ($i != "") printf "%s%s", (n++ ? " " : ""), $i } }')
  name=${name:0:30}
  [ -n "$name" ] || return 0
  [ "$(cat "$state.job" 2>/dev/null)" = "$job" ] || return 0
  [ "$name" = "$current" ] && return 0
  named && return 0
  printf '%s' "$name" >"$state"
  herdr tab rename "$tab" "$name" >/dev/null
  herdr pane rename "$pane" "$name" >/dev/null
}

if [ "${HERDR_NAMES_SYNC:-}" = 1 ]; then
  name_job
else
  export -f where named name_job; export state prompt job
  setsid -f bash -c name_job </dev/null >/dev/null 2>&1
fi
exit 0
