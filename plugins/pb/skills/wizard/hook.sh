#!/bin/bash
# AskUserQuestion hook of the wizard session (the only one with $CLIBBI_WIZARD_DIR; elsewhere it does nothing).
# PreToolUse: denies a call that brings its own answers, which only the user's dialog may give.
# PostToolUse: the one writer of <wizard dir>/approval, approval.fix and approval.skip. It records the user's Approve
# only on the exact text of `wizard.sh question`, so of the plan, fix step or skip as it now reads; any other answer to
# that text withdraws the approval, and Abort to a fix or skip question ends the wizard.
dir=${CLIBBI_WIZARD_DIR:-}
[ -n "$dir" ] || exit 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
input=$(cat)

say() { # say EVENT JSON-FIELDS
  jq -n --arg e "$1" --argjson f "$2" '{hookSpecificOutput: ({hookEventName: $e} + $f)}'
}

case $(jq -r '.hook_event_name // empty' <<<"$input") in
  PreToolUse)
    jq -e '(.tool_input.answers // {}) == {}' <<<"$input" >/dev/null && exit 0
    say PreToolUse '{"permissionDecision": "deny", "permissionDecisionReason": "Leave out answers: only the user answers, in the dialog."}' ;;
  PostToolUse)
    tell() { say PostToolUse "$(jq -n --arg c "wizard: $1" '{additionalContext: $c}')"; exit 0; }
    log() { echo "$(date -u +%FT%TZ) $1" >>"$dir/log"; }
    # What is asked about: the first line of a question names it.
    head=$(jq -r '[.tool_input.questions[]?.question | split("\n")[0] | select(startswith("Wizard "))][0] // empty' <<<"$input")
    about=() file=$dir/approval what="the plan" options='["Approve", "Decline"]' redo="change the plan as they say"
    if [[ $head =~ ,\ fix\ for\ step\  ]]; then
      about=(fix) file=$dir/approval.fix what="the fix step" options='["Approve", "Edit", "Abort"]' redo="change fix.json as they say"
    elif [[ $head =~ ,\ skip\ step\ ([A-Za-z0-9_-]+), ]]; then
      about=(skip "${BASH_REMATCH[1]}") file=$dir/approval.skip what="skipping step ${BASH_REMATCH[1]}"
      options='["Approve", "Decline", "Abort"]' redo="propose another way on"
    fi
    want=$(bash "$here/wizard.sh" question "${about[@]}" 2>&1) || tell "no approval recorded: $want"
    # The question with exactly that text, offered with exactly those options.
    asked=$(jq -c --arg want "$want" --argjson options "$options" '
      def trimmed: gsub("[ \t\r]+(?=\n|$)"; "") | sub("\n+$"; "");
      [.tool_input.questions[]? | select((.question | trimmed) == ($want | trimmed) and .multiSelect != true
        and [.options[].label] == $options)][0] // empty' <<<"$input")
    [ -n "$asked" ] || tell "no approval recorded: to ask for it, put the exact output of 'wizard.sh question${about[*]:+ ${about[*]}}' in one question with the options $(jq -r 'join(", ")' <<<"$options")."
    answer=$(jq -r --argjson q "$asked" '.tool_response.answers[$q.question] // empty' <<<"$input")
    if [ "$answer" = Approve ]; then
      printf '%s\n' "$want" >"$file.tmp" && mv "$file.tmp" "$file" || tell "could not record the approval"
      log "approved: $what"
      [ ${#about[@]} -gt 0 ] || tell "approval recorded for the plan as it now reads."
      tell "approval recorded for $what, as it now reads."
    fi
    rm -f "$file"
    if [ "$answer" = Abort ] && [ ${#about[@]} -gt 0 ]; then
      failed=$(sed -n 2p <<<"$want")
      bash "$here/wizard.sh" abort "the user chose Abort when asked about $what${failed:+. $failed}" >/dev/null ||
        tell "could not record the abort: run 'wizard.sh abort <reason>'."
      tell "the user aborted. Nothing runs any more; tell them where it stopped, then stop."
    fi
    log "not approved: $what"
    tell "the user did not approve. Nothing runs; $redo and ask again." ;;
esac
