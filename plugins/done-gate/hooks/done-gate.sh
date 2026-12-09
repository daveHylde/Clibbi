#!/usr/bin/env bash
# Done gate: verification (the repo's deterministic check, judged by exit code; never an agent).
#   done-gate.sh session (SessionStart): tells the model that a `TASK DONE` final line runs verification.
#   done-gate.sh start   (UserPromptSubmit): snapshot the repo's working tree once per task (the base).
#   done-gate.sh stop    (Stop): on a `TASK DONE` final line, or while the task's check is failing, run the check on
#     the task's changed code files (base snapshot vs now). Docs and lockfiles alone skip it and pass. A pass adds one
#     status line; a fail blocks Stop with the output's tail and a log path, and cannot be dismissed. After
#     FAIL_CAP failed rounds in a repo (counted per repo, not per session) it is over to the user.
#   done-gate.sh verify  (the /verify command): run the check on the current tree from $PWD and print the result;
#     no round, no counter, no review.
# Config: .claude/done-gate.json (else legacy .claude/verify-gate.json), read as committed at the branch's fork point
# with origin's default branch (else the task's start snapshot), so a branch cannot weaken its own check:
#   {"mode": "on|off", "check": "<shell, gets the changed code files as \"$@\">", "proveItWorks": "<skill>"}
#   all optional. Legacy: mode light = on, full = on plus forced two reviewers (for code review); `command` and
#   `quickTest` act as the check, with a deprecation note.
set -u
mode=${1:?session|start|stop|verify}
config_path=.claude/done-gate.json legacy_config_path=.claude/verify-gate.json # legacy: read only when the new one is absent
state_dir=${CLAUDE_PLUGIN_DATA:-${XDG_STATE_HOME:-$HOME/.local/state}/clibbi-done-gate}/gate
CHECK_TIMEOUT=${DONE_GATE_CHECK_TIMEOUT:-600} FAIL_CAP=3 TAIL_CHARS=1500

if [ "$mode" = session ]; then
  jq -nc '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: "Done gate: when a coding task that changed files is completely finished (every requested change made, nothing left to ask the user), end your final message with a line `TASK DONE`. That runs verification: the repo'"'"'s check on the changed files. A failing check blocks you until it is fixed; it cannot be dismissed. Do not write it for read-only answers, partial progress, or when stopping to ask a question. `/verify` runs the check at any time without ending the task."}}'
  exit 0
fi

if [ "$mode" = verify ]; then session='' cwd=$PWD
else
  input=$(cat)
  session=$(jq -r '.session_id // empty' <<<"$input")
  cwd=$(jq -r '.cwd // empty' <<<"$input")
  [ -n "$session" ] && [ -n "$cwd" ] || exit 0
fi
root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || {
  [ "$mode" = verify ] && echo "done-gate: $cwd is not in a git repo; nothing to verify."
  exit 0
}
# Plugin installs and updates live under the config dir's plugins folder: never snapshotted or gated.
plugins_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins
plugins_dir=$(cd "$plugins_dir" 2>/dev/null && pwd -P || printf %s "$plugins_dir")
case "$root/" in "$plugins_dir"/*) exit 0 ;; esac
mkdir -p "$state_dir"
repo_id=$(printf %s "$root" | md5sum | cut -c1-12)
key=$state_dir/$session-$repo_id.json
fails_file=$state_dir/fails-$repo_id # failed rounds in this repo, across sessions
log_file=$state_dir/check-$repo_id.log; [ "$mode" = verify ] && log_file=$state_dir/check-$repo_id-verify.log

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

st='{}'; [ "$mode" = verify ] || st=$(cat "$key" 2>/dev/null) || st='{}'
get() { jq -r "$1 // empty" <<<"$st"; }
put() { st=$(jq -c "$@" <<<"$st") && printf '%s\n' "$st" >"$key"; }
# The task ends: a later Stop in this turn diffs against now; the next prompt takes a fresh snapshot.
end_task() {
  if [ -n "${now-}" ]; then
    st=$(jq -c --arg b "$now" '{base: $b, ended: true} + (if .forceTwoReviewers then {forceTwoReviewers} else {} end)' <<<"$st") \
      && printf '%s\n' "$st" >"$key"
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

base=
if [ "$mode" = stop ]; then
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
  if [ -z "$(get .failing)" ]; then # a failing check re-runs on every Stop: it cannot be walked away from
    last_message | grep -v '^[[:space:]]*$' | tail -n1 | grep -Eq '^[^[:alnum:]]*TASK DONE[^[:alnum:]]*$' || exit 0
  fi
  [ -n "$(get .ended)" ] && put 'del(.ended)' # a new round in the same turn reopens the task
  base=$(get .base)
  if [ -z "$base" ]; then # repo not snapshotted at prompt time (cd, new worktree): base is HEAD
    base=$(git -C "$root" rev-parse -q --verify 'HEAD^{tree}') || exit 0
    put --arg b "$base" '.base = $b'
  fi
fi

# The stop hook tells the user (the model cannot talk its way past it); verify mode prints.
not_verified() { # REASON [VERDICT]
  if [ "$mode" = verify ]; then echo "done-gate: not verified in $root — $1"; exit 0; fi
  conclude "${2:-not verified}"; tell "done-gate: not verified in $root — $1"; end_task
}

# The branch's fork point with origin's default branch, or nothing.
fork_point() {
  local def
  def=$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
  if [ -z "$def" ]; then
    for def in origin/main origin/master ''; do
      [ -n "$def" ] && git -C "$root" rev-parse -q --verify "$def^{commit}" >/dev/null && break
    done
  fi
  [ -n "$def" ] && git -C "$root" merge-base HEAD "$def" 2>/dev/null
}
# Config as committed at the fork point, else the task's start snapshot (verify mode: HEAD).
fork=$(fork_point)
from=${fork:-${base:-HEAD}}
if ! config=$(git -C "$root" show "$from:$config_path" 2>/dev/null); then
  config=$(git -C "$root" show "$from:$legacy_config_path" 2>/dev/null) && config_path=$legacy_config_path || config='{}'
fi
if ! jq -e 'type == "object" and ((.check // .command // "x") | type == "string" and length > 0)
  and ((.quickTest // "x") | type == "string") and ((.mode // "on") | type == "string")' >/dev/null 2>&1 <<<"$config"; then
  bad="$root/$config_path is invalid; it needs a JSON object whose optional \"check\" is a non-empty string."
  [ "$mode" = verify ] && not_verified "$bad"
  [ -n "$(get .badconfig)" ] && { now=$(snapshot); not_verified "$bad Check it yourself." "problems found"; }
  put '.badconfig = true'
  conclude "problems found"
  block "done-gate: $bad Fix it (the gate reads it as committed at the branch's fork point, else from the task's starting snapshot) or tell the user."
fi
[ "$mode" = stop ] && put 'del(.badconfig)'
# Modes: off, else on (legacy light and full read as on). full also forces code review's two reviewers: stored for it.
review_mode=$(jq -r '.mode // "on"' <<<"$config")
if [ "$mode" = stop ]; then
  if [ "$review_mode" = full ]; then put '.forceTwoReviewers = true'; else put 'del(.forceTwoReviewers)'; fi
fi
if [ "$review_mode" = off ]; then
  [ "$mode" = verify ] && { echo "done-gate: mode is off in $root; no check runs."; exit 0; }
  usage task_done "gate off"; end_task
fi
check=$(jq -r '.check // empty' <<<"$config") note=
if [ -z "$check" ]; then # legacy keys
  legacy_command=$(jq -r '.command // empty' <<<"$config")
  legacy_quick=$(jq -r '.quickTest // empty | select(test("\\S"))' <<<"$config")
  if [ -n "$legacy_command" ] && [ -n "$legacy_quick" ]; then check="{ $legacy_command"$'\n'"} && { $legacy_quick"$'\n'"}"
  else check=$legacy_command$legacy_quick; fi
  used=(); [ -n "$legacy_command" ] && used+=('`command`'); [ -n "$legacy_quick" ] && used+=('`quickTest`')
  [ -n "$check" ] && note=$'\n'"Note: ${used[*]} in $config_path is deprecated; use one \"check\" key. It gets the changed code files as arguments and must use \"\$@\" itself to pass them on (quickTest had them appended)."
fi

now=$(snapshot) || exit 0
is_code() { # docs and lockfiles are not code; agent prompts (AGENTS.md, CLAUDE.md, skills, subagents) are
  awk '{ f = tolower($0) } f != "" && (f ~ /(^|\/)(agents|claude|skill)\.md$|(^|\/)agents\/[^\/]+\.md$/ || f !~ /\.(md|mdx|txt|rst|lock)$|(^|\/)(package-lock\.json|pnpm-lock\.yaml|yarn\.lock)$/)'
}
# The change: the task's base snapshot (verify mode: the fork point, else HEAD, else the empty tree) vs now.
since=$base
if [ "$mode" = verify ]; then
  since=$(git -C "$root" rev-parse -q --verify "${fork:-HEAD}^{tree}") || since=$(git -C "$root" hash-object -t tree /dev/null)
fi
changed() { git -C "$root" -c core.quotePath=false diff --no-renames --name-only "$@" "$since" "$now" | is_code; }
mapfile -t files < <(changed --diff-filter=d) # the check's arguments: no deletions

# No code changed (docs and lockfiles only, or nothing): nothing to check, so it passes.
if [ -z "$(changed)" ]; then
  [ "$mode" = verify ] && { echo "done-gate: no code changed in $root; nothing to check."; exit 0; }
  usage task_done "no diff"; end_task
fi
[ -n "$check" ] || not_verified "no check configured (add \"check\" to $root/$config_path)."

# Run the check in the repo root; a pass on this exact tree with this check is remembered.
passed=$state_dir/passed-$(printf '%s\n%s' "$root" "$check" | md5sum | cut -c1-16)
code=0
if [ "$(cat "$passed" 2>/dev/null)" != "$now" ]; then
  started=$SECONDS
  (cd "$root" && timeout "$CHECK_TIMEOUT" bash -c "$check" _ "${files[@]}") >"$log_file" 2>&1
  code=$?
  # 124 is a timeout only when the limit was reached; a check may exit 124 itself.
  [ $code -eq 124 ] && ((SECONDS - started >= CHECK_TIMEOUT)) && code=timeout
fi
if [ "$code" = 0 ]; then
  echo "$now" >"$passed"
  [ "$mode" = verify ] && { echo "done-gate: verified — the check passed in $root.$note"; exit 0; }
  rm -f "$fails_file"
  conclude passed; tell "done-gate: verified — the check passed in $root.$note"; end_task
fi
[ "$code" = timeout ] && not_verified "the check timed out after $((CHECK_TIMEOUT / 60)) minutes. Full output: $log_file$note"
tail_out=$(tail -c "$TAIL_CHARS" "$log_file")
if [ "$mode" = verify ]; then
  printf 'done-gate: check FAILED in %s (exit %s). Full output: %s%s\nLast output:\n%s\n' "$root" "$code" "$log_file" "$note" "$tail_out"
  exit 0
fi
fails=$(($(cat "$fails_file" 2>/dev/null || echo 0) + 1))
if ((fails >= FAIL_CAP)); then
  rm -f "$fails_file"
  conclude "problems found"
  tell "done-gate: check still fails in $root (exit $code) after $FAIL_CAP rounds; over to you. Full output: $log_file$note"
  end_task
fi
echo "$fails" >"$fails_file"
put '.failing = true'
conclude "problems found"
block "done-gate: check failed in $root (exit $code), round $fails of $FAIL_CAP. A failing check cannot be dismissed: fix it, then end with TASK DONE again, or stop and tell the user why it cannot be fixed. Full output: $log_file$note
Last output:
$tail_out"
