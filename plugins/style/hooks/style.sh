#!/bin/bash
# SessionStart: inject the working rules in rules.json as additional context. A rule is left out
# when any of its markers already appears in the user's own instructions: the user CLAUDE.md and
# rules/*.md, every CLAUDE.md / CLAUDE.local.md / .claude/CLAUDE.md / .claude/rules/*.md / AGENTS.md
# from cwd up to /, and the files those @import. Matching ignores case, backticks and runs of whitespace.
# An opt-in rule ("optIn": ENV_VAR) ships only when that variable is 1, e.g. from settings.json "env".
# Under pi (AI_AGENT=pi, which the claude-bridge passes to Claude Code and its hooks) it prints nothing:
# Pibbi's core-rules already put the same rules in pi's system prompt.
[ "${AI_AGENT-}" = pi ] && exit 0
input=$(cat)
event=$(jq -r '.hook_event_name // "SessionStart"' <<<"$input")
cwd=$(jq -r '.cwd // empty' <<<"$input"); cwd=$(realpath -m "${cwd:-$PWD}")

declare -A seen
own=""
# read_file PATH DEPTH: append PATH and its @imports (up to 5 hops, as Claude Code does) to $own.
read_file() {
  local f=$1 depth=$2 dir ref
  [ -f "$f" ] || return
  f=$(realpath "$f"); [ -n "${seen[$f]}" ] && return; seen[$f]=1
  own+=$'\n'$(cat "$f")
  [ "$depth" -ge 5 ] && return
  dir=$(dirname "$f")
  while read -r ref; do
    ref=${ref#@}
    case $ref in "~/"*) ref="$HOME/${ref#\~/}" ;; /*) ;; *) ref="$dir/$ref" ;; esac
    read_file "$ref" $((depth + 1))
  done < <(grep -oE '(^|[[:space:]])@[~./A-Za-z0-9_-][^[:space:]`]*' "$f" | sed 's/^[[:space:]]*//')
}

conf=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
for f in "$conf/CLAUDE.md" "$conf"/rules/*.md; do read_file "$f" 0; done
d=$cwd
while :; do
  for f in "$d/CLAUDE.md" "$d/CLAUDE.local.md" "$d/.claude/CLAUDE.md" "$d"/.claude/rules/*.md "$d/AGENTS.md"; do
    read_file "$f" 0
  done
  [ "$d" = / ] && break
  d=$(dirname "$d")
done

# --rawfile, not --arg: a big CLAUDE.md would overflow the 128 KiB argv limit.
ctx=$(jq -r --rawfile own <(printf '%s' "$own") '
  def norm: ascii_downcase | gsub("`"; "") | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ");
  ($own | norm) as $o
  | [.[] | select(.optIn == null or $ENV[.optIn] == "1")
    | select(any(.markers[]; norm as $m | $o | contains($m)) | not)
    | "## \(.title)\n\n\(.body | join("\n"))"]
  | if length == 0 then empty
    else "# Working rules (Clibbi style plugin)\n\n" + join("\n\n") end' "$CLAUDE_PLUGIN_ROOT/rules.json")
[ -n "$ctx" ] || exit 0
jq -n --arg e "$event" --arg m "$ctx" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $m}}'
