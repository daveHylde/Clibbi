#!/bin/bash
# /usage-stats:stats [days]: usage over the last days (default 60), by kind, from the stats file, plus the
# installed skills, commands and agents that went unused in that window.
cfg=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
file=$cfg/clibbi-stats.jsonl
days=${1:-60}
[[ $days =~ ^[0-9]{1,5}$ ]] || { echo "Usage: /usage-stats:stats [days] — usage by kind over the last days (default 60): tools, skills, commands, agents, tool errors, compactions, handoffs, subagent writes, gate verdicts, task_done outcomes, and installed skills, commands and agents unused in that window"; exit 0; }
[ -s "$file" ] || { echo "No usage recorded yet ($file)."; exit 0; }
command -v jq >/dev/null || { echo "/usage-stats:stats needs jq."; exit 1; }

# scan DIR PREFIX: "kind<TAB>name" for each skill, command and agent under DIR.
scan() {
  local f n
  for f in "$1"/skills/*/SKILL.md; do [ -f "$f" ] && f=${f%/SKILL.md} && printf 'skill\t%s%s\n' "$2" "${f##*/}"; done
  for f in "$1"/commands/*.md; do [ -f "$f" ] && f=${f##*/} && printf 'command\t%s%s\n' "$2" "${f%.md}"; done
  for f in "$1"/agents/*.md; do # the frontmatter name is the subagent_type; the file name may differ in case
    [ -f "$f" ] || continue
    n=$(sed -n '2,/^---/{s/^name:[[:space:]]*//p;}' "$f" | head -1 | tr -d '"'"'"'\r')
    n=${n:-${f##*/}} && printf 'agent\t%s%s\n' "$2" "${n%.md}"
  done
}
# The inventory: installed plugins (prefixed plugin:) not set false in enabledPlugins, then the user's and this
# project's own .claude folders.
inventory() {
  local disabled key path
  disabled=$(cat "$cfg/settings.json" .claude/settings.json .claude/settings.local.json 2>/dev/null \
    | jq -r '.enabledPlugins? // {} | to_entries[] | select(.value == false) | .key' 2>/dev/null)
  while IFS=$'\t' read -r key path; do
    grep -qxF "$key" <<<"$disabled" || scan "$path" "${key%@*}:"
  done < <(jq -r '.plugins? // {} | to_entries[] | [.key, (.value | arrays | last | .installPath? | strings)] | @tsv' \
    "$cfg/plugins/installed_plugins.json" 2>/dev/null)
  scan "$cfg" ""
  [ "$PWD" -ef "$cfg/.." ] || scan .claude ""
}
jq -Rnr --argjson days "$days" --arg inv "$(inventory)" '
  # Names with their counts (a subagent_writes line counts its writes), most first, ties by name; top 10.
  def ranked: group_by(.name) | map({name: .[0].name, n: (map(.count // 1) | add)}) | sort_by(-.n, .name)
    | .[:10] | map("\(.name) \(.n)") | join(", ") | if . == "" then "none" else . end;
  def tally($k): map(select(.kind == $k)) | ranked;
  def bare: split(":") | last;
  # An event names an item when the names are equal, or when either is unprefixed and the bare names are equal.
  def names($e; $i): $e == $i or ((($e | contains(":")) and ($i | contains(":"))) | not) and ($e | bare) == ($i | bare);
  (now - $days * 86400 | todate) as $since
  | [inputs | (try fromjson catch null) | objects | select((.ts | type) == "string"
    and ((.name | type) == "string" or .kind == "findings"))] as $all # findings events (for /retro) count as events only
  | ($all | map(select(.ts >= $since))) as $l
  # Installed items with no use in the window, each with its last use ever (date) or "never".
  # A subagent_writes line also shows its agent was used.
  | ($all | map(select(.kind | IN("skill", "command", "agent", "subagent_writes"))
      | if .kind == "subagent_writes" then .kind = "agent" else . end)) as $uses
  | ($inv | split("\n") | map(select(length > 0) | split("\t") | {kind: .[0], name: .[1]}) | unique) as $items
  | ($items | map(. as $i | {kind, name, last: ([$uses[] | select((.kind == "agent") == ($i.kind == "agent")
      and names(.name; $i.name)) | .ts] | max)} | select((.last // "") < $since))) as $unused
  # Gate verdicts and task_done per session, the outcome proxy: latest session first.
  | ($l | map(select(.kind == "verdict" or .kind == "task_done")) | group_by(.session)
      | sort_by(map(.ts) | max) | reverse
      | map("  \(.[0].session): verdicts \(tally("verdict")); task_done \(tally("task_done"))")) as $outcomes
  | ($l | map(select(.kind == "subagent_writes" and .name == "general-purpose")) | group_by(.session)
      | map({s: .[0].session, n: (map(.count // 0) | add)}) | map(select(.n > 3)) | sort_by(-.n)
      | map("\(.s) (\(.n))") | join(", ") | if . == "" then "none" else . end) as $writers
  | "Usage stats, last \($days) days (\($l | length) events):",
    ("tool", "tool_error", "skill", "command", "agent", "compaction", "handoff", "subagent_writes", "verdict", "task_done"
      | . as $k | "\($k): \($l | tally($k))"),
    "Outcomes per session:\(if $outcomes == [] then " none" else "" end)",
    $outcomes[],
    "Sessions where general-purpose subagents made more than 3 writes: \($writers)",
    "Unused in the last \($days) days (installed, with last use):\(if $items == [] then " no skills, commands or agents found" else "" end)",
    (if $items == [] then empty else "skill", "command", "agent" end | . as $k
      | $unused | map(select(.kind == $k) | "\(.name) (\(.last // "never" | .[:10]))") | join(", ")
      | "  \($k): \(if . == "" then "none" else . end)")
' "$file"
