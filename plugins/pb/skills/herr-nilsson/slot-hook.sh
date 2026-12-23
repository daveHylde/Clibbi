#!/bin/bash
# slot-hook.sh: the plugin's hooks on the slot command (slots.mts). It reports when a session and its subagents start and
# stop working, and on PreToolUse holds a call that starts a subagent while the session's spec has no spec slot.
# A failing or slow slot command never stops the session: it works on, and is told so once.
#
# A wait ends before the hook's own timeout (hooks.json), with the call refused: a hook that is cut off lets it through.
# Run in exec form, so that $PPID is Claude Code. Test seams: SLOTS_OWNER_PID, SLOTS_CMD, SLOTS_WAIT_S, SLOTS_POLL_S.
set -uo pipefail

slots=${SLOTS_CMD:-$(dirname "$0")/slots.mts}
pid=${SLOTS_OWNER_PID:-$PPID}
input=$(cat)
event=$(jq -r '.hook_event_name // empty' <<<"$input" 2>/dev/null)
session=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null | tr -cd 'A-Za-z0-9_-')

works_on() { # works_on WHY: say once per session that it goes on without the slot command
  local flag="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}}/slot-warned-$session"
  [ ! -e "$flag" ] || exit 0
  mkdir -p "${flag%/*}" && : >"$flag"
  jq -nc --arg why "$1" '{systemMessage: "The slot command failed, so this session works on without it: \($why)"}'
  exit 0
}

if [ "$event" != PreToolUse ]; then
  why=$(timeout 5 "$slots" report --pid "$pid" <<<"$input" 2>&1) || works_on "${why:-no answer in 5 seconds}"
  exit 0
fi

waited=
while :; do
  why=$(timeout 10 "$slots" gate --pid "$pid" <<<"$input" 2>&1)
  case $? in
    0)
      [ -z "$waited" ] || jq -nc --arg why "$waited" --arg s "$SECONDS" '{systemMessage: "Waited \($s) s for a spec slot: \($why)"}'
      break
      ;;
    3)
      waited=${why#slots: }
      if [ "$SECONDS" -ge "${SLOTS_WAIT_S:-540}" ]; then
        jq -nc --arg why "$waited" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny",
          permissionDecisionReason: "\($why). Nothing is wrong and the place in line is kept: make the same call again to go on waiting."}}'
        exit 0
      fi
      sleep "${SLOTS_POLL_S:-5}"
      ;;
    *) works_on "${why:-no answer in 10 seconds}" ;;
  esac
done
exit 0
