#!/bin/bash
# herr-nilsson's inbox: messages to it land in a mail folder instead of being typed into its pane, so they never
# mix into what the user is writing there (`herdr agent prompt` types into the pane's input field).
#
#   mail.sh claim <name>         make <name>'s mailbox and record this pane ($HERDR_PANE_ID) as its reader
#   mail.sh send <to> <text...>  deliver to <to>'s mailbox; without one, `herdr agent prompt <to> <text>`
#   mail.sh take <name>          print and remove every waiting message, oldest first, a blank line between
#   mail.sh wait <name> [secs]   block until mail arrives, then take it; with secs, give up after that many
#                                seconds without mail and print nothing (a wake for periodic work)
#   mail.sh stop-hook            Claude Code Stop hook: mail waiting for this pane's mailbox blocks the stop,
#                                handing the messages to the session as the reason
#   mail.sh role-reminder        Claude Code SessionStart hook (after compaction): for each herr-nilsson-* or
#                                lille-gubben-* mailbox this pane claimed, tell the session to re-read its skill
#                                and the ledger, since the summary may have dropped them
#
# A mailbox is ${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/mail/<name>/ with `pane`, `tmp/`, `new/`, `cur/`.
# A message is written to tmp/ and moved into new/; take moves it to cur/ before reading it, so two readers never
# deliver the same message.
set -uo pipefail

root="${XDG_STATE_HOME:-$HOME/.local/state}/herr-nilsson/mail"

usage() {
  sed -n '5,14p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

take() { # take <name>
  local box="$root/$1" f first=1
  [ -d "$box/new" ] || return 0
  for f in $(ls "$box/new" 2>/dev/null | sort); do
    mv "$box/new/$f" "$box/cur/$f" 2>/dev/null || continue
    [ $first -eq 1 ] || printf '\n'
    first=0
    cat "$box/cur/$f"
    printf '\n'
    rm -f "$box/cur/$f"
  done
  return 0
}

has_mail() { [ -n "$(ls -A "$root/$1/new" 2>/dev/null)" ]; }

cmd=${1-}
[ $# -gt 0 ] && shift
case "$cmd" in
  claim)
    [ $# -eq 1 ] || usage
    [ -n "${HERDR_PANE_ID-}" ] || { echo "mail.sh claim: HERDR_PANE_ID is not set (run inside herdr)" >&2; exit 1; }
    mkdir -p "$root/$1/tmp" "$root/$1/new" "$root/$1/cur" || exit 1
    printf '%s\n' "$HERDR_PANE_ID" >"$root/$1/pane"
    ;;
  send)
    [ $# -ge 2 ] || usage
    to=$1
    shift
    text="$*"
    box="$root/$to"
    if [ -f "$box/pane" ]; then
      mkdir -p "$box/tmp" "$box/new" "$box/cur" || exit 1
      f="$(date +%s%N).$$.$RANDOM.msg"
      printf '%s' "$text" >"$box/tmp/$f" && mv "$box/tmp/$f" "$box/new/$f"
      exit
    fi
    herdr agent prompt "$to" "$text"
    ;;
  take)
    [ $# -eq 1 ] || usage
    take "$1"
    ;;
  wait)
    [ $# -eq 1 ] || [ $# -eq 2 ] || usage
    n=0
    until has_mail "$1"; do
      [ $# -eq 2 ] && [ "$n" -ge "$2" ] && exit 0
      sleep 1
      n=$((n + 1))
    done
    take "$1"
    ;;
  stop-hook)
    cat >/dev/null
    [ -n "${HERDR_PANE_ID-}" ] && [ -d "$root" ] || exit 0
    for p in "$root"/*/pane; do
      [ -f "$p" ] && [ "$(cat "$p" 2>/dev/null)" = "$HERDR_PANE_ID" ] || continue
      name=$(basename "$(dirname "$p")")
      has_mail "$name" || continue
      msgs=$(take "$name")
      [ -n "$msgs" ] || continue
      jq -n --arg r "Mail for $name (it arrived while you worked; handle it, then make sure \`mail.sh wait $name\` runs in the background):
$msgs" '{decision: "block", reason: $r}'
      exit 0
    done
    exit 0
    ;;
  role-reminder)
    input=$(cat)
    [ -n "${HERDR_PANE_ID-}" ] && [ -d "$root" ] || exit 0
    cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)
    url=$(git -C "${cwd:-.}" remote get-url origin 2>/dev/null)
    owner_repo=$(sed -E 's#\.git$##; s#^.*[:/]([^/:]+)/([^/]+)$#\1_\2#' <<<"$url")
    [ -n "$url" ] && [ "$owner_repo" != "$url" ] || owner_repo='<owner_repo>'
    skills=$(cd "$(dirname "$0")/.." && pwd)
    for p in "$root"/*/pane; do
      [ -f "$p" ] && [ "$(cat "$p" 2>/dev/null)" = "$HERDR_PANE_ID" ] || continue
      name=$(basename "$(dirname "$p")")
      case "$name" in
        herr-nilsson-*) skill="$skills/herr-nilsson/SKILL.md" wake= ;;
        lille-gubben-*) skill="$skills/lille-gubben/SKILL.md" wake=' 300' ;;
        *) continue ;;
      esac
      printf 'Compacted: re-read `%s` (you are %s) and the ledger `~/.claude/herr-nilsson/%s.md`, then continue. The summary may have dropped your rules, worker IDs and addresses; the ledger on disk holds them. Keep exactly one `%s wait %s%s` running in the background.\n' \
        "$skill" "$name" "$owner_repo" "$0" "$name" "$wake"
    done
    exit 0
    ;;
  *) usage ;;
esac
