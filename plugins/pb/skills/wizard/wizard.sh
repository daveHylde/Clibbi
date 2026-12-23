#!/bin/bash
# wizard.sh: a wizard in its own herdr tab, driven by an agent, whose steps run only from a plan the user approved.
#
#   wizard.sh start <brief.md> <plan.json>   keep the state and open the tab wizard:<slug>: a Claude session on Sonnet
#                                            (session.md) left, the plan view top right, the I/O shell bottom right
#   wizard.sh question                       the text the wizard session asks the user to approve, word for word
#   wizard.sh run <step id>                  type the step into the shell pane and wait for its end: the session starts
#                                            this in the background and is woken by its exit
#   wizard.sh step <dir> <step id>           what run types into the shell pane: runs the command, then the verify
#   wizard.sh view [--watch] [<dir>]         the plan with x done, ! failed, > current, and the rest remaining
#
# All but start and step work on the wizard in $CLIBBI_WIZARD_DIR, which start sets for the tab.
#
# Steps run in the plan's order, one at a time, each once. A step is done when its command and then its verify, if any,
# exit 0. A failed step stops the run: every later run is refused. Only command steps run so far.
#
# The plan is {"goal": "...", "steps": [{"id", "kind", "instruction", "command", "sink", "verify"}]}: kind is command
# (needs command), human, or secret (needs sink); verify is optional; every value is one line.
#
# State, one directory per wizard under ${XDG_STATE_HOME:-~/.local/state}/clibbi-wizard/<slug>/, nothing else is needed
# to go on: brief.md, plan.json, panes.json ({tab, agent, plan, io}), cwd, log, steps/<id>.done (a marker per completed
# step), steps/<id>.failed (why it failed), running (the id of the step running now), runner (the pid running it),
# approval (the question the user approved, written by hook.sh alone).
#
# Exit: 1 failed (no herdr, a bad or refused plan, a step the shell pane did not take up), 2 usage, 3 the plan is not
# approved, 4 the step may not run now (not its turn, a failed step, one is running), 5 the step ran and failed.
set -o pipefail
export LC_ALL=C.UTF-8
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
refused_words='keepassxc-cli|kdbx|master[[:space:]_-]*password'

die() { echo "wizard: $1" >&2; exit "${2:-1}"; }

# load_plan FILE: sets $plan to the file's exact text, or dies: not a plan, or refused content.
load_plan() {
  local problems
  plan=$(cat -- "$1" && echo .) || die "cannot read the plan $1"
  plan=${plan%.}
  problems=$(jq -rs '
    def line: type == "string" and test("\\S")
      and (test("[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069]") | not);
    def step: . as $s
      | if type != "object" then "a step is not an object" else
        (if (.id | type == "string" and test("\\A[A-Za-z0-9_-]+\\z")) then empty else "a step id must be letters, digits, _ or -" end),
        (if (.kind | IN("command", "human", "secret")) then empty else "step \(.id): kind must be command, human or secret" end),
        (keys - ["id", "kind", "instruction", "command", "sink", "verify"] | .[] | "step \($s.id): unknown field \(.)"),
        ("instruction", (if .kind == "command" then "command" elif .kind == "secret" then "sink" else empty end),
          (if has("verify") then "verify" else empty end)
          | . as $f | if ($s[$f] | line) then empty else "step \($s.id): \($f) must be one non-empty line" end),
        (if .kind != "command" and has("command") then "step \(.id): only a command step has a command" else empty end),
        (if .kind != "secret" and has("sink") then "step \(.id): only a secret step has a sink" else empty end)
      end;
    if length != 1 or (.[0] | type) != "object" then "not one JSON object" else .[0] |
      (keys - ["goal", "steps"] | .[] | "unknown field \(.)"),
      (if (.goal | line) then empty else "goal must be one non-empty line" end),
      (if (.steps | type == "array" and length > 0) then
         (.steps[] | step), ([.steps[] | objects | .id] | if length != (unique | length) then "two steps share an id" else empty end)
       else "a plan needs at least one step" end)
    end' <<<"$plan" 2>/dev/null) || die "bad plan $1: not JSON"
  # The decoded strings too: JSON escapes must not hide a word.
  if { printf '%s' "$plan"; jq -r '.. | strings, (objects | keys[])' <<<"$plan"; } | grep -iE "$refused_words" >/dev/null; then
    die "refused: the plan mentions keepassxc-cli, kdbx or a master password. A wizard never opens the password manager or asks for its master password: name the entry and field, and use a secret step for that one value."
  fi
  [ -z "$problems" ] || die "bad plan $1: $problems"
}

wizard_dir() {
  dir=${1:-${CLIBBI_WIZARD_DIR:-}}
  [ -n "$dir" ] && [ -f "$dir/plan.json" ] || die "no wizard here: CLIBBI_WIZARD_DIR names no wizard state" 2
}

# The approval text of $plan. The hash of its exact bytes makes any edit a different question.
question() {
  local hash
  hash=$(printf '%s' "$plan" | sha256sum | cut -d' ' -f1)
  printf 'Wizard %s, plan %s\n' "$(basename "$dir")" "$hash"
  jq -r '"Goal: \(.goal)", "",
    (.steps[] | "\(.id). (\(.kind)) \(.instruction)",
      (("command", "sink", "verify") as $f | select(has($f)) | "   \($f): \(.[$f])")),
    "", "Approve this plan?"' <<<"$plan"
}

approved() { [ -f "$dir/approval" ] && [ "$(question)" = "$(cat "$dir/approval")" ]; }

# The one way to a step, of every kind: a valid plan without refused content, approved as it now reads.
gate() { # gate ID: sets $step to the step's JSON
  load_plan "$dir/plan.json"
  approved || die "not approved: the user has not approved the plan as it now reads. Ask them with the text of 'wizard.sh question'; nothing runs before that." 3
  step=$(jq -ce --arg id "$1" '.steps[] | select(.id == $id)' <<<"$plan") || die "no step $1 in the plan"
}

# Dies unless step ID is the one to run next.
in_turn() { # in_turn ID
  local f next
  for f in "$dir"/steps/*.failed; do
    [ ! -e "$f" ] || { f=${f##*/}; die "step ${f%.failed} failed: the run has stopped, and no step runs" 4; }
  done
  [ ! -e "$dir/steps/$1.done" ] || die "step $1 is done already" 4
  for next in $(jq -r '.steps[].id' <<<"$plan"); do
    [ -e "$dir/steps/$next.done" ] || break
  done
  [ "$1" = "$next" ] || die "step $1 is not next: step $next comes first" 4
}

# Creates FILE holding TEXT, or fails when it is there already: the lock of one step at a time.
claim() { (set -C; echo "$2" >"$1") 2>/dev/null; }
release() { rm -f "$dir/runner" "$dir/running"; }
note() { echo "=== step $id $1 ===" >>"$dir/log"; }

# Ends the running step: done with no REASON, else failed for it.
end_step() { # end_step [REASON]
  if [ -z "${1:-}" ]; then
    note "end $(date -u +%FT%TZ): done"
    : >"$dir/steps/$id.done"
  else
    note "end $(date -u +%FT%TZ): failed, $1"
    echo "$1" >"$dir/steps/$id.failed"
  fi
  release
}

# Runs CMD under a pty, so prompts and sign-ins work; its output goes to the pane and, without the pty's carriage
# returns, to the log. What is typed with echo off reaches neither.
record() { # record CMD
  local rc logger
  printf '$ %s\n' "$1" | tee -a "$dir/log"
  exec 4> >(sed -u 's/\r$//' >>"$dir/log")
  logger=$!
  SHELL=$BASH script -qefc "$1" /dev/null | tee /dev/fd/4
  rc=${PIPESTATUS[0]}
  exec 4>&-
  wait "$logger"
  return "$rc"
}

step_in_pane() { # step_in_pane ID, in the shell pane
  local rc=0 verify
  id=$1
  [ "$(cat "$dir/running" 2>/dev/null)" = "$id" ] && claim "$dir/runner" $$ ||
    die "step $id was not handed to this shell by 'wizard.sh run'" 4
  trap release EXIT
  trap 'trap "" INT TERM HUP; end_step "cut off by a signal"; exit 5' INT TERM HUP
  # Again, on the plan as it reads now: it, or the approval, may have changed since run.
  gate "$id"
  in_turn "$id"
  cd -- "$(cat "$dir/cwd")" || die "cannot enter the wizard's directory"
  note "start $(date -u +%FT%TZ)"
  record "$(jq -r .command <<<"$step")" || { rc=$?; end_step "command exit $rc"; exit 5; }
  verify=$(jq -r '.verify // empty' <<<"$step")
  [ -z "$verify" ] || record "$verify" || { rc=$?; end_step "verify exit $rc"; exit 5; }
  end_step
}

# Hands step ID to the shell pane and waits for its end.
run_step() { # run_step ID
  local kind io pid waited=0 limit=$((${CLIBBI_WIZARD_START_SECONDS:-30} * 5))
  id=$1
  gate "$id"
  kind=$(jq -r .kind <<<"$step")
  claim "$dir/running" "$id" || die "step $(cat "$dir/running" 2>/dev/null) is running: one step at a time" 4
  trap 'rm -f "$dir/running"' EXIT
  in_turn "$id"
  [ "$kind" = command ] || die "step $id is a $kind step: running those is not built yet, nothing was run" 4
  io=$(jq -r .io "$dir/panes.json")
  herdr pane run "$io" "$(printf 'bash %q step %q %q' "$here/wizard.sh" "$dir" "$id")" >/dev/null ||
    die "could not type the step into the shell pane: nothing was run"
  # From here the markers are the runner's to remove: this wait may die and the step go on.
  trap - EXIT
  while [ -e "$dir/running" ]; do
    pid=$(cat "$dir/runner" 2>/dev/null)
    if [ -z "$pid" ]; then
      # Taking the runner's place keeps a late start from running a step that was given up.
      if [ $((waited += 1)) -gt "$limit" ] && claim "$dir/runner" 0; then
        release
        die "step $id did not start in the shell pane: is something else running there? Nothing was run."
      fi
    elif ! kill -0 "$pid" 2>/dev/null && [ -e "$dir/running" ]; then
      end_step "cut off: its shell is gone"
    fi
    sleep 0.2
  done
  [ ! -e "$dir/steps/$id.done" ] || { echo "step $id done"; return; }
  [ -e "$dir/steps/$id.failed" ] || die "step $id did not run: the shell pane says why" 4
  echo "step $id failed: $(cat "$dir/steps/$id.failed"). The run has stopped. Its output is in $dir/log, ending:"
  tail -n 20 "$dir/log"
  exit 5
}

render() {
  local state="waiting for approval" current ids id mark
  load_plan "$dir/plan.json"
  approved && state=approved
  printf '%s  [%s]\n\n' "$(jq -r .goal <<<"$plan")" "$state"
  ids=$(jq -r '.steps[].id' <<<"$plan")
  current=$(cat "$dir/running" 2>/dev/null)
  if [ -z "$current" ]; then
    for id in $ids; do [ -e "$dir/steps/$id.done" ] || { current=$id; break; }; done
  fi
  for id in $ids; do
    mark=' '
    [ "$id" != "$current" ] || mark='>'
    [ ! -e "$dir/steps/$id.failed" ] || mark='!'
    [ ! -e "$dir/steps/$id.done" ] || mark=x
    printf '%s %s\n' "$mark" "$(jq -r --arg id "$id" '.steps[] | select(.id == $id) | "\(.id). (\(.kind)) \(.instruction)"' <<<"$plan")"
  done
}

start() { # start BRIEF PLAN
  local brief=$1 slug base root n=1 workspace out tab agent view io name kickoff
  [ -f "$brief" ] || die "no brief $brief" 2
  load_plan "$2"
  [ "${HERDR_ENV:-}" = 1 ] && command -v herdr >/dev/null ||
    die "a wizard needs herdr: nothing was started. Give the user the steps as a numbered list instead."
  base=$(jq -r .goal <<<"$plan" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed -E 's/[^a-z0-9]+/-/g; s/^-//' | cut -c1-22 | sed 's/-$//')
  base=${base:-wizard}
  umask 077
  root=${XDG_STATE_HOME:-$HOME/.local/state}/clibbi-wizard
  mkdir -p "$root" || die "cannot create $root"
  slug=$base
  until mkdir "$root/$slug" 2>/dev/null; do
    [ -e "$root/$slug" ] || die "cannot create $root/$slug"
    n=$((n + 1)) slug=$base-$n
  done
  dir=$root/$slug
  tab=""
  abandon() {
    [ -z "$tab" ] || herdr tab close "$tab" >/dev/null 2>&1
    rm -rf "$dir"
    die "$1"
  }
  cp -- "$brief" "$dir/brief.md" && printf '%s' "$plan" >"$dir/plan.json" && pwd >"$dir/cwd" &&
    : >"$dir/log" && mkdir "$dir/steps" || abandon "cannot write the state in $dir"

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
  kickoff="You are the wizard session of this tab. Read $here/session.md and $dir/brief.md first, then follow session.md."
  # Start often times out yet starts the agent unnamed: the rename decides whether it started.
  out=$(herdr agent start "$name" --kind claude --pane "$agent" -- --model sonnet "$kickoff" 2>&1)
  herdr agent rename "$agent" "$name" >/dev/null 2>&1 || abandon "the wizard session did not start: $out"
  echo "Wizard tab wizard:$slug is open; nothing runs until the user approves the plan there. State: $dir"
}

case "${1:-}" in
  start) [ $# -eq 3 ] || die "usage: wizard.sh start <brief.md> <plan.json>" 2; start "$2" "$3" ;;
  question) wizard_dir; load_plan "$dir/plan.json"; question ;;
  run)
    [ $# -eq 2 ] || die "usage: wizard.sh run <step id>" 2
    wizard_dir; run_step "$2" ;;
  step)
    [ $# -eq 3 ] || die "usage: wizard.sh step <dir> <step id>" 2
    wizard_dir "$2"; step_in_pane "$3" ;;
  view)
    shift
    watch=""
    [ "${1:-}" != --watch ] || { watch=1; shift; }
    wizard_dir "${1:-}"
    [ -n "$watch" ] || { render; exit; }
    last=""
    while [ -d "$dir" ]; do
      now=$(render 2>&1)
      [ "$now" = "$last" ] || { printf '\033[H\033[2J%s\n' "$now"; last=$now; }
      sleep 0.5
    done ;;
  *) die "usage: wizard.sh start|question|run|step|view" 2 ;;
esac
