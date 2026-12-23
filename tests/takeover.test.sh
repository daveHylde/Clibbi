# pb herr-nilsson skill: takeover.sh moves a live lille-gubben run onto herr-nilsson's board files, once.

TAKEOVER="$REPO/plugins/pb/skills/herr-nilsson/takeover.sh"

setup_takeover() {
  mkdir -p "$T/bin" "$T/board"
  echo '{"result":{"agents":[{"name":"herr-nilsson-r","workspace_id":"w1","pane_id":"p1"}]}}' >"$T/agents.json"
  printf '#!/bin/bash\nprintf "%%s " "$@" >>"$T/herdr.log"; echo >>"$T/herdr.log"\n[ "$1 $2" = "agent list" ] && cat "$T/agents.json"\nexit 0\n' >"$T/bin/herdr"
  chmod +x "$T/bin/herdr"
}
takeover() { OUT=$(T="$T" PATH="$T/bin:$PATH" XDG_STATE_HOME="$T/state" bash "$TAKEOVER" herr-nilsson-r "$T/board/o_r" "$@" 2>&1); CODE=$?; }

test_a_fresh_run_does_nothing() {
  setup_takeover
  takeover
  [ "$CODE" = 0 ] && [ -z "$OUT" ] || fail "exit $CODE: $OUT"
  [ -z "$(ls "$T/board")" ] || fail "wrote files: $(ls "$T/board")"
}

test_splits_the_old_board_and_prompts_live_sessions_once() {
  setup_takeover
  jq '.result.agents += [{"name":"spec4-owner","workspace_id":"w1","pane_id":"p2"}]' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"
  echo '{"repo":"o/r","merge_mode":{"mode":"all"},"plan":[{"item":"X (#4)"}],
    "kids":[{"name":"spec4-owner","role":"implementation","issue":4},{"name":"helper","pr":8}],
    "owners":{"8":"lille-gubben-r","9":"spec4-owner"}}' >"$T/board/o_r.nilsson.json"
  takeover
  [ "$CODE" = 0 ] || fail "exit $CODE: $OUT"
  jq -e '.merge_mode.mode == "all" and .adopted[0].name == "helper" and (.plan | length) == 1' "$T/board/o_r.decisions.json" >/dev/null ||
    fail "decisions: $(cat "$T/board/o_r.decisions.json")"
  jq -e '.kids[0].inbox == "spec4-owner" and .owners == {"9":"spec4-owner"}' "$T/board/o_r.sessions.json" >/dev/null ||
    fail "sessions: $(cat "$T/board/o_r.sessions.json")"
  [ -f "$T/board/o_r.nilsson.json.pre-takeover" ] || fail "old board not moved aside"
  grep -q '^agent prompt spec4-owner ' "$T/herdr.log" || fail "spec4-owner not prompted: $(cat "$T/herdr.log")"
  echo '{}' >"$T/board/o_r.nilsson.json"; : >"$T/herdr.log"
  takeover
  grep -q '^agent prompt' "$T/herdr.log" && fail "prompted twice"
  true
}

test_a_live_track_session_is_taken_over_with_its_key() {
  setup_takeover
  jq '.result.agents += [{"name":"specabc-22-owner","workspace_id":"w1","pane_id":"p2"}]' "$T/agents.json" >"$T/a" && mv "$T/a" "$T/agents.json"
  echo '{"repo":"o/r"}' >"$T/board/o_r.nilsson.json"
  takeover
  expect_eq "$(jq -c '[.kids[] | [.name, .issue]]' "$T/board/o_r.sessions.json")" '[["specabc-22-owner","ABC-22"]]'
}
