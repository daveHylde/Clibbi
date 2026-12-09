#!/usr/bin/env bash
# Done gate.
#   done-gate.sh session (SessionStart): tells the model to end a finished coding task with a `TASK DONE` line.
#   done-gate.sh start   (UserPromptSubmit): snapshot the repo's working tree once per task (the base).
#   done-gate.sh stop    (Stop): on a `TASK DONE` final line, or while a round or failure is pending, check the
#     task's code diff (base snapshot vs now; docs and lockfiles alone skip the gate):
#     1. The repo's fixed `command` (.claude/done-gate.json, read from the base) runs and is judged by exit code.
#        A failure goes back to the model; a second failure in a row ends the task NOT VERIFIED.
#     2. A review round: a Stop hook cannot spawn subagents, so the gate blocks Stop and asks the model to run the
#        reviewers (light: combined-reviewer, after the repo's `quickTest` on the changed files; full: prove-it-works,
#        standards-reviewer, spec-reviewer). At the next Stop it judges their final lines in the transcript.
#     Verdicts: passed (task ends), problems found (back to the model, or "over to you" at the round cap),
#     not verified (a report missing, unavailable or past the round's time cap). Reviewer findings may be dismissed
#     by ending with TASK DONE unchanged; a prove-it-works failure cannot: closing with one ends NOT VERIFIED.
# .claude/done-gate.json (else legacy .claude/verify-gate.json): {"mode": "light|full|off", "command": "...", "quickTest": "..."}, all optional; mode light.
set -u
mode=${1:?session|start|stop}
config_path=.claude/done-gate.json legacy_config_path=.claude/verify-gate.json # legacy: read only when the new one is absent
state_dir=${CLAUDE_PLUGIN_DATA:-${XDG_STATE_HOME:-$HOME/.local/state}/clibbi-done-gate}/gate
# Limits: rounds before handing over, per-round time cap (s); quickTest and command caps (s).
declare -A ROUNDS=([light]=1 [full]=2) TIMEOUT=([light]=300 [full]=600)
QUICK_TIMEOUT=180 COMMAND_TIMEOUT=900 COMMAND_TRIES=2

if [ "$mode" = session ]; then
  jq -nc '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: "Done gate: when a coding task that changed files is completely finished (every requested change made, nothing left to ask the user), end your final message with a line `TASK DONE`. The gate then reviews the diff; follow its instructions. Do not write it for read-only answers, partial progress, or when stopping to ask a question. After fixing done-gate findings, end with `TASK DONE` again."}}'
  exit 0
fi

input=$(cat)
session=$(jq -r '.session_id // empty' <<<"$input")
cwd=$(jq -r '.cwd // empty' <<<"$input")
[ -n "$session" ] && [ -n "$cwd" ] || exit 0
root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || exit 0
# Plugin installs and updates live under the config dir's plugins folder: never snapshotted or gated.
plugins_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins
plugins_dir=$(cd "$plugins_dir" 2>/dev/null && pwd -P || printf %s "$plugins_dir")
case "$root/" in "$plugins_dir"/*) exit 0 ;; esac
mkdir -p "$state_dir"
key=$state_dir/$session-$(printf %s "$root" | md5sum | cut -c1-12).json

# Tree id of the working tree (tracked + untracked, minus ignored) via a throwaway index.
snapshot() {
  local tmp real rc
  tmp=$(mktemp) || return 1
  real=$(git -C "$root" rev-parse --path-format=absolute --git-path index)
  cp -p "$real" "$tmp" 2>/dev/null || rm -f "$tmp"
  GIT_INDEX_FILE=$tmp git -C "$root" add -A >/dev/null 2>&1 && GIT_INDEX_FILE=$tmp git -C "$root" write-tree
  rc=$?
  rm -f "$tmp"
  return $rc
}

st=$(cat "$key" 2>/dev/null) || st='{}'
get() { jq -r "$1 // empty" <<<"$st"; }
put() { st=$(jq -c "$@" <<<"$st") && printf '%s\n' "$st" >"$key"; }
# The task ends: a later Stop in this turn diffs against now; the next prompt takes a fresh snapshot.
end_task() {
  if [ -n "${now-}" ]; then st=$(jq -nc --arg b "$now" '{base: $b, ended: true}') && printf '%s\n' "$st" >"$key"
  else rm -f "$key"; fi
  exit 0
}
block() { jq -nc --arg r "$1" '{decision: "block", reason: $r}'; exit 0; }
# Usage events for the usage-stats plugin, only once its stats file exists; best effort.
stats=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/clibbi-stats.jsonl
usage() {
  [ -f "$stats" ] && jq -nc --arg s "$session" --arg k "$1" --arg n "$2" \
    '{ts: (now | todate), session: $s, kind: $k, name: $n}' >>"$stats" 2>/dev/null
  return 0
}
conclude() { usage verdict "$1"; usage task_done "$1"; } # passed | problems found | not verified
tell() { jq -nc --arg m "$1" '{systemMessage: $m}'; }

if [ "$mode" = start ]; then
  [ -n "$(get .base)" ] && [ -z "$(get .ended)" ] && exit 0
  base=$(snapshot) && put --arg b "$base" '{base: $b}'
  exit 0
fi

# Claude's final message: the Stop input field when present, else the transcript's last assistant text.
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
last_message() {
  local msg
  msg=$(jq -r '.last_assistant_message // empty' <<<"$input")
  if [ -z "$msg" ] && [ -f "$transcript" ]; then
    msg=$(tac "$transcript" | jq -rn 'first(inputs | select(.type == "assistant") | [.message.content[]? | select(.type == "text") | .text] | join("\n") | select(length > 0))' 2>/dev/null)
  fi
  printf '%s' "$msg"
}

pending=$(get .pending.tree)
if [ -z "$pending" ] && [ -z "$(get .vfail)" ] && [ "$(get .tries)" = "" ]; then
  last_message | grep -v '^[[:space:]]*$' | tail -n1 | grep -Eq '^[^[:alnum:]]*TASK DONE[^[:alnum:]]*$' || exit 0
fi

# Shown to the user only; the model cannot talk its way past it.
not_verified_close() { # REASON [VERDICT]
  conclude "${2:-not verified}"; tell "done-gate: task closed NOT VERIFIED in $root — $1 Check it yourself."; end_task
}

[ -n "$(get .ended)" ] && put 'del(.ended)' # a new round in the same turn reopens the task
base=$(get .base)
if [ -z "$base" ]; then # repo not snapshotted at prompt time (cd, new worktree): base is HEAD
  base=$(git -C "$root" rev-parse -q --verify 'HEAD^{tree}') || exit 0
  put --arg b "$base" '.base = $b'
fi
if ! config=$(git -C "$root" show "$base:$config_path" 2>/dev/null); then
  config=$(git -C "$root" show "$base:$legacy_config_path" 2>/dev/null) && config_path=$legacy_config_path || config='{}'
fi
if ! jq -e 'type == "object" and ((.command // "x") | type == "string" and length > 0)
  and ((.quickTest // "x") | type == "string")' >/dev/null 2>&1 <<<"$config"; then
  bad="$root/$config_path is invalid; it needs a JSON object whose optional \"command\" is a non-empty string."
  [ -n "$(get .badconfig)" ] && { now=$(snapshot); not_verified_close "$bad"; }
  put '.badconfig = true'
  conclude "problems found"
  block "done-gate: $bad Fix it (the gate reads it from the task's starting snapshot, so the fix counts from the next prompt) or tell the user."
fi
put 'del(.badconfig)'
review=$(jq -r '.mode // "light"' <<<"$config")
case $review in light | full) ;; off) usage task_done "gate off"; end_task ;; *) review=light ;; esac
command=$(jq -r '.command // empty' <<<"$config")
quick_test=$(jq -r '.quickTest // empty | select(test("\\S"))' <<<"$config")

now=$(snapshot) || exit 0
is_code() { # docs and lockfiles are not code; agent prompts (AGENTS.md, CLAUDE.md, skills, subagents) are
  awk '{ f = tolower($0) } f != "" && (f ~ /(^|\/)(agents|claude|skill)\.md$|(^|\/)agents\/[^\/]+\.md$/ || f !~ /\.(md|mdx|txt|rst|lock)$|(^|\/)(package-lock\.json|pnpm-lock\.yaml|yarn\.lock)$/)'
}
mapfile -t files < <(git -C "$root" -c core.quotePath=false diff --name-only "$base" "$now" | is_code)
round=$(get .round); round=${round:-0}

# Judge the pending round from the reviewers' reports in the transcript after the block.
if [ -n "$pending" ] && [ "$pending" != "$now" ]; then # files changed while the reviewers ran: review again
  put 'del(.pending) | .round -= 1'; round=$((round - 1)); pending=
fi
if [ -n "$pending" ]; then
  review=$(get .pending.review)
  started=$(get .pending.started) line=$(get .pending.line)
  mapfile -t reviewers < <(get '.pending.reviewers[]')
  reports=$(tail -n "+$((line + 1))" "$transcript" 2>/dev/null | jq -sc '
    [.[] | .message.content? | arrays | .[]] as $c
    | [$c[] | select(.type == "tool_use" and (.name == "Agent" or .name == "Task"))
        | {id, who: (.input.subagent_type // "" | sub("^.*:"; ""))}] as $uses
    | reduce $uses[] as $u ({}; ([$c[] | select(.type == "tool_result" and .tool_use_id == $u.id)
        | .content | if type == "string" then . else [.[]? | select(.type == "text") | .text] | join("\n") end]
        | last) as $t | if $t == null then . else . + {($u.who): $t} end)' 2>/dev/null) || reports='{}'
  problems='' missing='' vfail='' lines=()
  (($(date +%s) - started > TIMEOUT[$review])) && missing="a reviewer took past the ${TIMEOUT[$review]}s round cap"
  for who in "${reviewers[@]}"; do
    text=$(jq -r --arg w "$who" '.[$w] // empty' <<<"$reports")
    label=FINDINGS; [ "$who" = prove-it-works ] && label=VERDICT
    word=$(grep -oiE "$label:[^[:alnum:]]*[[:alnum:]]+" <<<"$text" | tail -n1 | grep -oE '[[:alnum:]]+$' | tr a-z A-Z)
    if [ -z "$text" ]; then status="not verified (no report)"; missing=${missing:-"$who did not report"}
    elif [ -z "$word" ] && grep -qiE 'timed out after|rate limit|usage limit' <<<"$text"; then
      status="not verified"; missing=${missing:-"$who was unavailable"}
    elif [ "$who" = prove-it-works ]; then
      status=${word:-UNKNOWN}
      [ "$status" = PASS ] || [ "$status" = UNVERIFIABLE ] || { problems=1 vfail=1; }
    elif [ "$word" = NONE ] || [ "$word" = 0 ]; then status=clean
    else status=issues problems=1; fi
    lines+=("  $who: $status")
  done
  quick_ok=$(get .pending.quick)
  [ "$quick_ok" = killed ] && missing=${missing:-"the quickTest timed out"}
  [ "$quick_ok" = fail ] && { problems=1; lines+=("  quickTest: FAIL"); }
  summary=$(printf '%s\n' "${lines[@]}")
  put --arg v "$vfail" 'del(.pending) | .vfail = (if $v == "" then null else true end)'
  if [ -n "$problems" ]; then
    if ((round >= ROUNDS[$review])); then
      cap=${ROUNDS[$review]}; s=s; [ "$cap" = 1 ] && s=
      extra=; [ -n "$vfail" ] && extra=" NOT VERIFIED — prove-it-works still fails."
      conclude "problems found"
      tell "done-gate round $round: problems found — stopping after $cap round$s; over to you.$extra"$'\n'"$summary"
      end_task
    fi
    conclude "problems found"
    block "done-gate round $round: problems found"$'\n'"$summary"$'\n\n'"Fix the real problems the reports above name, then end with TASK DONE again; the gate will re-check. Reviewer points you judge wrong may be ignored: say why, and end with TASK DONE without changing anything. A prove-it-works failure cannot be dismissed that way — fix it, or stop and tell the user why it cannot be fixed."
  fi
  if [ -n "$missing" ]; then
    put '.round = 0 | del(.checked)'
    conclude "not verified"
    tell "done-gate round $round: not verified — $missing, so this work is not verified; end a later task with TASK DONE to retry."$'\n'"$summary"
    exit 0
  fi
  conclude passed
  tell "done-gate round $round: passed"$'\n'"$summary"
  end_task
fi

# Nothing new since the last judged round: findings dismissed, unless prove-it-works still fails.
if [ ${#files[@]} -eq 0 ] || [ "$now" = "$(get .checked)" ]; then
  [ -n "$(get .vfail)" ] && not_verified_close "prove-it-works still fails and the agent closed without fixing it." "problems found"
  [ -n "$(get .tries)" ] || { usage task_done "no diff"; end_task; }
fi

# 1. The fixed command; a pass on this exact tree is remembered.
gate_note=
if [ -n "$command" ]; then
  passed=$state_dir/passed-$(printf '%s\n%s' "$root" "$command" | md5sum | cut -c1-16)
  if [ "$(cat "$passed" 2>/dev/null)" != "$now" ]; then
    out=$(cd "$root" && timeout "$COMMAND_TIMEOUT" bash -c "$command" 2>&1)
    code=$?
    if [ $code -ne 0 ]; then
      tries=$(($(get .tries) + 1))
      ((tries >= COMMAND_TRIES)) && not_verified_close "\`$command\` still fails (exit $code)." "problems found"
      put --argjson n "$tries" '.tries = $n'
      conclude "problems found"
      block "done-gate: \`$command\` failed in $root (exit $code). Fix the failure, then end with TASK DONE again, or stop and tell the user why it cannot be fixed. Last output:"$'\n'"$(tail -c 4000 <<<"$out")"
    fi
    echo "$now" >"$passed"
  fi
  put 'del(.tries)'
  gate_note="The repo's fixed gate \`$command\` already ran and passed; do not rerun it. "
fi
[ ${#files[@]} -eq 0 ] && { usage task_done "no diff"; end_task; }

# 2. A review round: ask the model to run the reviewers, judge them at the next Stop.
round=$((round + 1))
scope="Repo $root. The change is \`git diff $base $now\` (two tree snapshots: before this task or its last passed review, and now; the working tree matches the second). Ignore other uncommitted changes — they predate the task. Changed files: ${files[*]}."
spec="Spec: quote the user's request and every decision they made in this conversation (including answers to clarifying questions)."
findings="End with exactly one line: \`FINDINGS: NONE\` or \`FINDINGS: <count>\`."
quick=
if [ "$review" = light ]; then
  reviewers=(combined-reviewer)
  tests="No tests ran; do not run any."
  if [ -n "$quick_test" ]; then
    existing=(); for f in "${files[@]}"; do [ -e "$root/$f" ] && existing+=("$f"); done
    if [ ${#existing[@]} -gt 0 ]; then
      out=$(cd "$root" && timeout "$QUICK_TIMEOUT" bash -c "$quick_test" _ "${existing[@]}" 2>&1)
      code=$?
      if [ $code -eq 124 ]; then quick=killed ran="was killed after $((QUICK_TIMEOUT / 60)) minutes"
      else ran="exited $code"; [ $code -eq 0 ] || quick=fail; fi
      tests="The repo's quickTest \`$quick_test\` already ran on the changed files and $ran:"$'\n```\n'"$(tail -c 4000 <<<"$out")"$'\n```\n'"Report its failures as findings; do not rerun it."
    fi
  fi
  prompts="- combined-reviewer: $scope ${gate_note}Review standards and spec in one pass. Report only real problems, not style. $tests $spec $findings"
else
  reviewers=(prove-it-works standards-reviewer spec-reviewer)
  run=${gate_note:-"Run this repo's real gate (tests, type-check, lint, build). "}
  prompts="- prove-it-works: $scope ${run}Run only checks that exercise the changed code beyond that. Do not modify files. End with exactly one line: \`VERDICT: PASS\` or \`VERDICT: FAIL\`.
- standards-reviewer: $scope Review bugs, callers, safety and edge cases. Report only real problems, not style. $findings
- spec-reviewer: $scope $spec $findings"
fi
line=$(wc -l <"$transcript" 2>/dev/null) || line=0
put --arg t "$now" --argjson r "$round" --argjson l "${line:-0}" --argjson s "$(date +%s)" --arg q "$quick" \
  --arg v "$review" --args '.round = $r | .checked = $t
    | .pending = {tree: $t, line: $l, started: $s, review: $v, quick: $q, reviewers: $ARGS.positional}' "${reviewers[@]}"
block "done-gate round $round ($review): before this task counts as done, run each reviewer below with the Agent tool, in parallel and in the foreground (not in the background), with the prompt given (fill in the spec). Do not edit files meanwhile. Then end your turn; the gate judges their final lines.
$prompts"
