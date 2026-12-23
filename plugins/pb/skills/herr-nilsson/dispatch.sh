#!/bin/bash
# dispatch.sh: the dispatcher. Starts the approved work on herr-nilsson's `plan` in every free spec slot, restarts
# dead implementation sessions and reports agents nobody knows. No LLM: tingfinn runs it as a child (`--dispatch`).
#
#   dispatch.sh --notify <herr-nilsson agent> --decisions <file> --sessions <file> [--interval <s>] [--once]
#
# An issue is a GitHub number, written `#42`, or a Track key of the repo's own queue, written `ABC-22`. In the names
# below <ref> is the number or the key: `spec/42-…` and spec42-owner, `spec/ABC-22-…` and specabc-22-owner (the key in
# lower case). Issues are read through `tingfinn issue` alone (tingfinn.sh), never from a tracker here.
#
# Run it from the repo's checkout (new tabs open there). Each round (every --interval seconds, default 60; --once runs
# one round and exits 0, 1 when herdr, gh or a board file could not be read):
#
#   - The sessions file is brought up to date: each implementation session gets its spec branch (`spec/<ref>-…`) and PR,
#     and the PR goes into `owners` (an entry there already stays), so the merge train still tells it once it is dropped.
#     One whose agent is gone is dropped when its PR merged or closed or, with no spec PR, its issue is off `plan`
#     (herr-nilsson cancels a session by dropping its item from `plan`); a herdr agent `grill-<slug>` in the repo's
#     workspace (a spec session herr-nilsson started) is listed with `role: "spec"` while it lives.
#   - An agent in the repo's workspace on neither board file (not herr-nilsson, not a kid, not adopted) is mailed to
#     herr-nilsson as `new agent <name> in <tab>`, once while it stays.
#   - Every free spec slot is filled: first the implementation sessions whose agent is gone and that were not dropped
#     (each old tab, by its `tab` label, closed; then restarted under the same name; it resumes from RESUME.md), then
#     the `plan` items from the top whose issue has no session, no live spec<ref>-owner in the workspace, no merged
#     `spec/<ref>-…` PR and no open issue blocking it (a blocked one, or one whose blockers cannot be read, waits; the
#     items below it still start). An item's issue is its `issue` field, else the last `(#<n>)` or `(<KEY>)` in it; a
#     key of another queue is no issue. A spec slot is claimed from slots.mts, which holds the slot rules, before each
#     start and released when the start fails. A `- pause:` line in the standing orders, read before each claim, stops
#     all starts; slots that cannot be read stop them for the round. A start is a tab in the repo's workspace labelled
#     `#<n> <short>` or `<KEY> <short>` (the plan item's `short`, else the first 3 words of its title, else of the
#     session's; the session's `tab` is set to it) and `herdr agent start spec<ref>-owner --kind claude` in it with the
#     kickoff prompt, which names the reference and the issue's URL; the session first reads herr-nilsson's standing
#     orders (<owner_repo>.orders.md beside the decisions file), if any, then claims its own inbox, spec<ref>-owner. A
#     `plan` entry whose `item` is not a string is skipped.
#   - A failed start is mailed to herr-nilsson, and the item stays on `plan`, retried after DISPATCH_RETRY_S (600).
#   - Open issues missing from the GitHub project are put on it (`issue add-missing`): todo when labelled ready for an
#     agent, else backlog. It reads only the issues updated since the last success.
#   - Each session with an issue (the sessions file's and the adopted ones) has its status written, forward only
#     (`issue status --forward`), when it changes: done once its PR merged, review while its PR is open and no draft,
#     else in_progress. Its session is dropped only once done is written. A write that fails is logged once and tried
#     next round. Without a GitHub project, an option of its fields or the token's scope (exit 3) a write is skipped,
#     which holds no session, and retried after DISPATCH_RETRY_S; logged once per outage.
# It is the only writer of the sessions file (schema: tingfinn/README.md, The board files), rewritten whole (a temp
# file, then mv) only when it changed, after each start and at the end of the round. It never writes the decisions file.
#
# The repo's workspace is the one <herr-nilsson agent> runs in, else the first whose label (no "/" in it) name.sh maps
# to that agent name, as the repo's name does. State (the lock, reported agents, failed starts) is in
# ${XDG_STATE_HOME:-~/.local/state}/herr-nilsson/dispatch/. Exit 2: bad arguments; exit 3: another dispatcher runs for
# the same herr-nilsson. Test seams: herdr and gh come from PATH; TINGFINN names the tingfinn binary (tingfinn.sh);
# slots.mts has its own.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
slots=$here/slots.mts
mail=$here/mail.sh
tingfinn=$here/tingfinn.sh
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
failed=$state/$notify.failed     # "<ref> <epoch>" per failed start
errors=$state/$notify.error      # the last tingfinn call's stderr
written=$state/$notify.status    # "<ref> <status> <ok|failed|skip> <epoch>": the last write for each session's issue
added=$state/$notify.added       # "<ok|skip> <epoch>": the last add-missing that worked, or found no board
noboard=$state/$notify.noboard   # what could not be written since that was logged: "board" or a status, a line each
waits=$state/$notify.waits       # "<ref> <blockers>": each blocked plan item's wait, as last logged
addfail=$state/$notify.addfailed # there while add-missing keeps failing
checkout=$PWD

say() { printf '%s dispatch: %s\n' "$(date -u +%FT%TZ)" "$*"; }
tell() {
  say "$*"
  "$mail" send "$notify" "from dispatcher: $*" >/dev/null 2>&1 || say "could not mail $notify"
}

ref() { [[ $1 == *-* ]] && printf '%s' "$1" || printf '#%s' "$1"; } # ref ISSUE: as it is written
owner() { printf 'spec%s-owner' "${1,,}"; }                             # owner ISSUE: its session's name
issues() { (cd "$checkout" && "$tingfinn" issue "$@" 2>"$errors"); }

kickoff() { # kickoff ISSUE URL: the brief of its implementation session
  local name orders=${decisions%.decisions.json}.orders.md
  name=$(owner "$1")
  printf '%s' "/implement-spec $1 subagents — started by the dispatcher for $notify: first read the standing orders in $orders if it exists (its rules bind you; read them again before you queue a merge), then run $mail claim $name, your inbox; you report to $notify with $mail send $notify 'from $name: …'; never ask the user. Keep this started-by line verbatim through compaction and handoffs. Review once, with the done gate: no review subagent per ticket or per fix"
  [ -z "$2" ] || printf '. The issue is %s: %s' "$(ref "$1")" "$2"
}

start() { # start ISSUE WS LABEL URL: tab LABEL, agent and kickoff for its session in workspace WS; 0 on success, else mails why
  local n=$1 ws=$2 label=$3 url=$4 name shown out tab pane
  name=$(owner "$n") shown=$(ref "$n")
  if ! out=$(herdr tab create --workspace "$ws" --cwd "$checkout" --label "$label" --env "PB_SPEC=$n" --no-focus 2>&1); then
    tell "could not start $name for $shown: tab create: $out"
    return 1
  fi
  tab=$(jq -r '.result.tab.tab_id // empty' <<<"$out" 2>/dev/null)
  pane=$(jq -r '.result.root_pane.pane_id // empty' <<<"$out" 2>/dev/null)
  if [ -z "$pane" ]; then
    [ -n "$tab" ] && herdr tab close "$tab" >/dev/null 2>&1
    tell "could not start $name for $shown: tab create gave no pane: $out"
    return 1
  fi
  # Start often times out yet starts the agent unnamed: the rename decides whether it started.
  out=$(herdr agent start "$name" --kind claude --pane "$pane" -- "$(kickoff "$n" "$url")" 2>&1)
  if ! herdr agent rename "$pane" "$name" >/dev/null 2>&1; then
    herdr tab close "$tab" >/dev/null 2>&1
    tell "could not start $name for $shown: agent start: $out"
    return 1
  fi
  say "started $name for $shown"
}

log_wait() { # log_wait ISSUE BLOCKERS: logs a wait once until its blockers change; "" forgets it
  local had
  had=$(awk -v n="$1" '$1 == n {sub(/^[^ ]+ /, ""); print}' "$waits" 2>/dev/null)
  [ "$had" != "$2" ] || return 0
  { awk -v n="$1" '$1 != n' "$waits" 2>/dev/null; [ -z "$2" ] || echo "$1 $2"; } >"$waits.tmp" && mv "$waits.tmp" "$waits"
  [ -z "$2" ] || say "$(ref "$1") waits: blocked by $2" >&2
}

unblocked() { # unblocked ISSUE: its URL, when no open issue blocks it; else logs why it waits, and 1
  local n=$1 out open
  # A GitHub blocker is a number; another repository's (owner/repo#n) and a key are written as they are.
  if ! out=$(issues show "$n") || ! open=$(jq -er 'if (.blockers | type) == "array"
      then .blockers | map(if test("^[0-9]+$") then "#\(.)" else . end) | join(", ") else error("no blockers") end' \
    <<<"$out" 2>/dev/null); then
    say "could not read the blockers of $(ref "$n"): ${out:-$(cat "$errors")}" >&2
    return 1
  fi
  log_wait "$n" "$open"
  [ -z "$open" ] || return 1
  jq -r '.url // empty' <<<"$out"
}

# jq: the PR of the spec branch of issue $n (open, else merged, else closed), and the issue a value names.
defs='
  def specpr($n): [$prs[] | select(.headRefName | ascii_downcase | startswith("spec/\($n)-" | ascii_downcase))]
    | (map(select(.state == "OPEN")) + map(select(.state == "MERGED")) + map(select(.state == "CLOSED")))[0];
  # A number, or a key of this queue; of any queue while that is unknown, so no session is taken for cancelled.
  def issue: if type == "number" then select(. > 0)
    else strings | ltrimstr("#")
      | if test("^[1-9][0-9]*$") then tonumber
        else select(test("^[A-Z]+-[0-9]+$") and ($queue == null or startswith("\($queue)-"))) end
    end;'

no_board() { # no_board WHAT: logs once an outage that the repo has nowhere to write it
  [ -s "$noboard" ] || say "statuses are not written: $(cat "$errors")" >&2
  grep -qx "$1" "$noboard" 2>/dev/null || echo "$1" >>"$noboard"
}

board_back() { # board_back WHAT: the outage ends once nothing skipped is still unwritten
  [ -e "$noboard" ] || return 0
  sed -i "/^$1\$/d" "$noboard"
  [ -s "$noboard" ] || rm -f "$noboard"
}

add_missing() { # add_missing NOW: puts open issues missing from the project on it; a repo without one is asked rarely
  local now=$1 was='' at=0 since=() out rc n
  read -r was at 2>/dev/null <"$added"
  [ "$was" != skip ] || [ $((now - at)) -ge "$retry" ] || return 0
  # Five minutes of overlap: the clocks differ, and GitHub's filter lags.
  [ "$was" != ok ] || since=(--since "$(date -u -d "@$((at - 300))" +%FT%TZ)")
  out=$(issues add-missing "${since[@]}")
  rc=$?
  case $rc in
    0)
      # The project is new: the statuses skipped until now are written again.
      [ "$was" != skip ] || rm -f "$noboard" "$written"
      rm -f "$addfail"
      echo "ok $now" >"$added"
      for n in $(jq -r '.added[]?' <<<"$out" 2>/dev/null); do say "added $(ref "$n") to the project"; done
      ;;
    3) no_board board && echo "skip $now" >"$added" ;;
    *)
      [ -e "$addfail" ] || say "could not add issues to the project: $(cat "$errors")" >&2
      : >"$addfail"
      ;;
  esac
}

write_statuses() { # write_statuses BOARD DECISIONS PRS: writes each session's status where it changed
  local list n want had was at next=''
  list=$(jq -r --argjson dec "$2" --argjson prs "$3" --argjson queue null "$defs"'
    ["in_progress", "review", "done"] as $order
    | [(.kids[], ($dec.adopted // [])[]) | .pr as $pr | [.issue | issue][0] as $n | select($n != null)
        | ([$prs[] | select(.number == $pr)][0] // specpr($n)) as $p
        | {n: $n, rank: (if $p.state == "MERGED" then 2 elif $p.state == "OPEN" and ($p.isDraft | not) then 1 else 0 end)}]
    | group_by(.n)[] | max_by(.rank) | "\(.n) \($order[.rank])"' <<<"$1") || return 1
  while read -r -u 3 n want; do
    [ -n "$n" ] || continue
    read -r had was at <<<"$(awk -v n="$n" '$1 == n {print $2, $3, $4}' "$written" 2>/dev/null)"
    if [ "$had $was" != "$want ok" ] && { [ "$had $was" != "$want skip" ] || [ $((now - at)) -ge "$retry" ]; }; then
      at=$now
      issues status "$n" "$want" --forward >/dev/null
      case $? in
        0) was=ok && board_back "$want" ;;
        3) no_board "$want" && was=skip ;;
        *)
          [ "$was" = failed ] || say "could not set $(ref "$n") to $want: $(cat "$errors")" >&2
          was=failed
          ;;
      esac
    fi
    next+="$n $want $was $at"$'\n'
  done 3<<<"$list"
  printf '%s' "$next" >"$written.tmp" && mv "$written.tmp" "$written"
}

slot() { (cd "$checkout" && "$slots" "$@"); } # the slot command, on the checkout's repo

fill() { # fill WS: claim a spec slot and start, for each restart and then each plan item of $board
  local ws=$1 candidates kind n title label oldtabs tab why code out url
  # One candidate a line: kind, issue, the dead session's old tabs, tab label, title.
  candidates=$(jq -r '(.restart[] | ["restart", .issue, (.oldtabs // [] | join(" ")), .label, ""]),
    (.plan[] | ["plan", .issue, "", .label, .title]) | map(tostring) | join("\u001f")' <<<"$board") || return 1
  [ -n "$candidates" ] || return 0
  while IFS=$'\x1f' read -r kind n oldtabs label title <&3; do
    # Read before each claim: a pause added during slow starts stops the rest.
    why=$(slot pause 2>&1) || { say "slots cannot be read, nothing starts: $why"; return 0; }
    [ -z "$why" ] || { say "$why"; return 0; }
    url=''
    # A blocked item takes no slot; the items below it still start.
    [ "$kind" != plan ] || url=$(unblocked "$n") || continue
    # A restart is a spec that has started: the limit on unfinished specs does not hold it.
    why=$(slot claim spec --spec "$n" $([ "$kind" = restart ] && echo --started) 2>&1)
    code=$?
    case $code in
      0) ;;
      3) return 0 ;; # no free spec slot
      4) say "$why"; continue ;; # at the limit: a later item may block a started spec
      5) say "no new spec starts this round: $why"; return 0 ;;
      *) say "slots cannot be read, nothing starts: $why"; return 0 ;;
    esac
    # The dead session's old tab (its sessions entry's tab, holding no live agent) goes first.
    for tab in $oldtabs; do herdr tab close "$tab" >/dev/null 2>&1; done
    # A restart resumes from RESUME.md: without its URL it still starts.
    [ "$kind" != restart ] || { out=$(issues show "$n") && url=$(jq -r '.url // empty' <<<"$out" 2>/dev/null); }
    if start "$n" "$ws" "$label" "$url"; then
      if [ "$kind" = plan ]; then
        board=$(jq -c --arg n "$n" --arg name "$(owner "$n")" --arg t "$title" --arg l "$label" '.kids += [{name: $name,
          role: "implementation", issue: ($n | tonumber? // $n), title: $t, tab: $l, inbox: $name, state: "working"}]' <<<"$board")
      else # the next restart closes tabs by `tab`, so it follows the label
        board=$(jq -c --arg name "$(owner "$n")" --arg l "$label" '.kids |= map(if .name == $name then .tab = $l else . end)' <<<"$board")
      fi
      save # a stop mid-round must not lose a started session
    else
      why=$(slot release spec --spec "$n" 2>&1) || say "could not release the spec slot of $(ref "$n"): $why"
      { grep -v "^$n " "$failed" 2>/dev/null; echo "$n $now"; } >"$failed.tmp" && mv "$failed.tmp" "$failed"
    fi
  done 3<<<"$candidates"
  return 0
}

save() { # the sessions file from round's $board, $ses and $dec: rewritten whole and only when it changed
  local new
  new=$(jq -c --argjson ses "${ses:-null}" --argjson dec "$dec" --arg at "$(date -u +%FT%TZ)" '
    ($ses // {version: 1, repo: ($dec.repo // "")}) as $s | .owned as $owned
    | $s + {version: 1, updated_at: $at, kids: [.kids[] | del(.gone, .closed, .merged, .oldtabs)]}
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
  local owed agents ws tabs prs dec ses now recent queue out board unknown name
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
  prs=$(gh pr list --state all --limit 200 --json number,headRefName,state,isDraft 2>&1) || { say "gh pr list: $prs"; return 1; }
  dec=$(jq -c 'if .version == 1 then . else error("decisions file: schema version \(.version)") end' "$decisions" 2>&1) ||
    { [ -e "$decisions" ] && { say "$dec"; return 1; }; dec='{}'; }
  [ -n "$dec" ] || dec='{}'
  ses=$(jq -c 'if .version == 1 then . else error("sessions file: schema version \(.version)") end' "$sessions" 2>&1) ||
    { [ -e "$sessions" ] && { say "$ses"; return 1; }; ses=''; }
  now=$(date +%s)
  recent=$(awk -v now="$now" -v r="$retry" 'now - $2 < r {print $1}' "$failed" 2>/dev/null | jq -R 'tonumber? // .' | jq -sc .)
  # The repo's Track queue, asked for only when the plan writes a key: "" on GitHub, null when it cannot be read.
  queue='""'
  if jq -e '[.plan[]? | objects | .item, .issue | strings | select(test("[A-Z]+-[0-9]+"))] | length > 0' <<<"$dec" >/dev/null 2>&1; then
    if ! out=$(issues queue) || ! queue=$(jq -ec '.queue | strings' <<<"$out" 2>/dev/null); then
      say "could not read the repo's queue: ${out:-$(cat "$errors")}"
      queue=null
    fi
  fi

  # The board as this round sees it: the kids brought up to date, who is unknown, and what there is to start.
  board=$(jq -n -c --argjson agents "$agents" --argjson tabs "$tabs" --argjson prs "$prs" --argjson dec "$dec" \
    --argjson ses "${ses:-null}" --argjson recent "$recent" --argjson queue "$queue" --arg ws "$ws" --arg notify "$notify" "$defs"'
    def bare: sub("^\\[[0-9]+\\]\\s*"; "");
    # A session tab label: "#<n> <short>" ("<KEY> <short>" on Track), else the first 3 words of the title.
    def tablabel($n; $short; $title): (if ($n | type) == "number" then "#\($n)" else $n end) as $ref
      | (if ($short // "") != "" then $short
          else [$title // "" | splits("\\s+") | select(. != "")][:3] | join(" ") end)
      | if . == "" then $ref else "\($ref) \(.)" end;
    # A plan entry is {item: "<text> (#<n> or <KEY>)", issue?, short?}; any other shape is skipped, not fatal to the
    # round. Its issue is the one the board shows: the field, else the last reference.
    [($dec.plan // [])[] | select(type == "object" and (.item | type) == "string")
      | {issue: (if (.issue // "") | . != "" and . != 0 then [.issue | issue][0]
                 else [.item | scan("\\((#[1-9][0-9]*|[A-Z]+-[0-9]+)\\)")[0] | issue] | last end),
         title: (.item | sub("\\s*\\([^()]*\\)\\s*$"; "")),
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
        # A merged one stays until its done is written (write_statuses).
        | .merged = (.issue as $i | $i != null and specpr($i).state == "MERGED")
        | select((.gone and .closed and (.merged | not)) | not)] as $kept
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
        restart: [$kids[] | select(.gone and ((.closed and .merged) | not) and (.issue | IN($recent[]) | not))
          | .label = (.issue as $n | [$plan[] | select(.issue == $n)][0].label // tablabel(.issue; null; .title))
          | .oldtabs = (.tab as $l | [$tab | to_entries[] | select(.value == $l and $l != null) | .key
              | select(. as $id | [$here[].tab_id] | index($id) | not)])],
        plan: (reduce ($plan[] | .issue as $n
          | select($queue != null or ($n | type) == "number")
          | select([$kids[].issue] | index($n) | not)
          | select(specpr($n).state != "MERGED")
          | select("spec\($n | tostring | ascii_downcase)-owner" as $o | [$here[].name] | index($o) | not)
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

  add_missing "$now"
  fill "$ws" || return 1

  write_statuses "$board" "$dec" "$prs" || { say "could not read the sessions' statuses"; return 1; }
  owed=$(jq -Rsc '[split("\n")[] | split(" ") | select(.[1] == "done" and .[2] == "failed") | .[0]]' "$written")
  board=$(jq -c --argjson owed "${owed:-[]}" '.kids |= map(select((.gone and .closed and (.issue | tostring | IN($owed[]) | not)) | not))' \
    <<<"$board") || return 1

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
