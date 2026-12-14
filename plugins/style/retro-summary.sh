#!/bin/bash
# retro-summary.sh <session id>: the session's friction summary for /style:retro note, from the usage-stats file
# ${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-stats.jsonl. Same format as Pibbi's, minus its Findings block:
#   Friction summary, session <id>
#   Gate verdicts: <verdicts in recorded order, joined " → ">
#   Tool errors: <tool n, most first, ties by name, joined ", ">
#   Failing 3+ times: <tool n× `detail`, per tool + detail failing 3+ times, joined "; ">
#   Compactions: <n>
#   Handoffs: <n>
# An empty list prints "none". No stats file prints the same lines, all empty.
session=${1:?usage: retro-summary.sh <session id>}
file=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/clibbi-stats.jsonl
[ -f "$file" ] || file=/dev/null
jq -Rrn --arg s "$session" '
  def list($sep): if length == 0 then "none" else join($sep) end;
  [inputs | fromjson? | objects | select(.session == $s)] as $l
  | ($l | map(select(.kind == "tool_error"))) as $e
  | "Friction summary, session \($s)",
    "Gate verdicts: \($l | map(select(.kind == "verdict") | .name) | list(" → "))",
    "Tool errors: \($e | group_by(.name) | map({n: .[0].name, c: length}) | sort_by(-.c, .n)
      | map("\(.n) \(.c)") | list(", "))",
    "Failing 3+ times: \($e | map(select((.detail // "") != "")) | group_by([.name, .detail])
      | map(select(length >= 3) | {n: .[0].name, d: .[0].detail, c: length}) | sort_by(-.c, .n, .d)
      | map("\(.n) \(.c)× `\(.d)`") | list("; "))",
    "Compactions: \($l | map(select(.kind == "compaction")) | length)",
    "Handoffs: \($l | map(select(.kind == "handoff")) | length)"' "$file"
