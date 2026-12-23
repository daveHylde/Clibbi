# pb herr-nilsson mail.sh: messages to herr-nilsson land in its inbox, never typed into its pane.

MAIL="$REPO/plugins/pb/skills/herr-nilsson/mail.sh"

setup_mail() {
  export XDG_STATE_HOME="$T/state" PATH="$T/bin:$PATH"
  mkdir -p "$T/bin"
  printf '#!/bin/bash\necho "$*" >>"$T/herdr.log"\n' >"$T/bin/herdr"
  chmod +x "$T/bin/herdr"
  export T
}

test_claim_needs_a_herdr_pane() {
  setup_mail
  ( unset HERDR_PANE_ID; "$MAIL" claim herr-nilsson-r 2>/dev/null ) && fail "claimed outside herdr"
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r || fail "claim failed"
  expect_eq "$(cat "$T/state/herr-nilsson/mail/herr-nilsson-r/pane")" "w1:p1"
}

test_send_lands_in_a_claimed_inbox_and_take_empties_it_oldest_first() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  "$MAIL" send herr-nilsson-r "from kid: one" || fail "send failed"
  "$MAIL" send herr-nilsson-r from kid: "two words" || fail "send failed"
  [ -f "$T/herdr.log" ] && fail "send typed into the pane: $(cat "$T/herdr.log")"
  expect_eq "$("$MAIL" take herr-nilsson-r)" "from kid: one

from kid: two words"
  expect_empty "$("$MAIL" take herr-nilsson-r)"
  expect_empty "$(find "$T/state/herr-nilsson/mail/herr-nilsson-r/new" "$T/state/herr-nilsson/mail/herr-nilsson-r/cur" -type f)"
}

test_send_without_an_inbox_falls_back_to_herdr_prompt() {
  setup_mail
  "$MAIL" send kid9 "from herr-nilsson-r: hi" || fail "fallback failed"
  expect_eq "$(grep -v '^agent read' "$T/herdr.log")" "agent prompt kid9 from herr-nilsson-r: hi"
  printf '#!/bin/bash\nexit 3\n' >"$T/bin/herdr"
  "$MAIL" send kid9 hi && fail "a failed prompt reported success"
  true
}

test_send_never_types_into_an_open_selection_dialog() {
  setup_mail
  printf '#!/bin/bash\necho "$*" >>"$T/herdr.log"\n[ "$2" = read ] && printf "Pick one\\n> yes\\n  no\\nEnter to select · ↑/↓ to navigate\\n"\nexit 0\n' >"$T/bin/herdr"
  OUT=$("$MAIL" send kid9 "from herr-nilsson-r: hi" 2>/dev/null)
  expect_eq "$?" 3
  expect_eq "$OUT" "agent_blocked"
  grep -q '^agent prompt' "$T/herdr.log" && fail "typed into a selection dialog: $(cat "$T/herdr.log")"
  true
}

test_claim_refuses_a_name_that_is_no_plain_folder() {
  setup_mail
  for bad in ../x "a/b" "-x" "a b" ""; do
    HERDR_PANE_ID=w1:p1 "$MAIL" claim "$bad" 2>/dev/null
    [ $? -eq 2 ] || fail "claimed [$bad]"
  done
  HERDR_PANE_ID=w1:p1 "$MAIL" claim ci-w1_P3 || fail "refused a ci-watch box"
}

test_wait_returns_once_mail_arrives() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  ( sleep 1.5; "$MAIL" send herr-nilsson-r "from wizard x: exit 0" ) &
  OUT=$(timeout 10 "$MAIL" wait herr-nilsson-r) || fail "wait did not return"
  expect_eq "$OUT" "from wizard x: exit 0"
}

test_stop_hook_hands_mail_to_its_own_pane_only() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  "$MAIL" send herr-nilsson-r "from kid: ready #9"
  HERDR_PANE_ID=w1:p2 run_hook pb Stop <<<'{"hook_event_name":"Stop"}'
  expect_eq "$CODE" 0
  expect_empty "$OUT"
  HERDR_PANE_ID=w1:p1 run_hook pb Stop <<<'{"hook_event_name":"Stop"}'
  expect_eq "$CODE" 0
  expect_eq "$(jq -r .decision <<<"$OUT")" block
  expect_contains "$(jq -r .reason <<<"$OUT")" "from kid: ready #9"
  HERDR_PANE_ID=w1:p1 run_hook pb Stop <<<'{"hook_event_name":"Stop"}'
  expect_empty "$OUT"
}

test_stop_hook_is_silent_outside_herdr_and_without_mail() {
  setup_mail
  ( unset HERDR_PANE_ID; run_hook pb Stop <<<'{}'; expect_eq "$CODE" 0; expect_empty "$OUT" )
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  HERDR_PANE_ID=w1:p1 run_hook pb Stop <<<'{}'
  expect_eq "$CODE" 0
  expect_empty "$OUT"
}

test_stop_hook_delivers_to_any_claimed_mailbox_of_its_pane() {
  setup_mail
  HERDR_PANE_ID=w1:p3 "$MAIL" claim spec4-owner
  "$MAIL" send spec4-owner "from herr-nilsson-r: triage #12"
  [ -f "$T/herdr.log" ] && fail "send typed into spec4-owner's pane: $(cat "$T/herdr.log")"
  HERDR_PANE_ID=w1:p3 run_hook pb Stop <<<'{"hook_event_name":"Stop"}'
  expect_eq "$CODE" 0
  expect_eq "$(jq -r .decision <<<"$OUT")" block
  expect_contains "$(jq -r .reason <<<"$OUT")" "Mail for spec4-owner"
  expect_contains "$(jq -r .reason <<<"$OUT")" "from herr-nilsson-r: triage #12"
}

test_mail_sent_while_no_reader_runs_is_delivered_after_the_next_claim() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim spec4-owner
  "$MAIL" send spec4-owner "from herr-nilsson-r: while you were away"
  HERDR_PANE_ID=w1:p9 "$MAIL" claim spec4-owner
  expect_eq "$("$MAIL" take spec4-owner)" "from herr-nilsson-r: while you were away"
}

test_role_reminder_after_compaction_names_skill_and_ledger_per_role() {
  setup_mail
  git init -q "$T/repo" && git -C "$T/repo" remote add origin https://github.com/o/r.git
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  HERDR_PANE_ID=w1:p1 "$MAIL" claim kid-x
  HERDR_PANE_ID=w1:p2 "$MAIL" claim spec4-owner
  local in="{\"hook_event_name\":\"SessionStart\",\"source\":\"compact\",\"cwd\":\"$T/repo\"}" out
  out=$(HERDR_PANE_ID=w1:p1 "$MAIL" role-reminder <<<"$in")
  expect_contains "$out" "skills/herr-nilsson/SKILL.md\` (you are herr-nilsson-r)"
  expect_contains "$out" "the ledger \`~/.claude/herr-nilsson/o_r.md\`"
  expect_contains "$out" "wait herr-nilsson-r"
  case "$out" in *kid-x*|*spec4-owner*) fail "reminded about a mailbox that is no role or not this pane's: $out" ;; esac
  expect_empty "$(HERDR_PANE_ID=w1:p2 "$MAIL" role-reminder <<<"$in")"
  expect_empty "$(HERDR_PANE_ID=w1:p3 "$MAIL" role-reminder <<<"$in")"
  expect_empty "$(unset HERDR_PANE_ID; "$MAIL" role-reminder <<<"$in")"
}

test_pb_runs_the_role_reminder_on_compaction() {
  expect_eq "$(jq -r '.hooks.SessionStart[] | select(.matcher == "compact") | .hooks[0].command' "$REPO/plugins/pb/hooks/hooks.json")" \
    'bash "${CLAUDE_PLUGIN_ROOT}/skills/herr-nilsson/mail.sh" role-reminder'
}

test_wait_with_seconds_gives_up_silently_without_mail() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim spec4-owner
  local out
  out=$(timeout 10 "$MAIL" wait spec4-owner 1) || fail "wait with a timeout did not exit 0"
  expect_empty "$out"
  "$MAIL" send spec4-owner "from herr-nilsson-r: go"
  expect_eq "$(timeout 10 "$MAIL" wait spec4-owner 5)" "from herr-nilsson-r: go"
}

# send_as TEXT [TO]: a session in pane w1:p2 mails TEXT to TO; prints what it has declared after.
send_as() {
  HERDR_PANE_ID=w1:p2 CLAUDE_CODE_SESSION_ID=s1 "$MAIL" send "${2-herr-nilsson-r}" "$1" >/dev/null 2>&1
  declared w1:p2 s1
  rm -rf "$T/state/pb"
}

test_a_waiting_mail_declares_the_user_and_decide_and_stuck_declare_herr_nilsson() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  expect_eq "$(send_as 'from kid: waiting: run the wizard')" "user: from kid: waiting: run the wizard"
  expect_eq "$(send_as 'waiting: sign it')" "user: waiting: sign it"
  expect_eq "$(send_as 'from kid: decide: merge #4?')" "other: from kid: decide: merge #4?"
  expect_eq "$(send_as 'from kid: stuck: no token')" "other: from kid: stuck: no token"
  expect_empty "$(send_as 'from kid: done: #4 merged')"
  expect_empty "$(send_as 'from kid: merged the waiting: line')"
  expect_empty "$(send_as 'from herr-nilsson-r: waiting: on you' kid9)"
}

test_a_waiting_mail_prompted_into_a_pane_declares_too() {
  setup_mail
  expect_eq "$(send_as 'from kid: waiting: a')" "user: from kid: waiting: a"
  printf '#!/bin/bash\nexit 3\n' >"$T/bin/herdr"
  expect_empty "$(send_as 'from kid: waiting: b')"
}

test_send_works_outside_herdr_and_when_declaring_fails() {
  setup_mail
  HERDR_PANE_ID=w1:p1 "$MAIL" claim herr-nilsson-r
  OUT=$("$MAIL" send herr-nilsson-r "waiting: a" 2>&1) || fail "send outside herdr failed: $OUT"
  expect_empty "$OUT"
  printf '#!/bin/bash\nexit 1\n' >"$T/bin/herdr"
  OUT=$(HERDR_PANE_ID=w1:p2 "$MAIL" send herr-nilsson-r "waiting: b" 2>&1) || fail "send with no session failed: $OUT"
  expect_empty "$OUT"
}
