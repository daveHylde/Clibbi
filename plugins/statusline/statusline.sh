#!/bin/bash
# Claude Code statusLine, modelled on Pi's (starship prompt + quota extension):
#   line 1: <vim> <asterisk> model  <brain> effort  <gauge> live-ctx/250k (or /<window>k marathon)  [mode unless auto]   <folder> ~/dir  <git> branch
#   centred: 5-hour rate limit as a bar on line 1, the 7-day one stacked under it on line 2
#     ━━━───  12% <clock> 2h13m   (red from 90% used; max 40 columns each)
#   (on a terminal too narrow for that, the two bars go on lines 2 and 3 instead)
# Context is shown against the 250k autoCompactWindow (the fallback): yellow at 100k, red at 175k = time to
# auto-handoff (context-nudge plugin); /<window>k marathon while its /marathon is on.
input=$(cat)

# Width: Claude Code exports COLUMNS; keep a margin for its own padding.
W=$(( ${COLUMNS:-120} - 4 ))
[ "$W" -lt 20 ] && W=20

R=$'\033[0m'
B=$'\033[1m'
fg() { printf '\033[38;2;%d;%d;%dm' "0x${1:0:2}" "0x${1:2:2}" "0x${1:4:2}"; }
CLAUDE=$(fg D97757)  # Claude starburst / model
DIM=$(fg 6e6e72)     # thinking level, free part of bars
WARN=$(fg E5A50A)    # used part of bars
ALERT=$(fg E0605A)   # used part of bars >= 90%
GREEN=$(fg 8FBF6A)
YELLOW=$(fg E5C07B)
CYAN=$(fg 56B6C2)
BLUE=$(fg 61AFEF)
MAGENTA=$(fg C678DD)

IFS=$'\x1f' read -r model effort size in cc cr pct cwd h5 h5r d7 d7r vim transcript session_id < <(jq -r '[
  .model.display_name // "",
  .effort.level // "",
  .context_window.context_window_size // 0,
  .context_window.current_usage.input_tokens // 0,
  .context_window.current_usage.cache_creation_input_tokens // 0,
  .context_window.current_usage.cache_read_input_tokens // 0,
  .context_window.used_percentage // "",
  .workspace.current_dir // .cwd // "",
  .rate_limits.five_hour.used_percentage // "",
  .rate_limits.five_hour.resets_at // "",
  .rate_limits.seven_day.used_percentage // "",
  .rate_limits.seven_day.resets_at // "",
  .vim.mode // "",
  .transcript_path // "",
  .session_id // ""
] | map(tostring) | join("\u001f")' <<<"$input")

now=$(date +%s)

reset_in() { # epoch -> 3h3m / 4d4h / 12m
  [ -z "$1" ] && return
  local m=$(( ($1 - now + 30) / 60 )); [ "$m" -lt 0 ] && m=0
  if [ "$m" -ge 1440 ]; then printf '%dd%dh' $((m / 1440)) $((m % 1440 / 60))
  elif [ "$m" -ge 60 ]; then printf '%dh%dm' $((m / 60)) $((m % 60))
  else printf '%dm' "$m"; fi
}

rep() { local s; printf -v s '%*s' "$2" ''; printf '%s' "${s// /$1}"; }

bar() { # used% resets_at width -> sets BAR (with colors) and BAR_LEN
  BAR=""; BAR_LEN=0
  [ -z "$1" ] && return
  local pct=${1%.*} reset tail rest heavy fill
  [ "$pct" -gt 100 ] && pct=100; [ "$pct" -lt 0 ] && pct=0
  reset=$(reset_in "$2")
  # Fixed-width tail (" 100% <clock> 23h59m") so both bars share the same track length.
  printf -v tail ' %4s %s %-6s' "${pct}%" "${reset:+}" "$reset"
  [ -z "$reset" ] && tail+=" "  # keep width when the icon is missing
  rest=$(( $3 - ${#tail} ))
  heavy=$(( (rest * pct + 50) / 100 ))
  fill=$WARN; [ "$pct" -ge 90 ] && fill=$ALERT
  BAR="${fill}$(rep ━ "$heavy")${DIM}$(rep ─ $((rest - heavy)))${tail}${R}"
  BAR_LEN=$3
}

# Left: vim mode, model, effort, live context, permission mode.
left=""; left_len=0
add() { left+="$1"; left_len=$(( left_len + $2 )); }
# Vim mode as an icon: pencil in INSERT, eye in VISUAL, dim vim logo in NORMAL (the built-in "-- INSERT --" is hidden by statusLine.hideVimModeIndicator).
case "$vim" in
  INSERT)  add "${B}${GREEN}"$'\U000F03EB '"${R}" 2 ;;   # pencil
  VISUAL*) add "${B}${MAGENTA}"$'\U000F0208 '"${R}" 2 ;; # eye
  NORMAL)  add "${DIM}"$'\ue62b '"${R}" 2 ;;             # dim vim logo
esac
if [ -n "$model" ]; then s=$' '"$model "; add "${B}${CLAUDE}${s}${R}" ${#s}; fi
if [ -n "$effort" ]; then s=$'\U000F09D1 '"$effort "; add "${DIM}${s}${R}" ${#s}; fi
ctx=$(( in + cc + cr ))
if [ "$ctx" -eq 0 ] && [ -n "$pct" ]; then ctx=$(awk -v p="$pct" -v s="$size" 'BEGIN{printf "%.0f", p*s/100}'); fi
ctx_k=$(( (ctx + 500) / 1000 ))
if [ "$ctx_k" -ge 175 ]; then cc_col=$ALERT; elif [ "$ctx_k" -ge 100 ]; then cc_col=$YELLOW; else cc_col=$GREEN; fi
cap=250k; [ -e "${TMPDIR:-/tmp}/claude-marathon-$session_id" ] && cap="$(( size / 1000 ))k marathon"
s=$'\U000F029A '"${ctx_k}k/${cap}"; add "${B}${cc_col}${s}${R}" ${#s}

# PII guard as one shield icon whenever the plugin is installed: green when this session is masked,
# red otherwise (the plugin's sessions.json; no entry yet counts as unmasked).
if jq -e '.plugins["pii-guard@itf"]' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/installed_plugins.json >/dev/null 2>&1; then
  if [ "$(jq -r --arg s "$session_id" '.sessions[$s].masked' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/data/pii-guard-itf/sessions.json 2>/dev/null)" = true ]; then
    s=$'  \U000F0565'; add "${GREEN}${s}${R}" ${#s}
  else
    s=$'  \U000F099D'; add "${ALERT}${s}${R}" ${#s}
  fi
fi

# Right: directory, git branch.
right=""; right_len=0
if [ -n "$cwd" ]; then
  d=${cwd/#$HOME/\~}
  s=$'\U000F024B '"$d"; right+="${B}${s}${R}"; right_len=${#s}
  branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --short -q HEAD 2>/dev/null)
  if [ -n "$branch" ]; then
    dirty=""; [ -n "$(git -C "$cwd" --no-optional-locks status --porcelain -uno 2>/dev/null | head -1)" ] && dirty="*"
    s=$'  \U000F062C '"$branch$dirty"; right+="${B}${CYAN}${s}${R}"; right_len=$(( right_len + ${#s} ))
  fi
fi

# Middle: 5-hour bar centred on line 1, the 7-day bar stacked under it on line 2.
# Each bar takes at most BAR_MAX columns; too narrow a terminal puts both on their own lines below.
BAR_MAX=40
GAP=4  # minimum blank columns between the three parts
per=$(( W - left_len - right_len - 2 * GAP ))
[ "$per" -gt "$BAR_MAX" ] && per=$BAR_MAX
if [ "$per" -ge 22 ]; then
  bar "$h5" "$h5r" "$per"; b5=$BAR
  bar "$d7" "$d7r" "$per"; b7=$BAR
  # Centre the column on the full width, but never closer than GAP to the left or right part.
  start=$(( (W - per) / 2 ))
  [ "$start" -lt $(( left_len + GAP )) ] && start=$(( left_len + GAP ))
  [ $(( start + per )) -gt $(( W - right_len - GAP )) ] && start=$(( W - right_len - GAP - per ))
  top=$b5; [ -z "$top" ] && { top=$b7; b7=""; }
  if [ -z "$top" ]; then
    gap=$(( W - left_len - right_len )); [ "$gap" -lt 2 ] && gap=2
    printf '%s%*s%s\n' "$left" "$gap" '' "$right"
  else
    gap1=$(( start - left_len )); gap2=$(( W - right_len - start - per ))
    [ "$gap2" -lt 1 ] && gap2=1
    printf '%s%*s%s%*s%s\n' "$left" "$gap1" '' "$top" "$gap2" '' "$right"
    # Claude Code trims a line's leading spaces, so a blank braille cell (U+2800) holds the indent.
    [ -n "$b7" ] && [ "$start" -gt 0 ] && printf '\u2800%*s%s\n' "$(( start - 1 ))" '' "$b7"
  fi
else
  gap=$(( W - left_len - right_len )); [ "$gap" -lt 2 ] && gap=2
  printf '%s%*s%s\n' "$left" "$gap" '' "$right"
  bw=$W; [ "$bw" -gt 50 ] && bw=50
  bar "$h5" "$h5r" "$bw"; [ -n "$BAR" ] && printf '%s\n' "$BAR"
  bar "$d7" "$d7r" "$bw"; [ -n "$BAR" ] && printf '%s\n' "$BAR"
fi
