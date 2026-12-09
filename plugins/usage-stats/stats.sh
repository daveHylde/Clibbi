#!/bin/bash
# /usage-stats:stats [days]: usage over the last days (default 60), by kind, from the stats file alone.
file=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/clibbi-stats.jsonl
days=${1:-60}
[[ $days =~ ^[0-9]{1,5}$ ]] || { echo "Usage: /usage-stats:stats [days] — usage by kind over the last days (default 60): tools, skills, commands, tool errors, compactions, handoffs, subagent writes, gate verdicts, task_done outcomes"; exit 0; }
[ -s "$file" ] || { echo "No usage recorded yet ($file)."; exit 0; }
command -v jq >/dev/null || { echo "/usage-stats:stats needs jq."; exit 1; }
jq -Rnr --argjson days "$days" '
  # Names with their counts (a subagent_writes line counts its writes), most first, ties by name; top 10.
  def ranked: group_by(.name) | map({name: .[0].name, n: (map(.count // 1) | add)}) | sort_by(-.n, .name)
    | .[:10] | map("\(.name) \(.n)") | join(", ") | if . == "" then "none" else . end;
  def tally($k): map(select(.kind == $k)) | ranked;
  (now - $days * 86400 | todate) as $since
  | [inputs | (try fromjson catch null) | objects | select((.ts | type) == "string" and .ts >= $since
    and ((.name | type) == "string" or .kind == "findings"))] as $l # findings events (for /retro) count as events only
  # Gate verdicts and task_done per session, the outcome proxy: latest session first.
  | ($l | map(select(.kind == "verdict" or .kind == "task_done")) | group_by(.session)
      | sort_by(map(.ts) | max) | reverse
      | map("  \(.[0].session): verdicts \(tally("verdict")); task_done \(tally("task_done"))")) as $outcomes
  | ($l | map(select(.kind == "subagent_writes" and .name == "general-purpose")) | group_by(.session)
      | map({s: .[0].session, n: (map(.count // 0) | add)}) | map(select(.n > 3)) | sort_by(-.n)
      | map("\(.s) (\(.n))") | join(", ") | if . == "" then "none" else . end) as $writers
  | "Usage stats, last \($days) days (\($l | length) events):",
    ("tool", "tool_error", "skill", "command", "compaction", "handoff", "subagent_writes", "verdict", "task_done"
      | . as $k | "\($k): \($l | tally($k))"),
    "Outcomes per session:\(if $outcomes == [] then " none" else "" end)",
    $outcomes[],
    "Sessions where general-purpose subagents made more than 3 writes: \($writers)"
' "$file"
