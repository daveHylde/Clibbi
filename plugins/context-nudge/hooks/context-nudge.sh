#!/bin/bash
# UserPromptSubmit + PostToolUse: hand-off is the main flow, compaction (autoCompactWindow 250000 in settings.json)
# the fallback. Past 150k, one soft note: hand off at the next natural break. Past 175k, and again
# every further 25k, a firm nudge — unless the user switched marathon on (marathon.sh).
# Dropping back under 150k (compaction) re-arms the notes.
SOFT=150000 HANDOFF=175000 STEP=25000   # Pibbi's context-nudge-lib.ts; ci/check-pibbi-parity.sh compares them
input=$(cat)
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
event=$(jq -r '.hook_event_name // empty' <<<"$input")
session=$(jq -r '.session_id // "x"' <<<"$input")
# Subagent tool calls fire this hook too (with agent_id); the nudge is for the main thread only.
[ -n "$(jq -r '.agent_id // empty' <<<"$input")" ] && exit 0
[ -f "$transcript" ] || exit 0
latch="${TMPDIR:-/tmp}/claude-context-nudge-$session"     # highest nudge level sent
marathon="${TMPDIR:-/tmp}/claude-marathon-$session"         # exists while marathon is on
tokens=$(tail -n 200 "$transcript" | jq -s -r '
  [.[] | select(.type=="assistant" and .message.usage != null and (.isSidechain | not)) | .message.usage] | last
  | if . == null then 0 else (.input_tokens + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)) end' 2>/dev/null)
tokens=${tokens:-0}
if [ "$tokens" -lt "$SOFT" ] 2>/dev/null; then rm -f "$latch"; exit 0; fi
[ -e "$marathon" ] && exit 0
if [ "$tokens" -lt "$HANDOFF" ]; then level=1; else level=$(( 2 + (tokens - HANDOFF) / STEP )); fi
prev=$(cat "$latch" 2>/dev/null)
[ "$level" -le "${prev:-0}" ] && exit 0
echo "$level" >"$latch"
k=$((tokens / 1000))
safe="wait for running subagents or workflows, run the check for an unverified edit, and write down an investigation in progress"
if [ "$level" -eq 1 ]; then
  msg="Context is at ~${k}k tokens. At the next natural break (ticket done, PR opened, investigation written up), use the auto-handoff skill; do not interrupt a step for it."
elif [ "$level" -eq 2 ]; then
  msg="Context is at ~${k}k tokens, past the $((HANDOFF / 1000))k hand-off line. Finish the step in progress ($safe), then use the auto-handoff skill."
else
  msg="Context is at ~${k}k tokens and you have not handed off yet. Hand off with the auto-handoff skill at the next safe point ($safe); do not start new work here."
fi
jq -n --arg e "$event" --arg m "$msg" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $m}}'
