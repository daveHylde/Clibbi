# herdr-names: inside herdr, each typed prompt renames the tab and pane to Haiku's 1-3 word summary.
# claude and herdr are stubs: claude prints $T/reply and logs its prompt, herdr logs its calls
# (`agent list` prints $T/agents instead, no named agents by default; `pane current` prints $T/current, the env's ids).

stub() { # stub REPLY: put stub claude and herdr first on PATH, set the herdr ids
  mkdir -p "$T/bin"
  printf '%s\n' "$1" >"$T/reply"
  cat >"$T/bin/claude" <<STUB
#!/bin/bash
printf '%s\n' "\${@: -1}" >>"$T/asked"; env | grep -q '^HERDR_PANE_ID=' && echo leaked >>"$T/asked"; cat "$T/reply"
STUB
  echo '{"result":{"agents":[{"pane_id":"w1:p2"}]}}' >"$T/agents"
  echo '{"result":{"pane":{"pane_id":"w1:p2","tab_id":"w1:t0"}}}' >"$T/current"
  cat >"$T/bin/herdr" <<STUB
#!/bin/bash
[ "\$*" = "agent list" ] && exec cat "$T/agents"
[ "\$*" = "pane current" ] && exec cat "$T/current"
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

test_naming_session_loads_no_settings_plugins_or_mcp() {
  stub 'Login Test'
  sed -i '2i printf "%s\\n" "$*" >>"'"$T"'/args"' "$T/bin/claude"
  prompt 'fix the login test'
  expect_contains "$(cat "$T/args")" '--setting-sources= --strict-mcp-config --disable-slash-commands'
}

test_leading_dashes_stripped_from_name() {
  stub '- --Fix Login'
  prompt 'fix the login test'
  expect_eq "$(calls)" 'tab rename w1:t0 Fix Login|pane rename w1:p2 Fix Login'
}

test_job_superseded_by_newer_prompt_does_not_rename() {
  stub 'Old Work'
  # A newer prompt's hook fires while this job waits on claude.
  sed -i '2i echo newer >"'"$T"'/data/herdr-names/s1.job"' "$T/bin/claude"
  prompt 'fix the login test'
  expect_empty "$(calls)"
  [ -f "$T/data/herdr-names/s1" ] && fail "superseded job saved its name"
  return 0
}

test_detached_job_renames() {
  stub 'Login Test'
  unset HERDR_NAMES_SYNC
  prompt 'fix the login test'
  for _ in $(seq 50); do [ "$(calls)" = 'tab rename w1:t0 Login Test|pane rename w1:p2 Login Test' ] && return 0; sleep 0.1; done
  fail "detached job never renamed: $(calls)"
}

test_named_agent_keeps_its_labels() {
  # An orchestrated agent (`herdr agent start <name>`) sits in a tab its launcher labelled on purpose.
  stub 'Login Test'
  echo '{"result":{"agents":[{"pane_id":"w1:p2","name":"spec7-t3"}]}}' >"$T/agents"
  prompt 'fix the login test'
  expect_empty "$(calls)"
}

test_agent_named_while_haiku_answers_keeps_its_labels() {
  # herr-nilsson names itself `herr-nilsson-<repo>` after its first prompt's hook fired: the job checks again before renaming.
  stub 'Repo Orchestrator'
  sed -i '2i echo '"'"'{"result":{"agents":[{"pane_id":"w1:p2","name":"herr-nilsson-clibbi"}]}}'"'"' >"'"$T"'/agents"' "$T/bin/claude"
  prompt '/herr-nilsson'
  expect_empty "$(calls)"
}

test_moved_pane_renames_its_current_tab() {
  # herr-nilsson's Layout moves panes: the env keeps the old ids, so the hook asks herdr where the pane is now.
  stub 'Login Test'
  echo '{"result":{"pane":{"pane_id":"w2:p5","tab_id":"w2:t3"}}}' >"$T/current"
  echo '{"result":{"agents":[{"pane_id":"w2:p5"}]}}' >"$T/agents"
  prompt 'fix the login test'
  expect_eq "$(calls)" 'tab rename w2:t3 Login Test|pane rename w2:p5 Login Test'
}

test_moved_named_agent_keeps_its_labels() {
  stub 'Repo Orchestrator'
  echo '{"result":{"pane":{"pane_id":"w2:p5","tab_id":"w2:t1"}}}' >"$T/current"
  echo '{"result":{"agents":[{"pane_id":"w2:p5","name":"herr-nilsson-clibbi"}]}}' >"$T/agents"
  prompt 'watch the train'
  expect_empty "$(calls)"
}

test_non_ascii_letters_kept() {
  stub 'Rødgrød Fix!'
  prompt 'fix the dessert'
  expect_eq "$(calls)" 'tab rename w1:t0 Rødgrød Fix|pane rename w1:p2 Rødgrød Fix'
}

test_stale_session_state_pruned() {
  stub 'Login Test'
  mkdir -p "$T/data/herdr-names"
  touch -d '40 days ago' "$T/data/herdr-names/old" "$T/data/herdr-names/old.job"
  prompt 'fix the login test'
  [ -e "$T/data/herdr-names/old" ] || [ -e "$T/data/herdr-names/old.job" ] && fail "stale state kept"
  [ -f "$T/data/herdr-names/s1" ] || fail "current state pruned"
}
