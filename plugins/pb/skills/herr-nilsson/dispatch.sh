#!/bin/bash
# dispatch.sh: the dispatcher. Starts the approved work on herr-nilsson's `plan` in every free spec slot, restarts
# dead implementation sessions and reports agents nobody knows. No LLM: tingfinn runs it as a child (`--dispatch`).
#
#   dispatch.sh --notify <herr-nilsson agent> --decisions <file> --sessions <file> [--interval <s>] [--once]
#
# Run it from the repo's checkout (new tabs open there). Each round (every --interval seconds, default 60; --once runs
# one round and exits 0, 1 when herdr, gh or a board file could not be read):
#   - The sessions file is brought up to date: each implementation session gets its spec branch (`spec/<n>-…`) and PR,
#     and the PR goes into `owners` (an entry there already stays), so the merge train still tells it once it is dropped.
#     One whose agent is gone is dropped when its PR merged or closed or, with no spec PR, its issue is off `plan`
#     (herr-nilsson cancels a session by dropping its item from `plan`); a herdr agent `grill-<slug>` in the repo's
#     workspace (a spec session herr-nilsson started) is listed with `role: "spec"` while it lives.
#   - An agent in the repo's workspace on neither board file (not herr-nilsson, not a kid, not adopted) is mailed to
#     herr-nilsson as `new agent <name> in <tab>`, once while it stays.
#   - Every free spec slot is filled: first the implementation sessions whose agent is gone and that were not dropped
#     (each old tab, by its `tab` label, closed; then restarted under the same name; it resumes from RESUME.md), then
#     the `plan` items from the top whose issue (its last `(#<n>)`) has no session, no live `spec<n>-owner` in the
#     workspace, no merged `spec/<n>-…` PR and no open issue blocking it (its `blocked_by` dependencies; unreadable, it
#     waits for the next round). A spec slot is claimed from slots.mts, which holds the slot rules, before each start
#     and released when the start fails. A `- pause:` line in the standing orders, read before each claim, stops all
#     starts; slots that cannot be read stop them for the round. A start is a tab in the repo's workspace labelled
#     `#<n> <short>` (the plan item's `short`, else the first 3 words of its title, else of the session's; the
#     session's `tab` is set to it) and `herdr agent start spec<n>-owner --kind claude` in it with the kickoff prompt;
#     the session first reads herr-nilsson's standing orders (<owner_repo>.orders.md beside the decisions file), if
#     any, then claims its own inbox, spec<n>-owner. A `plan` entry whose `item` is not a string is skipped.
#   - A failed start is mailed to herr-nilsson, and the item stays on `plan`, retried after DISPATCH_RETRY_S (600).
# It is the only writer of the sessions file (schema: tingfinn/README.md, The board files), rewritten whole (a temp
# file, then mv) only when it changed, after each start and at the end of the round. It never writes the decisions file.
#
# The repo's workspace is the one <herr-nilsson agent> runs in, else the first whose label (no "/" in it) name.sh maps
# to that agent name, as the repo's name does. State (the lock, reported agents, failed starts) is in
# ${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/dispatch/. Exit 2: bad arguments; exit 3: another dispatcher runs for
# the same herr-nilsson. Test seams: herdr and gh come from PATH; slots.mts has its own.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
slots=$here/slots.mts
mail=$here/mail.sh
retry=${DISPATCH_RETRY_S:-600}

usage() {
  sed -n '5p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

notify='' decisions='' sessions='' interval=60 once=0
while [ $# -gt 0 ]; do
  case $1 in
    --notify | --decisions | --sessions | --interval)
      [ $# -ge 2 ] || usage
      case $1 in
        --notify) notify=$2 ;;
        --decisions) decisions=$2 ;;
        --sessions) sessions=$2 ;;
        --interval) interval=$2 ;;
      esac
      shift 2
      ;;
    --once) once=1 && shift ;;
    *) usage ;;
  esac
done
[ -n "$notify" ] && [ -n "$decisions" ] && [ -n "$sessions" ] || usage
[[ $interval =~ ^[1-9][0-9]*$ ]] || usage
[[ $notify != herr-nilsson-* ]] || notify=$("$here/name.sh" "${notify#herr-nilsson-}")

state="${XDG_STATE_HOME:-$HOME/.local/state}/herr-nilsson/dispatch"
mkdir -p "$state" || exit 2
exec 9>"$state/$notify.lock"
flock -n 9 || { echo "dispatch: another dispatcher runs for $notify" >&2; exit 3; }
reported=$state/$notify.reported # agents mailed as new, one per line
failed=$state/$notify.failed     # "<n> <epoch>" per failed start
checkout=$PWD

say() { printf '%s dispatch: %s\n' "$(date -u +%FT%TZ)" "$*"; }
tell() {
  say "$*"
  "$mail" send "$notify" "from dispatcher: $*" >/dev/null 2>&1 || say "could not mail $notify"
}

kickoff() { # kickoff N: the brief of spec N's implementation session
  local name="spec$1-owner" orders=${decisions%.decisions.json}.orders.md
  printf '%s' "/implement-spec $1 subagents — started by the dispatcher for $notify: first read the standing orders in $orders if it exists (its rules bind you; read them again before you queue a merge), then run $mail claim $name, your inbox; you report to $notify with $mail send $notify 'from $name: …'; never ask the user. Keep this started-by line verbatim through compaction and handoffs. Review once, with the done gate: no review subagent per ticket or per fix"
}

start() { # start N WS LABEL: tab LABEL, agent and kickoff for spec N's session in workspace WS; 0 on success, else mails why
  local n=$1 ws=$2 label=$3 name="spec$1-owner" out tab pane
  if ! out=$(herdr tab create --workspace "$ws" --cwd "$checkout" --label "$label" --no-focus 2>&1); then
    tell "could not start $name for #$n: tab create: $out"
    return 1
  fi
  tab=$(jq -r '.result.tab.tab_id // empty' <<<"$out" 2>/dev/null)
  pane=$(jq -r '.result.root_pane.pane_id // empty' <<<"$out" 2>/dev/null)
  if [ -z "$pane" ]; then
    [ -n "$tab" ] && herdr tab close "$tab" >/dev/null 2>&1
    tell "could not start $name for #$n: tab create gave no pane: $out"
    return 1
  fi
  # Start often times out yet starts the agent unnamed: the rename decides whether it started.
  out=$(herdr agent start "$name" --kind claude --pane "$pane" -- "$(kickoff "$n")" 2>&1)
  if ! herdr agent rename "$pane" "$name" >/dev/null 2>&1; then
    herdr tab close "$tab" >/dev/null 2>&1
    tell "could not start $name for #$n: agent start: $out"
    return 1
  fi
  say "started $name for #$n"
}

unblocked() { # unblocked N: 0 when no open issue blocks #N; else logs why it waits
  local n=$1 out open
  if ! out=$(gh api "repos/{owner}/{repo}/issues/$n/dependencies/blocked_by?per_page=100" 2>&1) ||
    ! open=$(jq -er 'if type == "array" then [.[] | select(.state == "open") | "#\(.number)"] | join(", ")
      else error("not a list") end' <<<"$out" 2>/dev/null); then
    say "could not read the blockers of #$n: $out"
    return 1
  fi
  [ -z "$open" ] || { say "#$n waits: blocked by $open"; return 1; }
}

slot() { (cd "$checkout" && "$slots" "$@"); } # the slot command, on the checkout's repo

fill() { # fill WS: claim a spec slot and start, for each restart and then each plan item of $board
  local ws=$1 candidates kind n title label oldtabs tab why code
  # One candidate a line: kind, issue, the dead session's old tabs, tab label, title.
  candidates=$(jq -r '(.restart[] | ["restart", .issue, (.oldtabs // [] | join(" ")), .label, ""]),
    (.plan[] | ["plan", .issue, "", .label, .title]) | map(tostring) | join("\u001f")' <<<"$board") || return 1
  [ -n "$candidates" ] || return 0
  while IFS=$'\x1f' read -r kind n oldtabs label title <&3; do
    # Read before each claim: a pause added during slow starts stops the rest.
    why=$(slot pause 2>&1) || { say "slots cannot be read, nothing starts: $why"; return 0; }
    [ -z "$why" ] || { say "$why"; return 0; }
    [ "$kind" = restart ] || unblocked "$n" || continue
    why=$(slot claim spec --spec "$n" 2>&1)
    code=$?
    [ "$code" != 3 ] || return 0 # no free spec slot
    [ "$code" = 0 ] || { say "slots cannot be read, nothing starts: $why"; return 0; }
    # The dead session's old tab (its sessions entry's tab, holding no live agent) goes first.
    for tab in $oldtabs; do herdr tab close "$tab" >/dev/null 2>&1; done
    if start "$n" "$ws" "$label"; then
      if [ "$kind" = plan ]; then
        board=$(jq -c --argjson n "$n" --arg t "$title" --arg l "$label" '.kids += [{name: "spec\($n)-owner",
          role: "implementation", issue: $n, title: $t, tab: $l, inbox: "spec\($n)-owner", state: "working"}]' <<<"$board")
      else # the next restart closes tabs by `tab`, so it follows the label
        board=$(jq -c --argjson n "$n" --arg l "$label" '.kids |= map(if .name == "spec\($n)-owner" then .tab = $l else . end)' <<<"$board")
      fi
      save # a stop mid-round must not lose a started session
    else
      why=$(slot release spec --spec "$n" 2>&1) || say "could not release the spec slot of #$n: $why"
      { grep -v "^$n " "$failed" 2>/dev/null; echo "$n $now"; } >"$failed.tmp" && mv "$failed.tmp" "$failed"
    fi
  done 3<<<"$candidates"
  return 0
}

save() { # the sessions file from round's $board, $ses and $dec: rewritten whole and only when it changed
  local new
  new=$(jq -c --argjson ses "${ses:-null}" --argjson dec "$dec" --arg at "$(date -u +%FT%TZ)" '
    ($ses // {version: 1, repo: ($dec.repo // "")}) as $s | .owned as $owned
    | $s + {version: 1, updated_at: $at, kids: [.kids[] | del(.gone, .closed, .oldtabs)]}
    # An owner already recorded stays.
    | if $owned == {} then . else .owners = $owned + ($s.owners // {}) end' <<<"$board") || return 1
  if [ -z "$ses" ] && [ "$(jq -c '.kids' <<<"$new")" = "[]" ]; then
    return 0
  fi
  if [ "$(jq -cS 'del(.updated_at)' <<<"$new")" != "$(jq -cS 'del(.updated_at)' <<<"${ses:-null}")" ]; then
    jq . <<<"$new" >"$sessions.tmp.$$" && mv "$sessions.tmp.$$" "$sessions" || { say "could not write $sessions"; return 1; }
    ses=$new
  fi
}

round() {
  local agents ws tabs prs dec ses now recent board unknown name
  agents=$(herdr agent list 2>&1) || { say "herdr agent list: $agents"; return 1; }
  ws=$(jq -r --arg n "$notify" '[.result.agents[] | select(.name == $n) | .workspace_id][0] // empty' <<<"$agents") || return 1
  if [ -z "$ws" ]; then
    local wl
    wl=$(herdr workspace list 2>&1) || { say "herdr workspace list: $wl"; return 1; }
    local labels id label
    labels=$(jq -r '.result.workspaces[] | "\(.workspace_id) \(.label | sub("^\\[[0-9]+\\]\\s*"; ""))"' <<<"$wl") || return 1
    while read -r id label; do
      # A "/" is a branch's label (feature/<repo>): name.sh would read it as owner/repo.
      [[ $label != */* ]] && [ "$("$here/name.sh" "$label")" = "$notify" ] && ws=$id && break
    done <<<"$labels"
  fi
  [ -n "$ws" ] || { say "no herdr workspace for $notify yet"; return 0; }
  tabs=$(herdr tab list --workspace "$ws" 2>&1) || { say "herdr tab list: $tabs"; return 1; }
  prs=$(gh pr list --state all --limit 200 --json number,headRefName,state 2>&1) || { say "gh pr list: $prs"; return 1; }
  dec=$(jq -c 'if .version == 1 then . else error("decisions file: schema version \(.version)") end' "$decisions" 2>&1) ||
    { [ -e "$decisions" ] && { say "$dec"; return 1; }; dec='{}'; }
  [ -n "$dec" ] || dec='{}'
  ses=$(jq -c 'if .version == 1 then . else error("sessions file: schema version \(.version)") end' "$sessions" 2>&1) ||
    { [ -e "$sessions" ] && { say "$ses"; return 1; }; ses=''; }
  now=$(date +%s)
  recent=$(awk -v now="$now" -v r="$retry" 'now - $2 < r {print $1}' "$failed" 2>/dev/null | jq -R 'tonumber? // empty' | jq -sc .)

  # The board as this round sees it: the kids brought up to date, who is unknown, and what there is to start.
  board=$(jq -n -c --argjson agents "$agents" --argjson tabs "$tabs" --argjson prs "$prs" --argjson dec "$dec" \
    --argjson ses "${ses:-null}" --argjson recent "$recent" --arg ws "$ws" --arg notify "$notify" '
    def bare: sub("^\\[[0-9]+\\]\\s*"; "");
    # A session tab label: "#<n> <short>", else the first 3 words of the title.
    def tablabel($n; $short; $title): (if ($short // "") != "" then $short
        else [$title // "" | splits("\\s+") | select(. != "")][:3] | join(" ") end)
      | if . == "" then "#\($n)" else "#\($n) \(.)" end;
    def specpr($n): [$prs[] | select(.headRefName | startswith("spec/\($n)-"))]
      | (map(select(.state == "OPEN")) + map(select(.state == "MERGED")) + map(select(.state == "CLOSED")))[0];
    # A plan entry is {item: "<text> (#<n>…)", short?}: its issue opens the last such parenthesis, since the text may
    # name others. Any other shape is skipped, not fatal to the round.
    [($dec.plan // [])[] | select(type == "object" and (.item | type) == "string")
      | {issue: (.item | [scan("\\(#([0-9]+)")[0] | tonumber] | last), title: (.item | sub("\\s*\\([^()]*\\)\\s*$"; "")),
         short: ((.short | strings) // null)}
      | select(.issue != null) | .label = tablabel(.issue; .short; .title)] as $plan
    | ([$agents.result.agents[] | .name // empty]) as $live
    | [$agents.result.agents[] | select(.workspace_id == $ws)] as $here
    | ($tabs.result.tabs | map({key: .tab_id, value: (.label | bare)}) | from_entries) as $tab
    | (($ses // {}).kids // []) as $old
    | [$old[]
        | if .role == "implementation" and .issue then
            specpr(.issue) as $p | if $p then .branch = $p.headRefName | .pr = $p.number else . end
            | .gone = (.name as $n | $live | index($n) | not)
            | .closed = (if $p then $p.state != "OPEN" else (.issue | IN($plan[].issue) | not) end)
          else .gone = (.name as $n | $live | index($n) | not) | .closed = true end
        | select((.gone and .closed) | not)] as $kept
    # Each session PR seen, for `owners`: taken before the sessions that are done are dropped.
    | ([$old[] | select(.role == "implementation" and .issue) | .name as $n | specpr(.issue) // empty
        | {key: (.number | tostring), value: $n}] | from_entries) as $owned
    | ($kept + [$here[] | select((.name // "") | startswith("grill-")) | .name as $n
        | select([$kept[].name] | index($n) | not)
        | {name: $n, role: "spec", title: ($n | ltrimstr("grill-")), tab: ($tab[.tab_id] // ""), state: "grilling"}
        | if .tab == "" then del(.tab) else . end]) as $kids
    | ([$kids[].name] + [($dec.adopted // [])[].name] + [$notify]) as $known
    | {
        kids: $kids,
        owned: $owned,
        unknown: [$here[] | (.name // .pane_id) as $n | select($known | index($n) | not)
          | {name: $n, tab: ($tab[.tab_id] // .tab_id)}],
        restart: [$kids[] | select(.gone and (.issue | IN($recent[]) | not))
          | .label = (.issue as $n | [$plan[] | select(.issue == $n)][0].label // tablabel(.issue; null; .title))
          | .oldtabs = (.tab as $l | [$tab | to_entries[] | select(.value == $l and $l != null) | .key
              | select(. as $id | [$here[].tab_id] | index($id) | not)])],
        plan: (reduce ($plan[] | .issue as $n
          | select([$kids[].issue] | index($n) | not)
          | select(specpr($n).state != "MERGED")
          | select("spec\($n)-owner" as $o | [$here[].name] | index($o) | not)
          | select($n | IN($recent[]) | not)) as $p ([]; if any(.[]; .issue == $p.issue) then . else . + [$p] end))
      }') || { say "could not read the board"; return 1; }

  # New agents: mail each once while it stays; forget those that left.
  unknown=$(jq -r '.unknown[] | "\(.name)\t\(.tab)"' <<<"$board")
  while IFS=$'\t' read -r name tab; do
    [ -n "$name" ] || continue
    grep -qxF "$name" "$reported" 2>/dev/null || tell "new agent $name in $tab"
  done <<<"$unknown"
  cut -f1 <<<"$unknown" | grep . >"$reported.tmp"
  mv "$reported.tmp" "$reported"

  fill "$ws" || return 1

  save
}

if [ "$once" = 1 ]; then
  round
  exit
fi
while :; do
  round
  sleep "$interval"
done
