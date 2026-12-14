# herdr-names: inside herdr, each typed prompt renames the tab and pane to Haiku's 1-3 word summary.
# claude and herdr are stubs: claude prints $T/reply and logs its prompt, herdr logs its calls.

stub() { # stub REPLY: put stub claude and herdr first on PATH, set the herdr ids
  mkdir -p "$T/bin"
  printf '%s\n' "$1" >"$T/reply"
  cat >"$T/bin/claude" <<STUB
#!/bin/bash
printf '%s\n' "\${@: -1}" >>"$T/asked"; env | grep -q '^HERDR_PANE_ID=' && echo leaked >>"$T/asked"; cat "$T/reply"
STUB
  cat >"$T/bin/herdr" <<STUB
#!/bin/bash
echo "\$*" >>"$T/herdr"
STUB
  chmod +x "$T/bin/claude" "$T/bin/herdr"
  export PATH="$T/bin:$PATH" HERDR_PANE_ID=w1:p2 HERDR_TAB_ID=w1:t0 HERDR_NAMES_SYNC=1
}
prompt() { # prompt TEXT [SOURCE]
  run_hook herdr-names UserPromptSubmit <<<"$(jq -nc --arg p "$1" --arg s "${2:-user}" \
    '{hook_event_name: "UserPromptSubmit", session_id: "s1", prompt: $p, source: $s}')"
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
  expect_empty "$OUT"
}
calls() { cat "$T/herdr" 2>/dev/null | paste -sd'|'; }

test_prompt_renames_tab_and_pane() {
  stub 'Herdr Auto Rename'
  prompt 'name herdr tabs after the work'
  expect_eq "$(calls)" 'tab rename w1:t0 Herdr Auto Rename|pane rename w1:p2 Herdr Auto Rename'
  expect_contains "$(cat "$T/asked")" 'name herdr tabs after the work'
  grep -q leaked "$T/asked" && fail "herdr ids passed to the naming session"
  return 0
}

test_reply_trimmed_to_three_words_without_punctuation() {
  stub '"Fix: the flaky login test!"'
  prompt 'the login test is flaky'
  expect_eq "$(calls)" 'tab rename w1:t0 Fix the flaky|pane rename w1:p2 Fix the flaky'
}

test_same_name_does_not_rename_again() {
  stub 'Login Test'
  prompt 'fix the login test'
  prompt 'yes go on'
  expect_eq "$(calls)" 'tab rename w1:t0 Login Test|pane rename w1:p2 Login Test'
  expect_contains "$(sed -n '/Current name/p' "$T/asked" | tail -1)" 'Current name: Login Test.'
}

test_new_work_renames() {
  stub 'Login Test'
  prompt 'fix the login test'
  printf 'Release Notes\n' >"$T/reply"
  prompt 'now write the release notes'
  expect_contains "$(calls)" 'tab rename w1:t0 Release Notes'
}

test_outside_herdr_does_nothing() {
  stub 'Anything'
  unset HERDR_PANE_ID
  prompt 'fix the login test'
  expect_empty "$(calls)"
  [ -f "$T/asked" ] && fail "asked claude outside herdr"
  return 0
}

test_non_user_prompt_and_empty_reply_do_nothing() {
  stub 'Anything'
  prompt 'task finished' system
  printf '\n' >"$T/reply"
  prompt 'fix the login test'
  expect_empty "$(calls)"
}
