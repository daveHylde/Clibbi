#!/bin/bash
# Any herdr agent session's inbox: its messages land in a mail folder, never typed into its pane.
# `herdr agent prompt` types into the target's input field, so a message arriving while the user writes there
# would be sent along with their half-written text. The reader picks mail up without touching the editor: pb's
# Stop hook (stop-hook) or a background `wait`.
#
#   mail.sh claim <name> [hold]  make <name>'s mailbox (any herdr agent name) and record this pane ($HERDR_PANE_ID)
#                                as its reader; while the file <hold> exists, take, wait and stop-hook leave its mail
#   mail.sh send <to> <text...>  deliver to <to>'s mailbox; without one, `herdr agent prompt <to> <text>` (exit 3,
#                                `agent_blocked`, when <to> shows an open selection dialog: never answered)
#   mail.sh take <name>          print and remove every waiting message, oldest first, a blank line between
#   mail.sh wait <name> [secs]   block until mail arrives, then take it; with secs, give up after that many
#                                seconds without mail and print nothing (a wake for periodic work)
#   mail.sh stop-hook            Claude Code Stop hook: mail waiting in any mailbox this pane reads blocks the
#                                stop, handing the messages to the session as the reason
#   mail.sh role-reminder        Claude Code SessionStart hook (after compaction): for each herr-nilsson-* mailbox
#                                this pane claimed, tell the session to re-read its skill and the ledger, since the
#                                summary may have dropped them
#
# A mailbox is ${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/mail/<name>/ with `pane`, `hold`, `tmp/`, `new/`, `cur/`.
# A message is written to tmp/ and moved into new/; take moves it to cur/ before reading it, so two readers never
# deliver the same message.
set -uo pipefail

root="${XDG_STATE_HOME:-$HOME/.local/state}/herr-nilsson/mail"

usage() {
  sed -n '7,18p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

take() { # take <name>
  local box="$root/$1" f first=1
  [ -d "$box/new" ] && ! held "$1" || return 0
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

held() { [ -f "$root/$1/hold" ] && [ -e "$(cat "$root/$1/hold")" ]; }
has_mail() { ! held "$1" && [ -n "$(ls -A "$root/$1/new" 2>/dev/null)" ]; }

# A sent `waiting:`, `decide:` or `stuck:` to herr-nilsson says whom the sending session now waits for (pb's
# attention); a `from <name>: ` may come first. Best effort: the mail is delivered whatever happens here.
declare_wait() { # declare_wait <to> <text>
  [[ $1 == herr-nilsson-* && $2 =~ ^(from\ [^:]+:\ )?(waiting|decide|stuck): ]] || return 0
  local who=other
  [ "${BASH_REMATCH[2]}" != waiting ] || who=user
  "$(dirname "${BASH_SOURCE[0]}")/../../bin/attention" declare "$who" "$2" >/dev/null 2>&1 || true
}

cmd=${1-}
[ $# -gt 0 ] && shift
case "$cmd" in
  claim)
    [ $# -eq 1 ] || [ $# -eq 2 ] || usage
    [ -n "${HERDR_PANE_ID-}" ] || { echo "mail.sh claim: HERDR_PANE_ID is not set (run inside herdr)" >&2; exit 1; }
    # A herdr agent name, or a ci-watch box (ci-<pane ID>, its upper case kept): one plain folder.
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { echo "mail.sh claim: '$1' is not a valid mailbox name" >&2; exit 2; }
    mkdir -p "$root/$1/tmp" "$root/$1/new" "$root/$1/cur" || exit 1
    if [ $# -eq 2 ]; then printf '%s\n' "$2" >"$root/$1/hold"; else rm -f "$root/$1/hold"; fi || exit 1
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
      printf '%s' "$text" >"$box/tmp/$f" && mv "$box/tmp/$f" "$box/new/$f" || exit 1
      declare_wait "$to" "$text"
      exit 0
    fi
    # A prompt typed into an open selection dialog answers it as free text; refuse instead, as `agent_blocked`.
    if herdr agent read "$to" --source visible 2>/dev/null | tail -n 15 | grep -Eq 'to navigate|Enter to select|enter to confirm'; then
      echo "agent_blocked: $to has a selection dialog open; not sent" >&2
      echo agent_blocked
      exit 3
    fi
    herdr agent prompt "$to" "$text" || exit
    declare_wait "$to" "$text"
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
    all=""
    for p in "$root"/*/pane; do
      [ -f "$p" ] && [ "$(cat "$p" 2>/dev/null)" = "$HERDR_PANE_ID" ] || continue
      name=$(basename "$(dirname "$p")")
      has_mail "$name" || continue
      msgs=$(take "$name")
      [ -n "$msgs" ] || continue
      all="${all:+$all$'\n\n'}Mail for $name (it arrived while you worked; handle it, then make sure \`mail.sh wait $name\` runs in the background):
$msgs"
    done
    [ -n "$all" ] && jq -n --arg r "$all" '{decision: "block", reason: $r}'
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
        herr-nilsson-*) skill="$skills/herr-nilsson/SKILL.md" ;;
        *) continue ;;
      esac
      printf 'Compacted: re-read `%s` (you are %s) and the ledger `~/.claude/herr-nilsson/%s.md`, then continue. The summary may have dropped your rules, worker IDs and addresses; the ledger on disk holds them. Keep exactly one `%s wait %s` running in the background.\n' \
        "$skill" "$name" "$owner_repo" "$0" "$name"
    done
    exit 0
    ;;
  *) usage ;;
esac
