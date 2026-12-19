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
  expect_eq "$(cat "$T/herdr.log")" "agent prompt kid9 from herr-nilsson-r: hi"
  printf '#!/bin/bash\nexit 3\n' >"$T/bin/herdr"
  "$MAIL" send kid9 hi && fail "a failed prompt reported success"
  true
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
  HERDR_PANE_ID=w1:p3 "$MAIL" claim lille-gubben-r
  "$MAIL" send lille-gubben-r "from herr-nilsson-r: triage #12"
  [ -f "$T/herdr.log" ] && fail "send typed into lille-gubben's pane: $(cat "$T/herdr.log")"
  HERDR_PANE_ID=w1:p3 run_hook pb Stop <<<'{"hook_event_name":"Stop"}'
  expect_eq "$CODE" 0
  expect_eq "$(jq -r .decision <<<"$OUT")" block
  expect_contains "$(jq -r .reason <<<"$OUT")" "Mail for lille-gubben-r"
  expect_contains "$(jq -r .reason <<<"$OUT")" "from herr-nilsson-r: triage #12"
}
