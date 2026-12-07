#!/bin/bash
# Run by the auto-handoff skill after it writes the handoff doc.
#   handoff-switch.sh here <kickoff>          once this turn ends, /clear this pane (the SessionStart
#                                             pickup injects the doc), then submit <kickoff>
#   handoff-switch.sh tab <label> <kickoff>   open a herdr tab here and start claude <kickoff> in it;
#                                             this session stays open
# Outside herdr it only prints what the user should type.
mode=${1:?usage: handoff-switch.sh here <kickoff> | tab <label> <kickoff>}; shift
[ "$mode" = tab ] && { label=${1:?tab needs a label}; shift; }
kickoff=${1:?missing kickoff prompt}
settle=${HANDOFF_SETTLE:-2}   # seconds for Claude Code to finish the turn end and the /clear

if [ "${HERDR_ENV:-}" != 1 ] || [ -z "${HERDR_PANE_ID:-}" ] || ! command -v herdr >/dev/null; then
  echo "Not inside herdr: end your response telling the user to run /clear, then send: $kickoff"
  exit 0
fi

case $mode in
here)
  pane=$HERDR_PANE_ID
  log="${TMPDIR:-/tmp}/claude-handoff-${pane//[^A-Za-z0-9]/_}.log"
  # `herdr agent prompt "/clear"` stalls on the autocomplete menu; a trailing space closes it.
  setsid -f bash -c '
    pane=$1 kickoff=$2 settle=$3
    sleep "$settle"
    herdr agent wait "$pane" --until idle --until done --timeout 1800000 || exit 1
    herdr pane send-text "$pane" "/clear " || exit 1
    herdr pane send-keys "$pane" enter || exit 1
    sleep "$settle"
    herdr agent prompt "$pane" "$kickoff"
  ' _ "$pane" "$kickoff" "$settle" >"$log" 2>&1 </dev/null
  echo "Handoff queued: once this response ends, this pane runs /clear and then: $kickoff. Write nothing more." ;;
tab)
  cmd="${CLAUDE_CONFIG_DIR:+CLAUDE_CONFIG_DIR=$(printf %q "$CLAUDE_CONFIG_DIR") }command claude $(printf %q "$kickoff")"
  new=$(herdr tab create --cwd "$PWD" --label "$label" --focus | jq -r '.result.root_pane.pane_id // empty')
  [ -n "$new" ] || { echo "herdr tab create gave no pane id" >&2; exit 1; }
  herdr pane run "$new" "$cmd" || exit 1
  echo "Started $kickoff in new herdr tab $label (pane $new); this session stays open." ;;
*) echo "unknown mode: $mode" >&2; exit 2 ;;
esac
