#!/bin/bash
# usage-stats: append one line per usage event to ${CLAUDE_CONFIG_DIR:-~/.claude}/clibbi-stats.jsonl:
# {ts, session, kind, name[, count | detail]}. Never content, except tool_error's detail; never network. Kinds:
#   tool (PreToolUse), agent (Agent tool: its subagent_type), skill (Skill tool, or a Read of a SKILL.md),
#   tool_error (PostToolUseFailure; detail: the failing input's command, else its first string field (*** when its key
#   ends in token, password, secret or key, any case), else its JSON, secrets (also in JSON inside a string, and after a
#   flag named that way) and email addresses masked, whitespace collapsed, cut to 100 chars, for /style:retro note's friction summary),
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
  def secret_key: test("(token|password|secret|key)$"; "i");
  # Secret shapes masked with ***, email addresses as <address>, in this order. The command shapes go first: a :
  # mask can take a shell quote as the opening one of a value and eat what they look for. Then, under a :, a list or
  # object (the whole of it, so the masks after it cannot take only a first item or key), then a quoted value, before
  # the bare masks; a bare key needs whitespace before its quote, as in YAML. A block value goes
  # before the bare mask eats its | or >: its first line and every indented line after it. The bare value of a command shape ends at a quote that closes
  # its shell word or JSON string: before , } ] whitespace or the end. It runs through any other quote.
  # A block list or mapping is every line indented past its key, or a - at the key column: after "- key:" that column
  # is past the dash, so the sibling keys and later items stay. A multi-line string nested in the input is masked before
  # tojson, which would hide its line breaks from the block masks; the whole JSON is then masked again.
  # A whole list or object; unbalanced, everything to the end.
  def bracketed: "(?:(?<v>[\\[{](?:\\\\\"(?:\\\\\\\\\\\\.|\\\\\\\\|\\\\[^\"\\\\]|[^\"\\\\])*+\\\\\"|\"(?:\\\\.|[^\"\\\\])*+\"|\u0027(?:\\\\.|[^\u0027\\\\])*+\u0027|\\\\.|[^\\[\\]{}\"\u0027\\\\]|\\g<v>)*+[\\]}])|[\\[{][\\s\\S]*)";
  def mask:
    # Under a key in JSON escaped twice or more, too deep to parse here: everything after it.
    gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)\\\\{2,}[\"\u0027]\\s*:\\s*)(?!\\*\\*\\*)[\\s\\S]+"; "\(.g1)***"; "i")
    | gsub("\\bBearer\\s+(?:[^\\s\"\u0027]|[\"\u0027]+[^\\s\"\u0027,}\\]])+"; "Bearer ***"; "i")
    | gsub("(?<g1>//[^\\s:/@]+):[^\\s@/]+@"; "\(.g1):***@")
    | gsub("\\b(?<g1>ghp_|gho_|ghs_|github_pat_|sk-|xox)[A-Za-z0-9_-]+"; "\(.g1)***")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)(?:\\\\?[\"\u0027]\\])?[ \\t]*=>?[ \\t]*)" + bracketed; "\(.g1)***"; "i")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)(?:\\\\?[\"\u0027]\\])?(?:[ \\t]+=>?[ \\t]*|[ \\t]*=>?[ \\t]+|\\\\?[\"\u0027]\\]=|=>))(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027)"; "\(.g1)***"; "i")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)=)(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027|(?:[^\\s\"\u0027]|[\"\u0027]+[^\\s\"\u0027,}\\]])+)"; "\(.g1)***"; "i")
    | gsub("(?<g1>(?<![A-Za-z0-9_-])(?:--[\\w-]*|-(?:api[-_]?)?)(?:token|password|secret|key))(?<g2>(?:\\s|\\\\\\n)+|=)(?!--)(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027|(?:[^\\s\"\u0027]|[\"\u0027]+[^\\s\"\u0027,}\\]])+)"; "\(.g1)\(.g2)***"; "i")
    | gsub("(?<g1>^|\\s)-p(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027|(?:[^\\s\"\u0027]|[\"\u0027]+[^\\s\"\u0027,}\\]])+)"; "\(.g1)-p***")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)(?:\\\\?[\"\u0027][ \\t]*:\\s*|[ \\t]*:\\s+)(?:[!&]\\S*\\s+){0,2})" + bracketed; "\(.g1)***"; "i")
    | gsub("(?<g1>(?<![^\\n])(?<ind>(?>[ \\t]*))(?>(?:(?<d>-) (?<sp> *))?)[^\\n]*?(?:TOKEN|PASSWORD|SECRET|KEY)(?:\\\\?[\"\u0027])?[ \\t]*:(?:[ \\t]+[!&]\\S*){0,2}(?:[ \\t]+#[^\\n]*)?[ \\t\\r]*\\n(?:(?:[ \\t\\r]*|[ \\t]*#[^\\n]*)\\n)*\\k<ind>(?!\\k<d>(?!\\S)|  \\k<sp>[^ \\t\\r\\n#\\-][^\\n]*?:(?![^ \\t\\r\\n]))(?:[ \\t]++|(?=-(?!\\S))))(?!(?:\"(?:\\\\.|[^\"\\\\\\n])*\"|\u0027[^\u0027\\n]*\u0027)[ \\t]*,?[ \\t\\r]*(?![^\\n])|\\*\\*\\*)\\S[^\\n]*(?:\\n(?:(?:[ \\t\\r]*|[ \\t]*#[^\\n]*)\\n)*\\k<ind>(?!\\k<d>(?!\\S)|  \\k<sp>[^ \\t\\r\\n#\\-][^\\n]*?:(?![^ \\t\\r\\n]))(?:[ \\t]|-(?!\\S))[^\\n]*)*"; "\(.g1)***"; "i")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)(?:\\\\?[\"\u0027][ \\t]*:\\s*|[ \\t]*:\\s+))(?:\\\\\"(?:\\\\\\\\\\\\.|\\\\\\\\|\\\\[^\"\\\\\\n]|[^\"\\\\\\n])*(?:\\\\\")?|\"(?:\\\\[\\s\\S]|[^\"\\\\])*\"|\"[^\\n]*|\u0027(?:\u0027\u0027|\\\\.|[^\u0027\\\\])*\u0027|\u0027[^\\n]*)"; "\(.g1)***"; "i")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)(?:\\\\?[\"\u0027])?[ \\t]*:[ \\t]+(?:[!&]\\S*[ \\t]+){0,2}[|>][+\\-0-9]*(?:[ \\t]+#[^\\n]*)?[ \\t\\r]*\\n\\s*)\\S[^\\n]*(?:\\n[\\r\\n]*[ \\t][^\\n]*)*"; "\(.g1)***"; "i")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)\\\\?[\"\u0027]\\s*:\\s*)(?!\\*\\*\\*(?:(?![^ \\t\\r\\n])|\"[,}\\]]|\\\\[nr]))[^\\s\"\u0027\\\\{}\\[\\],][^\\s,{}\\[\\]]*"; "\(.g1)***"; "i")
    | gsub("(?<g1>(?:TOKEN|PASSWORD|SECRET|KEY)[ \\t]*:[ \\t]+)(?!\\*\\*\\*(?:(?![^ \\t\\r\\n])|\"[,}\\]]|\\\\[nr]))(?:Bearer[ \\t]+)?[^\\s\"\u0027\\\\{}\\[\\]]\\S*"; "\(.g1)***"; "i")
    | gsub("[\\w.+-]{1,64}@(?:[A-Za-z0-9-]+\\.)+[A-Za-z]{2,}"; "<address>");
  # Masks by structure what the text masks cannot see: values under secret keys, the item after a secret flag, and
  # the same inside a string holding JSON, which is rewritten only when that changes it.
  def deep:
    if type == "object" then with_entries(if .key | secret_key then .value = "***" else .value |= deep end)
    elif type == "array" then . as $a | [range(length) as $n
      | if $n > 0 and ($a[$n - 1] | type == "string" and test("^(--[\\w-]*|-(api[-_]?)?)(token|password|secret|key)$"; "i")) then "***"
        else $a[$n] | deep end]
    elif type == "string" then
      . as $text | (try fromjson catch null) as $j
      | if ($j | type | IN("object", "array")) and ($j | deep) != $j then $j | deep | tojson
        elif test("\n") then mask else . end
    else . end;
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
          else (first(objects | to_entries[] | select(.value | type == "string"))
            # The key is dropped from the detail, so the masks could not see it: judge it here.
            | if .key | secret_key then "***" else .value | deep end)
            // ($i | deep | tojson) end) as $d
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
