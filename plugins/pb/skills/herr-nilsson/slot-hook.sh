#!/bin/bash
# slot-hook.sh: the plugin's hooks on the slot command (slots.mts). It reports when a session and its subagents start and
# stop working, and holds an agent while it has no agent slot, or its spec no spec slot: at a prompt, at a subagent's
# start, before a tool call and between a batch of calls and the model's next request.
# A failing or slow slot command never stops the session: it works on, and is told so once.
#
# In herdr the wait is shown on the pane as it goes (statusMessage in hooks.json cannot change).
# A wait ends before the hook's own timeout (hooks.json). A tool call is then refused, as a hook that is cut off lets it
# through; a prompt is never refused, which would lose it: its turn goes on and waits at its first tool call.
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

report() { # report INPUT
  local why
  why=$(timeout 5 "$slots" report --pid "$pid" <<<"$1" 2>&1) || works_on "${why:-no answer in 5 seconds}"
}

holds_one() { # the agent that runs this hook is recorded as working: without starting node, which every tool call would
  local stat start
  stat=$(cat "/proc/$pid/stat" 2>/dev/null) || return 1
  start=$(cut -d' ' -f20 <<<"${stat##*) }")
  jq -e --argjson pid "$pid" --arg start "$start" --arg id "$(jq -r '.agent_id // "main"' <<<"$input")" \
    'any(.[]; .pid == $pid and .start == $start and .id == $id)' \
    "${XDG_STATE_HOME:-$HOME/.local/state}/slots/slots.json" >/dev/null 2>&1
}

case $event in
  UserPromptSubmit | SubagentStart) ;;
  PostToolBatch) holds_one && exit 0 ;;
  PreToolUse)
    case $(jq -r '.tool_name // empty' <<<"$input") in
      Agent | Task | Workflow | SendMessage | TaskOutput) ;;
      *) holds_one && exit 0 ;;
    esac
    ;;
  *)
    report "$input"
    exit 0
    ;;
esac

# While it waits, herdr shows why, and how many are ahead, on this pane. It clears itself if this hook is killed.
shown=
pane() { # pane FLAG...: herdr takes the pane id only before the flags
  timeout 2 herdr pane report-metadata "$HERDR_PANE_ID" --source pb-slot "$@" >/dev/null 2>&1
}
show() { # show WHY
  [ -n "${HERDR_PANE_ID:-}" ] || return 0
  shown=1
  local ttl
  ttl=$(awk -v poll="${SLOTS_POLL_S:-5}" 'BEGIN { printf "%d", (poll + 10) * 1000 }')
  pane --state-label "working=$1" --state-label "idle=$1" --state-label "done=$1" --ttl-ms "$ttl"
}
trap '[ -z "$shown" ] || pane --clear-state-labels' EXIT

# Stopped while it waits, as by Esc: no place in line stays behind.
trap 'report "$(jq -c ".hook_event_name = \"GaveUp\"" <<<"$input")"; exit 0' HUP INT TERM

waited=
while :; do
  why=$(timeout 10 "$slots" gate --pid "$pid" <<<"$input" 2>&1)
  case $? in
    0)
      [ -z "$waited" ] || jq -nc --arg why "$waited" --arg s "$SECONDS" '{systemMessage: "Waited \($s) s for a slot: \($why)"}'
      break
      ;;
    3)
      waited=${why#slots: }
      if [ "$SECONDS" -ge "${SLOTS_WAIT_S:-540}" ]; then
        if [ "$event" = PreToolUse ]; then
          jq -nc --arg why "$waited" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny",
            permissionDecisionReason: "\($why). Nothing is wrong and the place in line is kept: make the same call again to go on waiting."}}'
        else
          jq -nc --arg why "$waited" '{systemMessage: "Still \($why): the turn waits at its next tool call."}'
        fi
        exit 0
      fi
      show "$waited"
      sleep "${SLOTS_POLL_S:-5}" &
      wait $!
      ;;
    *) works_on "${why:-no answer in 10 seconds}" ;;
  esac
done
exit 0
