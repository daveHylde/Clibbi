#!/bin/bash
# usage-stats: append one line per usage event to ${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-stats.jsonl:
# {ts, session, kind, name[, count | detail]}. Never content, except tool_error's detail; never network. Kinds:
#   tool (PreToolUse), agent (Agent tool: its subagent_type), skill (Skill tool, or a Read of a SKILL.md),
#   tool_error (PostToolUseFailure; detail: the failing input's command, else its first string field, else its JSON,
#   secrets masked, whitespace collapsed, cut to 100 chars, for /style:retro note's friction summary),
#   command (a /name prompt), compaction (PreCompact: auto|manual), handoff (Write of an auto-handoff doc),
#   subagent_writes (SubagentStop: Edit/Write/NotebookEdit calls in the subagent's transcript, when > 0).
#   done-gate appends verdict, task_done and findings ({repo, findings: [{reviewer, text}]}, no name) itself, once
#   this file exists (SessionStart creates it).
# Best effort: prints nothing and always exits 0, so it never blocks or fails anything.
file=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/clibbi-stats.jsonl
command -v jq >/dev/null || exit 0
input=$(cat)
event=$(jq -r '.hook_event_name // empty' <<<"$input" 2>/dev/null)
if [ "$event" = SessionStart ]; then
  mkdir -p "${file%/*}" 2>/dev/null && touch "$file" 2>/dev/null
  exit 0
fi
count=
if [ "$event" = SubagentStop ]; then
  tr=$(jq -r '.agent_transcript_path // empty' <<<"$input")
  count=$(jq -Rn '[inputs | fromjson? | .message.content? | arrays | .[]
    | select(.type == "tool_use" and (.name | IN("Edit", "Write", "MultiEdit", "NotebookEdit")))] | length' "$tr" 2>/dev/null)
  [ "${count:-0}" -gt 0 ] 2>/dev/null || exit 0
fi
jq -c --arg count "$count" '
  def name_of($p): $p | strings | select(length > 0);
  # Secret shapes masked with ***, in this order; the list is identical in Pibbi.
  def mask:
    gsub("\\bBearer\\s+\\S+"; "Bearer ***"; "i")
    | gsub("(?<u>//[^\\s:/@]+):[^\\s@/]+@"; "\(.u):***@")
    | gsub("\\b(?<p>ghp_|gho_|ghs_|github_pat_|sk-|xox)[A-Za-z0-9_-]+"; "\(.p)***")
    | gsub("(?<k>[A-Za-z0-9_-]*(?:TOKEN|PASSWORD|SECRET|KEY)=)(\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\S+)"; "\(.k)***"; "i")
    | gsub("(?<f>--password)(?<s>\\s+|=)(\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\S+)"; "\(.f)\(.s)***"; "i")
    | gsub("(?<b>^|\\s)-p(\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\S+)"; "\(.b)-p***");
  .session_id as $s | (now | todate) as $ts
  | if .hook_event_name == "PreToolUse" then
      {kind: "tool", name: .tool_name},
      (if .tool_name == "Skill" then {kind: "skill", name: .tool_input.skill}
       elif .tool_name == "Agent" or .tool_name == "Task" then {kind: "agent", name: (.tool_input.subagent_type // "general-purpose")}
       elif .tool_name == "Read" and (.tool_input.file_path // "" | test("(^|/)SKILL\\.md$"))
       then {kind: "skill", name: (.tool_input.file_path | split("/") | .[-2])} else empty end)
    elif .hook_event_name == "PostToolUseFailure" then
      (.tool_input // {}) as $i
      | ($i | if (.command? // null | type) == "string" then .command
          else ((objects | [.[] | strings] | first) // tojson) end) as $d
      | {kind: "tool_error", name: .tool_name, detail: ($d | mask | gsub("\\s+"; " ") | .[:100])}
    elif .hook_event_name == "PostToolUse" then
      if .tool_name == "Write" and (.tool_input.file_path // "" | test("context-nudge[^/]*/handoffs/[^/]+\\.md$"))
      then {kind: "handoff", name: "auto-handoff"} else empty end
    elif .hook_event_name == "UserPromptSubmit" then
      (.prompt // "" | capture("^/(?<n>[^\\s/]+)(\\s|$)")?.n) as $n | if $n then {kind: "command", name: $n} else empty end
    elif .hook_event_name == "PreCompact" then {kind: "compaction", name: (.trigger // "session")}
    elif .hook_event_name == "SubagentStop" then {kind: "subagent_writes", name: (.agent_type // "unknown"), count: ($count | tonumber)}
    else empty end
  | select(name_of(.name)) | {ts: $ts, session: ($s // "")} + .' <<<"$input" >>"$file" 2>/dev/null
exit 0
