#!/bin/bash
# capacity.sh: the slots line on tingfinn's board. Prints one line from slots.mts, which holds the rules, e.g.
#   spec slots 1/5 · heavy slots 0/2 · verdict: go
# and exits 0 on go, 1 on hold: the standing orders pause the repo, or no spec slot is free:
#   spec slots 5/5 · heavy slots 2/2 · verdict: hold (no free spec slot)
# Exit 2, saying so, when the slots cannot be read. It goes with tingfinn's card (#154).
slots=$(dirname "$0")/slots.mts
status=$("$slots" status --json) && paused=$("$slots" pause) || { echo "slots cannot be read"; exit 2; }
line=$(jq -r '"spec slots \(.spec.used)/\(.spec.total) · heavy slots " +
  (if .heavy.used == null then "\(.heavy.total) in all" else "\(.heavy.used)/\(.heavy.total)" end)' <<<"$status")
why=$paused
[ -n "$why" ] || { jq -e '.spec.used >= .spec.total' <<<"$status" >/dev/null && why="no free spec slot"; }
if [ -z "$why" ]; then
  echo "$line · verdict: go"
  exit 0
fi
echo "$line · verdict: hold ($why)"
exit 1
