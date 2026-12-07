#!/bin/bash
# /marathon (user-typed only): toggles the hand-off flow off for this session — no context nudges
# (context-nudge.sh) and no auto-compaction at the 250k autoCompactWindow, so context runs
# toward the full window.
#   UserPromptExpansion (matcher marathon): flip the per-session flag and block the expansion, so
#     the command never reaches the model. The model cannot trigger this event.
#   PreCompact (matcher auto): while the flag is set, block proactive auto-compaction below 900k.
#     Blocking a recovery compaction after a context-limit error would fail the request, so from
#     900k (90% of a 1M window) compaction is let through.
input=$(cat)
session=$(jq -r '.session_id // "x"' <<<"$input")
flag="${TMPDIR:-/tmp}/claude-marathon-$session"
case $(jq -r '.hook_event_name // empty' <<<"$input") in
UserPromptExpansion)
  rm -f "${TMPDIR:-/tmp}/claude-context-nudge-$session"   # switching off re-nudges right away
  if [ -e "$flag" ]; then rm -f "$flag"; msg="Marathon off: hand-off notes from 150k, nudges from 175k, compaction at 250k."
  else touch "$flag"; msg="Marathon on: no hand-off nudges, no compaction until ~900k. /marathon again to switch it off."; fi
  jq -n --arg m "$msg" '{decision: "block", reason: $m}' ;;
PreCompact)
  [ -e "$flag" ] || exit 0
  transcript=$(jq -r '.transcript_path // empty' <<<"$input")
  tokens=$(tail -n 200 "$transcript" 2>/dev/null | jq -s -r '
    [.[] | select(.type=="assistant" and .message.usage != null and (.isSidechain | not)) | .message.usage] | last
    | if . == null then 0 else (.input_tokens + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)) end' 2>/dev/null)
  [ "${tokens:-0}" -ge 900000 ] 2>/dev/null && exit 0
  echo "Marathon is on: skipping auto-compaction." >&2
  exit 2 ;;
esac
