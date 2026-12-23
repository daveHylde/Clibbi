#!/bin/bash
# wizard.sh: a wizard in its own herdr tab, driven by an agent, whose steps run only from a plan the user approved.
#
#   wizard.sh start <brief.md> <plan.json> [<caller>]
#                                            keep the state and open the tab wizard:<slug>: a Claude session on Sonnet
#                                            (session.md) left, the plan view top right, the I/O shell bottom right.
#                                            <caller> is the mail inbox told how the wizard ends
#   wizard.sh question [fix | skip <step id>]  the text the wizard session asks the user to approve, word for word:
#                                            the plan, the fix step in fix.json, or the skipping of a step
#   wizard.sh run <step id>                  type the step into the shell pane and wait for its end: the session starts
#                                            this in the background and is woken by its exit
#   wizard.sh verify <step id>               as run, but only the verify of a failed step whose fix step is done
#   wizard.sh skip <step id>                 pass over the next step, or the failed one, once the user approved that
#   wizard.sh abort <reason>                 end the wizard: nothing runs after this
#   wizard.sh wait <step id>                 wait again for a step run or verify handed over, running or ended: same
#                                            output and exit, and nothing is run
#   wizard.sh list                           each wizard on disk: slug, steps done, state (running: its tab is open;
#                                            stopped; aborted; finished), goal
#   wizard.sh resume <slug>                  open the tab of a stopped wizard again, with a new session
#   wizard.sh finish <outcome>               end the wizard once every step is done or skipped: nothing runs after this
#   wizard.sh step <dir> <step id> [verify]  what run and verify type into the shell pane: the command, then the verify
#   wizard.sh view [--watch] [<dir>]         the plan with x done, - skipped, ! failed, > current, the rest remaining
#   wizard.sh stopped <dir>                  what the plan view calls when its pane closes: tells the caller
#
# All but start, step, stopped, list and resume work on the wizard in $CLIBBI_WIZARD_DIR, which start sets for the tab.
#
# Steps run in the plan's order, one at a time, each once. A command step runs its command; a human step shows its
# instruction and ends when the user types done or failed; a secret step reads a value with echo off and pipes it to
# its sink (a command reading stdin, or env:<file>, which sets the name in a 0600 file). A step is done when that and
# then its verify, if any, succeed. A tick or a skip belongs to the step as it read then: edited, it is to be done again.
#
# A failed step stops the run. It goes on with a fix step (fix.json: one step as in the plan, with an id of its own),
# approved for that exact text and for one run, after which the failed step runs or is verified again; or by skipping
# the failed step, approved in the same way. After abort nothing runs.
#
# Resume takes a step its closed pane or a reboot cut off for not done, and has the last done step's verify run again
# before anything else: that step is verified, never run, and if the verify fails it is a failed step. With every step
# done or skipped nothing is verified or run: only finish is left.
#
# The plan is {"goal": "...", "steps": [{"id", "kind", "instruction", "command", "name", "sink", "verify"}]}: kind is
# command (needs command), human, or secret (needs name and sink); verify is optional; every value is one line.
# keepassxc-cli, kdbx and a master password are refused in the plan and in every script a step refers to, when the
# wizard starts and again before a step and its verify.
#
# Mail (herr-nilsson/mail.sh): the wizard's inbox is wizard-<slug>, held while a step runs. The caller gets one of
# "done: wizard <slug>: <outcome>", "aborted: wizard <slug> at step <id>: <reason>", or, each time the tab closes before
# either, "stopped: wizard <slug>: ...". Mail is information: it never approves anything.
#
# State, one directory per wizard under ${XDG_STATE_HOME:-~/.local/state}/clibbi-wizard/<slug>/, nothing else is needed
# to go on: brief.md, plan.json, panes.json ({tab, agent, plan, io}), cwd, log, steps/<id>.done (a marker per completed
# step: the step as it ran), steps/<id>.skipped (the same, of a skipped one), steps/<id>.failed (why it failed),
# steps/<id>.fixed (why it had failed; its fix step is done), steps/<id>.reverify (the .done marker of a step resume has
# verified again), steps/<id>.received (a secret's name, length and sink
# exit), fix.json (the proposed fix step), fixes/<id>.{done,failed,received} (the same markers, of fix steps), aborted
# ({step, reason}), finished (the outcome), caller (the inbox to tell, if any), running (the id of the step running now), runner (the pid running it), approval, approval.fix and
# approval.skip (the question the user approved, written by hook.sh alone).
#
# Exit: 1 failed (no herdr, a bad or refused plan, a step the shell pane did not take up), 2 usage, 3 the plan is not
# approved, 4 the step may not run now (not its turn, a failed step, one is running, aborted, finished), 5 the step ran and failed.
set -o pipefail
set +xva # no trace or echo of a secret, and nothing exported unasked
export LC_ALL=C.UTF-8
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
mail=$here/../herr-nilsson/mail.sh
refused_words='keepassxc-cli|kdbx|master[[:space:]_-]*password'
refused_advice="A wizard never opens the password manager or asks for its master password: name the entry and field, and use a secret step for that one value."

die() { echo "wizard: $1" >&2; exit "${2:-1}"; }

# scripts_clean CWD TEXT: fails, setting $refused_in, when a script TEXT refers to, directly or through another script,
# holds refused content. A script: a text file named by its extension, starting #!, executable, or given to a shell or
# interpreter. A file only named by what runs (a Makefile, python -m) or by a variable is not found.
scripts_clean() {
  local cwd=$1 text=$2 from=$1 i=0 word prev base file
  local -a words queue=() bases
  local -A seen=()
  local path magic
  while :; do
    text=${text//'${HOME}'/$HOME} text=${text//'$HOME'/$HOME} text=${text//'~/'/$HOME/}
    mapfile -t words < <(
      tr ' \t;|&()<>=`"'\''$' '\n' <<<"$text"
      echo :
      grep -oE "\"[^\"]*\"|'[^']*'" <<<"$text" | sed 's/^.//; s/.$//') # quoted paths with spaces
    bases=("$cwd" "$from")
    prev=""
    for word in "${words[@]}"; do
      case $word in '' | -*) continue ;; esac
      for base in "${bases[@]}"; do
        # The second try is for "$(dirname "$0")/x.sh", which splits to /x.sh.
        [[ $word == /* ]] && path=$word || path=$base/$word # no $(...): a fork per word outlasts the hook
        for file in "$path" "$base/${word#/}"; do
          [ "$prev" != cd ] || [ ! -d "$file" ] || bases+=("$file")
          [ -f "$file" ] && [ -z "${seen[$file]:-}" ] && grep -Iq . "$file" 2>/dev/null || continue
          [[ $word =~ \.(sh|bash|zsh|fish|py|rb|pl|js|mjs|cjs|ts|ps1)$ || -x $file ]] ||
            [[ $prev =~ (^|/)(bash|sh|zsh|dash|fish|source|\.|exec|python3?|ruby|perl|node|bun|deno|pwsh)$ ]] ||
            { IFS= read -r -N 2 magic <"$file"; [ "$magic" = '#!' ]; } || continue
          seen[$file]=1
          ! grep -qiE "$refused_words" "$file" || { refused_in=$file; return 1; }
          queue+=("$file")
        done
      done
      prev=$word
    done
    [ "$i" -lt "${#queue[@]}" ] || return 0
    file=${queue[i]} i=$((i + 1))
    text=$(<"$file") from=$(dirname "$file")
  done
}

# What of the step or steps on stdin could name a script.
step_texts() { jq -r '.instruction, .command, .sink, .verify | values'; }

refusal() { echo "refused: the script $refused_in mentions keepassxc-cli, kdbx or a master password. $refused_advice"; }

# checked WHAT TEXT: dies unless TEXT is a plan without refused content.
checked() {
  local problems
  problems=$(jq -rs '
    def line: type == "string" and test("\\S")
      and (test("[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069]") | not);
    def step: . as $s
      | if type != "object" then "a step is not an object" else
        (if (.id | type == "string" and test("\\A[A-Za-z0-9_-]+\\z")) then empty else "a step id must be letters, digits, _ or -" end),
        (if (.kind | IN("command", "human", "secret")) then empty else "step \(.id): kind must be command, human or secret" end),
        (keys - ["id", "kind", "instruction", "command", "name", "sink", "verify"] | .[] | "step \($s.id): unknown field \(.)"),
        ("instruction", (if .kind == "command" then "command" elif .kind == "secret" then "sink" else empty end),
          (if has("verify") then "verify" else empty end)
          | . as $f | if ($s[$f] | line) then empty else "step \($s.id): \($f) must be one non-empty line" end),
        (if .kind != "command" and has("command") then "step \(.id): only a command step has a command" else empty end),
        (if .kind != "secret" and (has("sink") or has("name")) then "step \(.id): only a secret step has a name and a sink" else empty end),
        (if .kind != "secret" then empty
         elif (.sink | type == "string" and startswith("env:")) then
           (if (.sink | test("\\Aenv:\\s*\\z")) then "step \(.id): env: needs a file" else empty end),
           (if (.name | type == "string" and test("\\A[A-Za-z_][A-Za-z0-9_]*\\z")) then empty else "step \(.id): the name of an env: secret is the variable to set" end)
         elif (.name | type == "string" and test("\\A[A-Za-z0-9_.-]+\\z")) then empty
         else "step \(.id): a secret needs a name: letters, digits, _ . or -" end)
      end;
    if length != 1 or (.[0] | type) != "object" then "not one JSON object" else .[0] |
      (keys - ["goal", "steps"] | .[] | "unknown field \(.)"),
      (if (.goal | line) then empty else "goal must be one non-empty line" end),
      (if (.steps | type == "array" and length > 0) then
         (.steps[] | step), ([.steps[] | objects | .id] | if length != (unique | length) then "two steps share an id" else empty end)
       else "a plan needs at least one step" end)
    end' <<<"$2" 2>/dev/null) || die "bad $1: not JSON"
  # The decoded strings too: JSON escapes must not hide a word.
  if { printf '%s' "$2"; jq -r '.. | strings, (objects | keys[])' <<<"$2"; } | grep -iE "$refused_words" >/dev/null; then
    die "refused: the ${1%% *} mentions keepassxc-cli, kdbx or a master password. $refused_advice"
  fi
  [ -z "$problems" ] || die "bad $1: $problems"
}

# exact FILE: the file's text, to the last newline, then a dot.
exact() { cat -- "$1" && echo .; }

# load_plan FILE: sets $plan to the file's exact text, or dies: not a plan, or refused content.
load_plan() {
  plan=$(exact "$1") || die "cannot read the plan $1"
  plan=${plan%.}
  checked "plan $1" "$plan"
}

# Sets $step to the proposed fix step, held to the rules of a plan's step, and $fix to its file's exact text.
load_fix() {
  [ -f "$dir/fix.json" ] || die "no fix step: write it to $dir/fix.json"
  fix=$(exact "$dir/fix.json") || die "cannot read $dir/fix.json"
  fix=${fix%.}
  step=$(jq -cs 'if length == 1 then .[0] else error("not one") end' <<<"$fix" 2>/dev/null) || die "bad fix step: not one JSON object"
  # The raw text too: what a repeated key hides is still in the file.
  ! grep -qiE "$refused_words" <<<"$fix" || die "refused: the fix step mentions keepassxc-cli, kdbx or a master password. $refused_advice"
  checked "fix step" "$(jq -n --argjson s "$step" '{goal: "fix", steps: [$s]}')"
  ! in_plan "$(jq -r .id <<<"$step")" || die "bad fix step: its id is a step of the plan; give it one of its own"
}

in_plan() { jq -e --arg id "$1" 'any(.steps[]; .id == $id)' "$dir/plan.json" >/dev/null; }
# The plan's step ID, or nothing and a failure.
plan_step() { jq -ce --arg id "$1" '.steps[] | select(.id == $id)' <<<"$plan"; }

wizard_dir() {
  dir=${1:-${CLIBBI_WIZARD_DIR:-}}
  [ -n "$dir" ] && [ -f "$dir/plan.json" ] || die "no wizard here: CLIBBI_WIZARD_DIR names no wizard state" 2
}

step_shown='def shown: "\(.id). (\(.kind)) \(.instruction)",
  (("command", "name", "sink", "verify") as $f | select(has($f)) | "   \($f): \(.[$f])");'

digest() { printf '%s\0' "$@" | sha256sum | cut -d' ' -f1; }

# question [fix | skip ID]: the approval text, of $plan or of a way on from it. The hash of the exact bytes makes any
# edit a different question.
question() {
  local id failed why slug
  slug=$(basename "$dir")
  case ${1:-} in
    '')
      printf 'Wizard %s, plan %s\n' "$slug" "$(printf '%s' "$plan" | sha256sum | cut -d' ' -f1)"
      jq -r "$step_shown"' "Goal: \(.goal)", "", (.steps[] | shown), "", "Approve this plan?"' <<<"$plan" ;;
    fix)
      not_aborted
      failed=$(failed_step)
      [ -n "$failed" ] || die "no step has failed: there is nothing to fix" 4
      load_fix
      scripts_clean "$(cat "$dir/cwd")" "$(step_texts <<<"$step")" || die "$(refusal)"
      why=$(cat "$dir/steps/$failed.failed")
      printf 'Wizard %s, fix for step %s, %s\n' "$slug" "$failed" "$(digest "$plan" "$fix")"
      printf 'Step %s failed: %s\n\n' "$failed" "$why"
      jq -r "$step_shown"' shown, "", "Run this fix step?"' <<<"$step" ;;
    skip)
      id=${2:-}
      not_aborted
      step=$(plan_step "$id") || die "no step $id in the plan"
      skippable "$id"
      printf 'Wizard %s, skip step %s, %s\n' "$slug" "$id" "$(digest "$plan")"
      [ ! -e "$dir/steps/$id.failed" ] || printf 'Step %s failed: %s\n' "$id" "$(cat "$dir/steps/$id.failed")"
      echo
      jq -r "$step_shown"' shown, "", "Skip this step? It is shown as skipped, not done."' <<<"$step" ;;
    *) die "usage: wizard.sh question [fix | skip <step id>]" 2 ;;
  esac
}

# approved [fix | skip ID]: the user approved that very question.
approved() {
  local file=$dir/approval${1:+.$1} want
  [ -f "$file" ] && want=$(question "$@" 2>/dev/null) && [ "$want" = "$(cat "$file")" ]
}

not_aborted() {
  [ ! -e "$dir/finished" ] || die "the wizard is finished. Nothing runs." 4
  [ ! -e "$dir/aborted" ] ||
    die "the wizard was aborted at step $(jq -r '"\(.step): \(.reason)"' "$dir/aborted"). Nothing runs." 4
}

# The plan, valid, approved as it now reads, of a wizard that was not aborted.
ready() {
  load_plan "$dir/plan.json"
  not_aborted
  approved || die "not approved: the user has not approved the plan as it now reads. Ask them with the text of 'wizard.sh question'; nothing runs before that." 3
}

# The one way to a step, of every kind: a ready plan, for a fix step its own approval, and no refused content.
gate() { # gate ID [verify]: sets $step to the step's JSON
  ready
  not_before_reverify "$1" "${2:-}"
  if ! step=$(plan_step "$1"); then
    [ -f "$dir/fix.json" ] || die "no step $1 in the plan"
    load_fix
    [ "$(jq -r .id <<<"$step")" = "$1" ] || die "not approved: $1 is no step of the plan and not the fix step in fix.json" 3
    [ -n "$(failed_step)" ] || die "no step has failed: there is nothing to fix" 4
    approved fix || die "not approved: the user has not approved this fix step. Ask them with the text of 'wizard.sh question fix'." 3
  fi
  scripts_clean "$(cat "$dir/cwd")" "$(step_texts <<<"$step")" || die "$(refusal)"
}

# The first failed step in the plan's order, if any: a failed re-verify can precede an earlier failure.
failed_step() {
  local id
  for id in $(jq -r '.steps[].id' "$dir/plan.json"); do
    [ ! -e "$dir/steps/$id.failed" ] || { echo "$id"; return; }
  done
}

# The step, as $plan now reads it, whose verify resume wants run again, if any.
reverify_step() {
  local f id
  for f in "$dir"/steps/*.reverify; do
    [ -e "$f" ] || continue
    id=${f##*/} id=${id%.reverify}
    [ "$(cat "$f")" != "$(jq -cS --arg id "$id" '.steps[] | select(.id == $id)' <<<"$plan")" ] || { echo "$id"; return; }
  done
}

# Dies while a re-verify is due, unless this is it.
not_before_reverify() { # not_before_reverify [ID MODE]
  local due
  due=$(reverify_step)
  [ -z "$due" ] || { [ "${1:-}" = "$due" ] && [ "${2:-}" = verify ]; } ||
    die "step $due is verified again first ('wizard.sh verify $due'): nothing else runs before that" 4
}

# mark ID: x done, - skipped, or nothing, for the step as $plan now reads it. With $as_ran empty, as it read then.
as_ran=1
mark() {
  local kind now
  now=$(jq -cS --arg id "$1" '.steps[] | select(.id == $id)' <<<"$plan")
  for kind in done skipped; do
    [ -e "$dir/steps/$1.$kind" ] && { [ -z "$as_ran" ] || [ "$(cat "$dir/steps/$1.$kind")" = "$now" ]; } || continue
    [ "$kind" = done ] && echo x || echo -
    return
  done
}

# The first step neither done nor skipped, if any.
next_step() {
  local id
  for id in $(jq -r '.steps[].id' <<<"$plan"); do
    [ -n "$(mark "$id")" ] || { echo "$id"; return; }
  done
}

# Dies unless step ID is the one to run next. After a failed step only one whose fix step is done may still be run: it
# precedes the failed one, as a re-verify can fail before a later failure.
in_turn() { # in_turn ID
  local failed next
  failed=$(failed_step)
  [ -z "$failed" ] || [ -e "$dir/steps/$1.fixed" ] || die "step $failed failed: the run has stopped. Only an approved fix step runs, or the failed step is skipped." 4
  case $(mark "$1") in
    x) die "step $1 is done already" 4 ;;
    -) die "step $1 was skipped" 4 ;;
  esac
  next=$(next_step)
  [ "$1" = "$next" ] || die "step $1 is not next: step $next comes first" 4
}

# Dies unless step ID may be skipped: the failed step, else the next one.
skippable() { # skippable ID
  local failed
  failed=$(failed_step)
  [ -n "$failed" ] && [ "$1" = "$failed" ] || in_turn "$1"
}

skip_step() { # skip_step ID
  id=$1
  ready
  step=$(plan_step "$id") || die "no step $id in the plan"
  claim "$dir/running" "$id" || die "step $(cat "$dir/running" 2>/dev/null) is running: one step at a time" 4
  trap release EXIT
  not_before_reverify
  skippable "$id"
  approved skip "$id" || die "not approved: the user has not approved skipping step $id. Ask them with the text of 'wizard.sh question skip $id'." 3
  jq -cS . <<<"$step" >"$dir/steps/$id.skipped"
  rm -f "$dir/approval.skip" "$dir/approval.fix" "$dir/steps/$id".{done,failed,fixed,reverify}
  note "skipped $(date -u +%FT%TZ): approved by the user"
  echo "step $id skipped"
}

abort() { # abort REASON
  local at reason
  not_aborted
  plan=$(cat "$dir/plan.json")
  at=$(cat "$dir/running" 2>/dev/null)
  [ -n "$at" ] || at=$(failed_step)
  [ -n "$at" ] || at=$(next_step)
  [ -n "$at" ] || at=$(jq -r '.steps[-1].id' <<<"$plan")
  reason=$(tr '\n' ' ' <<<"$1" | sed 's/ *$//')
  # Created once, so that only one abort mails.
  (set -C; jq -n --arg step "$at" --arg reason "$reason" '{step: $step, reason: $reason}' >"$dir/aborted") 2>/dev/null ||
    not_aborted
  echo "$(date -u +%FT%TZ) aborted at step $at: $reason" >>"$dir/log"
  echo "wizard aborted at step $at"
  tell_caller "aborted: wizard $(basename "$dir") at step $at: $reason" || true
}

# Mails the inbox that started the wizard, if one did.
tell_caller() { # tell_caller MESSAGE
  local caller
  caller=$(cat "$dir/caller" 2>/dev/null)
  [ -n "$caller" ] || return 0
  bash "$mail" send "$caller" "$1" >/dev/null 2>&1 || { echo "wizard: could not mail $caller: $1" >&2; return 1; }
}

# Gives pane PANE the wizard's inbox, its mail held while a step runs.
open_inbox() { # open_inbox PANE
  HERDR_PANE_ID=$1 bash "$mail" claim "wizard-$(basename "$dir")" "$dir/running"
}

finish() { # finish OUTCOME
  local outcome left
  outcome=$(tr '\n' ' ' <<<"$1" | sed 's/ *$//')
  [ -n "$outcome" ] || die "usage: wizard.sh finish <outcome>" 2
  ready
  claim "$dir/running" finish || die "step $(cat "$dir/running" 2>/dev/null) is running: finish when it has ended" 4
  trap release EXIT
  not_aborted
  left=$(failed_step)
  [ -n "$left" ] || left=$(next_step)
  [ -z "$left" ] || die "not finished: step $left is neither done nor skipped" 4
  # Mailed first: an outcome that did not reach the caller can be given again.
  tell_caller "done: wizard $(basename "$dir"): $outcome" || die "not finished: run finish again"
  echo "$outcome" >"$dir/finished"
  echo "$(date -u +%FT%TZ) finished: $outcome" >>"$dir/log"
  echo "wizard finished"
}

# The tab closed: unless the wizard had ended, the caller hears that it stopped.
stopped() {
  # Only the plan view panes.json names speaks for the wizard: not one of a tab that failed to open.
  [ "${HERDR_PANE_ID:-}" = "$(jq -r .plan "$dir/panes.json" 2>/dev/null)" ] || return 0
  [ ! -e "$dir/finished" ] && [ ! -e "$dir/aborted" ] || return 0
  tell_caller "stopped: wizard $(basename "$dir"): its tab closed before it was finished. It can be resumed."
}

# Creates FILE holding TEXT, or fails when it is there already: the lock of one step at a time.
claim() { (set -C; echo "$2" >"$1") 2>/dev/null; }
release() { rm -f "$dir/runner" "$dir/running"; }
note() { echo "=== step $id $1 ===" >>"$dir/log"; }

# Where the markers of step ID go: a fix step's apart, so that its failure is not one more failed step.
markers() { in_plan "$1" && echo "$dir/steps" || echo "$dir/fixes"; }

# Ends the running step, its markers in $m: done with no REASON, else failed for it. A fix step that is done hands the
# failed step back to the run.
end_step() { # end_step [REASON]
  local failed
  if [ -z "${1:-}" ]; then
    note "end $(date -u +%FT%TZ): done"
    jq -cS . <<<"$step" >"$m/$id.done"
    failed=$(failed_step)
    [ "$m" != "$dir/fixes" ] || [ -z "$failed" ] || mv "$dir/steps/$failed.failed" "$dir/steps/$failed.fixed"
  else
    note "end $(date -u +%FT%TZ): failed, $1"
    echo "$1" >"$m/$id.failed"
  fi
  # A step that was cut off has not been verified: resume still finds it due.
  [ "$m" != "$dir/steps" ] || { rm -f "$m/$id.fixed"; [[ ${1:-} == "cut off"* ]] || rm -f "$m/$id.reverify"; }
  release
}

# Runs CMD under a pty, so prompts and sign-ins work; its output goes to the pane and, without the pty's carriage
# returns, to the log. What is typed with echo off reaches neither.
record() { # record CMD
  local rc logger
  printf '$ %s\n' "$1" | tee -a "$dir/log"
  exec 4> >(sed -u 's/\r$//' >>"$dir/log")
  logger=$!
  # Not fd 4: a child that outlives the command would hold the log open, and the wait for the logger with it.
  SHELL=$BASH script -qefc "$1" /dev/null 4>&- | tee /dev/fd/4
  rc=${PIPESTATUS[0]}
  exec 4>&-
  wait "$logger"
  return "$rc"
}

# Runs a step's verify. After a secret its output is thrown away: it could print the value.
check() { # check CMD
  [ "$(jq -r .kind <<<"$step")" = secret ] || { record "$1"; return; }
  printf '$ %s  (output not shown)\n' "$1" | tee -a "$dir/log"
  bash -c "$1" </dev/null >/dev/null 2>&1
}

# Sets NAME to VALUE in FILE, which gets mode 0600 and keeps its other lines. A shell that sources the file reads
# VALUE back exactly. Written in place: a temporary file would be a second copy of the value.
env_sink() { # env_sink FILE NAME VALUE
  local file=$1 name=$2 value=$3 entry line found="" lines=() out=()
  [[ $file != '~/'* ]] || file=$HOME/${file:2}
  if [[ $value =~ ^[A-Za-z0-9_./+=:@,-]*$ ]]; then
    entry=$name=$value
  elif [[ $value != *\'* ]]; then
    entry="$name='$value'"
  elif [[ $value != *[\"\$\`\\!]* ]]; then
    entry="$name=\"$value\""
  else
    entry="$name='${value//\'/\'\\\'\'}'"
  fi
  umask 077
  if [ -e "$file" ]; then
    [ -f "$file" ] && chmod 600 "$file" && [ -r "$file" ] || return 1
    mapfile -t lines <"$file" || return 1
  fi
  for line in "${lines[@]}"; do
    if [[ $line =~ ^[[:space:]]*(export[[:space:]]+)?$name= ]]; then
      [ -n "$found" ] || out+=("${BASH_REMATCH[1]}$entry")
      found=1
    else
      out+=("$line")
    fi
  done
  [ -n "$found" ] || out+=("$entry")
  printf '%s\n' "${out[@]}" >"$file"
}

# Reads one secret line with echo off and pipes it to the step's sink. The value stays in this shell: never exported,
# an argument, a file of the wizard's or a line of output. The sink's output is thrown away, as it may repeat it.
ask_secret() {
  local name sink extra more rc bytes report
  # An inherited export attribute would hand the value to the sink's environment.
  unset secret_value
  local secret_value=""
  name=$(jq -r .name <<<"$step") sink=$(jq -r .sink <<<"$step")
  jq -r .instruction <<<"$step" | tee -a "$dir/log"
  [ -t 0 ] && tty=$(stty -g) || fail_step "no terminal to type $name in"
  stty -echo
  while :; do
    printf 'Type or paste %s and press Enter (nothing is shown): ' "$name"
    IFS= read -r secret_value || { echo; restore_tty; fail_step "no value was entered for $name"; }
    # The rest of a longer paste is swallowed here, not left for the shell to run.
    more=""
    stty -icanon
    while :; do
      extra=""
      IFS= read -rs -t 0.2 -n 4096 extra
      rc=$?
      [ -z "$extra" ] || more=1
      [ "$rc" = 0 ] || break
    done
    stty icanon
    echo
    bytes=$(printf '%s' "$secret_value" | wc -c)
    if [ -z "$secret_value" ]; then echo "Nothing was entered, and an empty value is not accepted."
    elif [ -n "$more" ]; then echo "That was more than one line. A secret is one line."
    elif [ "$bytes" -ge 4095 ]; then echo "Too long: a terminal cuts a line at 4095 bytes."
    else break; fi
  done
  if [[ $sink == env:* ]]; then
    env_sink "${sink#env:}" "$name" "$secret_value" >/dev/null 2>&1
    rc=$?
  else
    printf '%s' "$secret_value" | bash -c "$sink" >/dev/null 2>&1
    rc=${PIPESTATUS[1]}
  fi
  report="received $name, ${#secret_value} chars, sink exit $rc"
  secret_value=""
  restore_tty
  echo "$report" | tee -a "$dir/log" "$m/$id.received"
  [ "$rc" = 0 ] || fail_step "sink exit $rc"
}

restore_tty() { [ -z "${tty:-}" ] || stty "$tty"; tty=""; }

step_in_pane() { # step_in_pane ID [verify], in the shell pane
  local rc=0 verify mode=${2:-}
  id=$1
  m=$(markers "$id")
  [ "$(cat "$dir/running" 2>/dev/null)" = "$id" ] && claim "$dir/runner" $$ ||
    die "step $id was not handed to this shell by 'wizard.sh run'" 4
  trap 'restore_tty; release' EXIT
  trap 'trap "" INT TERM HUP; restore_tty; end_step "cut off by a signal"; exit 5' INT TERM HUP
  # Again, on the plan as it reads now: it, or the approval, may have changed since run.
  gate "$id" "$mode"
  if [ "$m" = "$dir/steps" ]; then [ "$(reverify_step)" = "$id" ] || in_turn "$id"; else rm -f "$dir/approval.fix"; fi # a fix approval is for one run
  cd -- "$(cat "$dir/cwd")" || die "cannot enter the wizard's directory"
  note "start $(date -u +%FT%TZ)"
  [ "$mode" = verify ] || case $(jq -r .kind <<<"$step") in
    command) record "$(jq -r .command <<<"$step")" || { rc=$?; end_step "command exit $rc"; exit 5; } ;;
    human) ask_user ;;
    secret) ask_secret ;;
  esac
  verify=$(jq -r '.verify // empty' <<<"$step")
  if [ -n "$verify" ]; then
    # The command, or the user, may have changed a script since the step began.
    scripts_clean "$PWD" "$verify" || fail_step "$(refusal)"
    check "$verify" || { rc=$?; fail_step "verify exit $rc"; }
  fi
  end_step
}

# Ends the running step as failed for REASON, in the shell pane.
fail_step() { end_step "$1"; exit 5; }

ask_user() {
  local answer=""
  jq -r .instruction <<<"$step" | tee -a "$dir/log"
  while [[ $answer != done && $answer != failed ]]; do
    IFS= read -r -p 'When you have finished, type done or failed: ' answer || answer=failed
  done
  echo "answer: $answer" >>"$dir/log"
  [ "$answer" = done ] || fail_step "marked failed by the user"
}

# Hands step ID to the shell pane and waits for its end.
run_step() { # run_step ID [verify]
  local io typed mode=${2:-} due at
  id=$1
  gate "$id" "$mode"
  claim "$dir/running" "$id" || { at=$(cat "$dir/running" 2>/dev/null)
    die "step $at is running: one step at a time. 'wizard.sh wait $at' waits for its end." 4; }
  trap 'rm -f "$dir/running"' EXIT
  m=$(markers "$id")
  due=$(reverify_step)
  [ "$m" != "$dir/steps" ] || [ "$due" = "$id" ] || in_turn "$id"
  if [ "$mode" = verify ]; then
    [ -e "$dir/steps/$id.fixed" ] || [ "$due" = "$id" ] || die "step $id is verified alone only after it failed and its fix step is done" 4
    [ -n "$(jq -r '.verify // empty' <<<"$step")" ] || die "step $id has no verify: run it again" 4
  fi
  # A tick of the step as it once read must not pass for this run's.
  mkdir -p "$m" && rm -f "$m/$id".{done,skipped,failed,received}
  io=$(jq -r .io "$dir/panes.json")
  typed=$(printf 'bash %q step %q %q' "$here/wizard.sh" "$dir" "$id")
  herdr pane run "$io" "$typed${mode:+ $mode}" >/dev/null ||
    die "could not type the step into the shell pane: nothing was run"
  # From here the markers are the runner's to remove: this wait may die and the step go on.
  trap - EXIT
  await_step
}

# Whether process PID is the shell running a step of this wizard: after a reboot the number is someone else's. -ww, or a
# COLUMNS in the environment (Claude Code sets it for hooks) cuts the line before the name that is looked for.
runs_step() { [ "$1" -gt 0 ] 2>/dev/null && [[ $(ps -ww -p "$1" -o args= 2>/dev/null) == *"wizard.sh step $dir "* ]]; }

# Waits for step $id, markers in $m, to end, and reports it.
await_step() {
  local pid failed waited=0 limit=$((${CLIBBI_WIZARD_START_SECONDS:-30} * 5))
  while [ -e "$dir/running" ]; do
    pid=$(cat "$dir/runner" 2>/dev/null)
    if [ -z "$pid" ]; then
      # Taking the runner's place keeps a late start from running a step that was given up.
      if [ $((waited += 1)) -gt "$limit" ] && claim "$dir/runner" 0; then
        release
        die "step $id did not start in the shell pane: is something else running there? Nothing was run."
      fi
    elif ! runs_step "$pid" && [ "$pid" != 0 ] && [ -e "$dir/running" ]; then
      end_step "cut off: its shell is gone"
    fi
    sleep 0.2
  done
  [ ! -e "$m/$id.received" ] || cat "$m/$id.received"
  failed=$(failed_step)
  if [ -e "$m/$id.done" ]; then
    [ "$m" = "$dir/steps" ] && echo "step $id done" && return
    for failed in "$dir"/steps/*.fixed; do failed=${failed##*/} failed=${failed%.fixed}; done
    echo "fix step $id done. Run step $failed again ('wizard.sh run $failed'), or only its verify ('wizard.sh verify $failed')."
    return
  fi
  [ -e "$m/$id.failed" ] || die "step $id did not run: the shell pane says why" 4
  if [ "$m" = "$dir/steps" ]; then
    echo "step $id failed: $(cat "$m/$id.failed"). The run has stopped. Its output is in $dir/log, ending:"
  else
    echo "fix step $id failed: $(cat "$m/$id.failed"). Step $failed stays failed. Its output is in $dir/log, ending:"
  fi
  tail -n 20 "$dir/log"
  exit 5
}

# Waits again for a step that run or verify handed over: the wait that was may be gone, the step is not.
wait_step() { # wait_step ID
  id=$1
  m=$(markers "$id")
  [ "$(cat "$dir/running" 2>/dev/null)" = "$id" ] || [ -e "$m/$id.done" ] || [ -e "$m/$id.failed" ] ||
    die "step $id is not running and has not run: there is nothing to wait for" 4
  await_step
}

render() {
  local state="waiting for approval" current id tick skipped
  load_plan "$dir/plan.json"
  # A changed step counts as not done only once the plan that changed it is approved.
  as_ran=""
  ! approved || { state=approved; as_ran=1; }
  [ ! -e "$dir/aborted" ] || state=$(jq -r '"aborted at step \(.step): \(.reason)"' "$dir/aborted")
  [ ! -e "$dir/finished" ] || state="finished: $(cat "$dir/finished")"
  printf '%s  [%s]\n\n' "$(jq -r .goal <<<"$plan")" "$state"
  current=$(cat "$dir/running" 2>/dev/null)
  [ -n "$current" ] || current=$(reverify_step)
  [ -n "$current" ] || current=$(next_step)
  for id in $(jq -r '.steps[].id' <<<"$plan"); do
    tick=$(mark "$id") skipped=""
    [ "$tick" != - ] || skipped=" [skipped]"
    if [ -z "$tick" ]; then
      tick=' '
      [ "$id" != "$current" ] || tick='>'
      [ ! -e "$dir/steps/$id.failed" ] || tick='!'
    fi
    printf '%s %s%s\n' "$tick" "$(jq -r --arg id "$id" '.steps[] | select(.id == $id) | "\(.id). (\(.kind)) \(.instruction)"' <<<"$plan")" "$skipped"
  done
  [ -z "$current" ] || in_plan "$current" || echo "> fix step $current"
}

start() { # start BRIEF PLAN [CALLER]
  local caller=${3:-} brief=$1 base n=1
  [ -f "$brief" ] || die "no brief $brief" 2
  [[ -z $caller || $caller =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || die "not a mail inbox name: $caller" 2
  load_plan "$2"
  scripts_clean "$PWD" "$(jq '.steps[]' <<<"$plan" | step_texts)" || die "$(refusal)"
  [ "${HERDR_ENV:-}" = 1 ] && command -v herdr >/dev/null ||
    die "a wizard needs herdr: nothing was started. Give the user the steps as a numbered list instead."
  base=$(jq -r .goal <<<"$plan" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed -E 's/[^a-z0-9]+/-/g; s/^-//' | cut -c1-22 | sed 's/-$//')
  base=${base:-wizard}
  umask 077
  mkdir -p "$wizards" || die "cannot create $wizards"
  slug=$base
  until mkdir "$wizards/$slug" 2>/dev/null; do
    [ -e "$wizards/$slug" ] || die "cannot create $wizards/$slug"
    n=$((n + 1)) slug=$base-$n
  done
  dir=$wizards/$slug
  tab=""
  abandon() {
    rm -f "$dir/caller" # closing the tab of a wizard that never started stops nothing
    [ -z "$tab" ] || herdr tab close "$tab" >/dev/null 2>&1
    rm -rf "$dir"
    die "$1"
  }
  cp -- "$brief" "$dir/brief.md" && printf '%s' "$plan" >"$dir/plan.json" && pwd >"$dir/cwd" &&
    : >"$dir/log" && mkdir "$dir/steps" &&
    { [ -z "$caller" ] || echo "$caller" >"$dir/caller"; } || abandon "cannot write the state in $dir"

  # Emptied of what an earlier wizard of this name left.
  bash "$mail" take "wizard-$slug" >/dev/null || abandon "could not empty the wizard's mail inbox"
  open_tab "You are the wizard session of this tab. Read $here/session.md and $dir/brief.md first, then follow session.md."
  echo "Wizard tab wizard:$slug is open; nothing runs until the user approves the plan there. State: $dir"
}

# Opens wizard:<slug> in $PWD: a session given KICKOFF, the plan view and the shell. Fails through abandon, which closes
# the tab; the caller says what else it does.
open_tab() { # open_tab KICKOFF
  local kickoff=$1 workspace out agent view io name
  workspace=${HERDR_WORKSPACE_ID:-$(herdr pane current | jq -r '.result.pane.workspace_id // empty')}
  out=$(herdr tab create --workspace "$workspace" --cwd "$PWD" --label "wizard:$slug" --env "CLIBBI_WIZARD_DIR=$dir" --no-focus) ||
    abandon "herdr tab create failed: $out"
  tab=$(jq -r '.result.tab.tab_id // empty' <<<"$out")
  agent=$(jq -r '.result.root_pane.pane_id // empty' <<<"$out")
  [ -n "$agent" ] || abandon "herdr tab create gave no pane: $out"
  split() { herdr pane split "$1" --direction "$2" --cwd "$PWD" --no-focus | jq -r '.result.pane.pane_id // empty'; }
  view=$(split "$agent" right) && [ -n "$view" ] || abandon "could not split the plan pane"
  io=$(split "$view" down) && [ -n "$io" ] || abandon "could not split the shell pane"
  jq -n --arg tab "$tab" --arg agent "$agent" --arg plan "$view" --arg io "$io" \
    '{tab: $tab, agent: $agent, plan: $plan, io: $io}' >"$dir/panes.json"
  herdr pane run "$view" "$(printf 'bash %q view --watch %q' "$here/wizard.sh" "$dir")" >/dev/null ||
    abandon "could not start the plan view"

  name=wizard-$slug
  # Claimed before the session starts.
  open_inbox "$agent" || abandon "could not make the wizard's mail inbox"
  # Start often times out yet starts the agent unnamed: the rename decides whether it started.
  out=$(herdr agent start "$name" --kind claude --pane "$agent" -- --model sonnet "$kickoff" 2>&1)
  herdr agent rename "$agent" "$name" >/dev/null 2>&1 || abandon "the wizard session did not start: $out"
}

# Sets $tabs and $agents to what herdr has open, or fails.
open_now() {
  tabs=$(herdr tab list 2>/dev/null) && tabs=$(jq -ce '.result.tabs' <<<"$tabs") &&
    agents=$(herdr agent list 2>/dev/null) && agents=$(jq -ce '.result.agents' <<<"$agents")
}
# Whether wizard SLUG's tab or session is open: its label may be numbered, and the agent's name outlasts a renamed tab.
is_open() { # is_open SLUG, after open_now
  jq -ne --arg s "$1" --argjson t "$tabs" --argjson a "$agents" \
    'any($t[]; (.label // "" | sub("^\\[[0-9]+\\] "; "")) == "wizard:\($s)") or any($a[]; .name == "wizard-\($s)")' >/dev/null
}

# Sets $plan and $as_ran for ticks: as render shows them.
read_ticks() {
  plan=$(cat "$dir/plan.json")
  as_ran=""
  ! approved || as_ran=1
}

# Counts into $total, $ticked and $skipped, after read_ticks.
progress() {
  local id
  total=0 ticked=0 skipped=0
  for id in $(jq -r '.steps[].id' <<<"$plan"); do
    total=$((total + 1))
    case $(as_ran=1 mark "$id") in
      x) ticked=$((ticked + 1)) ;;
      -) skipped=$((skipped + 1)) ;;
    esac
  done
}

wizards=${XDG_STATE_HOME:-$HOME/.local/state}/clibbi-wizard

list() {
  local herdr_answers="" state slug found=""
  ! open_now || herdr_answers=1
  for dir in "$wizards"/*; do
    [ -f "$dir/plan.json" ] || continue
    found=1 slug=${dir##*/}
    if ! { read_ticks && progress; } 2>/dev/null || [ "$total" = 0 ]; then
      echo "$slug  unreadable state: $dir"
      continue
    fi
    if [ -e "$dir/aborted" ]; then state=aborted
    elif [ -e "$dir/finished" ]; then state=finished
    elif [ -z "$herdr_answers" ]; then state="unknown (herdr did not answer)"
    elif is_open "$slug"; then state=running
    else state=stopped; fi
    state="$ticked/$total$([ "$skipped" = 0 ] || echo " ($skipped skipped)")  $state"
    echo "$slug  $state  $(jq -r .goal <<<"$plan")"
  done
  [ -n "$found" ] || echo "no wizards in $wizards"
}

# What the steps on disk ask of a new session, in one line.
progress_line() {
  local id done_ids=() skipped_ids=() line at
  for id in $(jq -r '.steps[].id' <<<"$plan"); do
    case $(mark "$id") in
      x) done_ids+=("$id") ;;
      -) skipped_ids+=("$id") ;;
    esac
  done
  line="Done: ${done_ids[*]:-none}. Skipped: ${skipped_ids[*]:-none}."
  at=$(cat "$dir/running" 2>/dev/null)
  if [ -n "$at" ]; then
    echo "$line Step $at is still running: wait for it with wizard.sh wait $at."
  elif at=$(reverify_step) && [ -n "$at" ]; then
    echo "$line First run wizard.sh verify $at, which checks that done step again: nothing else runs before it passes."
  elif at=$(failed_step) && [ -n "$at" ]; then
    echo "$line Step $at failed and the run has stopped: read the log and propose a fix step."
  elif at=$(next_step) && [ -n "$at" ]; then
    echo "$line Go on at step $at."
  else
    echo "$line No step is left: tell the caller the outcome with wizard.sh finish <outcome>."
  fi
}

resume() { # resume SLUG
  local pid at f id last="" cwd
  slug=$1
  dir=$wizards/$slug
  [[ $slug =~ ^[a-z0-9-]+$ ]] && [ -f "$dir/plan.json" ] || die "no wizard $slug: see 'wizard.sh list'"
  export CLIBBI_WIZARD_DIR=$dir
  not_aborted
  load_plan "$dir/plan.json"
  read_ticks
  [ "${HERDR_ENV:-}" = 1 ] && command -v herdr >/dev/null || die "a wizard needs herdr: nothing was opened"
  open_now || die "herdr did not say what is open: nothing was opened"
  ! is_open "$slug" || die "wizard $slug is already open in tab wizard:$slug: switch to it. If its session has exited, close that tab and resume again." 4
  cwd=$(cat "$dir/cwd")
  cd -- "$cwd" 2>/dev/null || die "cannot enter the wizard's directory $cwd"

  pid=$(cat "$dir/runner" 2>/dev/null)
  at=$(cat "$dir/running" 2>/dev/null)
  if [ -z "$at" ] || ! runs_step "${pid:-0}"; then
    release
    for f in "$dir"/steps/*.failed "$dir"/fixes/*.failed; do
      [[ ! -e $f || $(cat "$f") != "cut off"* ]] || rm -f "$f"
    done
  fi
  # The last step done is verified again, unless one is still due. A step with no verify has nothing to run.
  # With no step left there is nothing to go on to: the session only has the outcome to send.
  if [ ! -e "$dir/running" ] && [ -z "$(reverify_step)" ] && [ -n "$(next_step)" ]; then
    for id in $(jq -r '.steps[].id' <<<"$plan"); do
      [ "$(mark "$id")" != x ] || last=$id
    done
    [ -z "$last" ] || ! plan_step "$last" | jq -e 'has("verify")' >/dev/null || mv "$dir/steps/$last.done" "$dir/steps/$last.reverify"
  fi

  tab=""
  # The state stays. Without panes.json the closing plan view is no longer the wizard's: no second "stopped".
  abandon() {
    rm -f "$dir/panes.json"
    [ -z "$tab" ] || herdr tab close "$tab" >/dev/null 2>&1
    die "$1"
  }
  open_tab "You are the wizard session of this tab, resuming a wizard that was closed. Read $here/session.md, $dir/brief.md, $dir/plan.json and $dir/log first, then follow session.md. $(progress_line)"
  echo "Wizard tab wizard:$slug is open again. State: $dir"
}

case "${1:-}" in
  start) [ $# -eq 3 ] || [ $# -eq 4 ] || die "usage: wizard.sh start <brief.md> <plan.json> [<caller>]" 2
    start "$2" "$3" "${4:-}" ;;
  question) wizard_dir; load_plan "$dir/plan.json"; question "${@:2}" ;;
  run)
    [ $# -eq 2 ] || die "usage: wizard.sh run <step id>" 2
    wizard_dir; run_step "$2" ;;
  verify)
    [ $# -eq 2 ] || die "usage: wizard.sh verify <step id>" 2
    wizard_dir; run_step "$2" verify ;;
  skip)
    [ $# -eq 2 ] || die "usage: wizard.sh skip <step id>" 2
    wizard_dir; skip_step "$2" ;;
  abort)
    [ $# -eq 2 ] || die "usage: wizard.sh abort <reason>" 2
    wizard_dir; abort "$2" ;;
  wait)
    [ $# -eq 2 ] || die "usage: wizard.sh wait <step id>" 2
    wizard_dir; wait_step "$2" ;;
  list) list ;;
  resume)
    [ $# -eq 2 ] || die "usage: wizard.sh resume <slug>" 2
    resume "$2" ;;
  finish)
    [ $# -eq 2 ] || die "usage: wizard.sh finish <outcome>" 2
    wizard_dir; finish "$2" ;;
  stopped)
    [ $# -eq 2 ] || die "usage: wizard.sh stopped <dir>" 2
    wizard_dir "$2"; stopped ;;
  step)
    [ $# -eq 3 ] || { [ $# -eq 4 ] && [ "$4" = verify ]; } || die "usage: wizard.sh step <dir> <step id> [verify]" 2
    wizard_dir "$2"; step_in_pane "$3" "${4:-}" ;;
  view)
    shift
    watch=""
    [ "${1:-}" != --watch ] || { watch=1; shift; }
    wizard_dir "${1:-}"
    [ -n "$watch" ] || { render; exit; }
    # Its pane closing is how a closed tab shows. setsid: the mail outlives the pane.
    [ "${HERDR_PANE_ID:-}" != "$(jq -r .plan "$dir/panes.json" 2>/dev/null)" ] ||
      trap 'setsid -f bash "$here/wizard.sh" stopped "$dir" </dev/null >/dev/null 2>&1; exit 0' HUP TERM
    last=""
    while [ -d "$dir" ]; do
      now=$(render 2>&1)
      [ "$now" = "$last" ] || { printf '\033[H\033[2J%s\n' "$now"; last=$now; }
      sleep 0.5
    done ;;
  *) die "usage: wizard.sh start|question|run|verify|wait|skip|abort|finish|step|view|stopped|list|resume" 2 ;;
esac
