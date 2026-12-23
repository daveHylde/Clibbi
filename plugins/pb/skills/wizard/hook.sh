#!/bin/bash
# AskUserQuestion hook of the wizard session (the only one with $CLIBBI_WIZARD_DIR; elsewhere it does nothing).
# PreToolUse: denies a call that brings its own answers, which only the user's dialog may give.
# PostToolUse: the one writer of <wizard dir>/approval. It records the user's Approve only on the exact text of
# `wizard.sh question`, so of the plan as it now reads; any other answer to that text withdraws the approval.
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
    want=$(bash "$here/wizard.sh" question 2>&1) || tell "no approval recorded: $want"
    # The question whose text is the plan's, offered as Approve or Decline.
    asked=$(jq -c --arg want "$want" '
      def trimmed: gsub("[ \t\r]+(?=\n|$)"; "") | sub("\n+$"; "");
      [.tool_input.questions[]? | select((.question | trimmed) == $want and .multiSelect != true
        and [.options[].label] == ["Approve", "Decline"])][0] // empty' <<<"$input")
    [ -n "$asked" ] || tell "no approval recorded: to ask for it, put the exact output of 'wizard.sh question' in one question with the options Approve and Decline."
    answer=$(jq -r --argjson q "$asked" '.tool_response.answers[$q.question] // empty' <<<"$input")
    if [ "$answer" = Approve ]; then
      printf '%s\n' "$want" >"$dir/approval.tmp" && mv "$dir/approval.tmp" "$dir/approval" || tell "could not record the approval"
      echo "$(date -u +%FT%TZ) plan approved" >>"$dir/log"
      tell "approval recorded for the plan as it now reads."
    fi
    rm -f "$dir/approval"
    echo "$(date -u +%FT%TZ) plan not approved" >>"$dir/log"
    tell "the user did not approve. Nothing runs; change the plan as they say and ask again." ;;
esac
