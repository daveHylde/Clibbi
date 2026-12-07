# context-nudge: silent below 150k, one soft note past 150k, firm at 175k and every 25k after,
# re-armed by dropping below 150k.

# nudge TOKENS [EXTRA-JSON]: a prompt submitted with the last main-thread turn at TOKENS context.
nudge() {
  jq -nc --argjson n "$1" '{type: "assistant", message: {usage: {input_tokens: 1000,
    cache_read_input_tokens: ($n - 1500), cache_creation_input_tokens: 500}}}' >"$T/transcript.jsonl"
  run_hook context-nudge UserPromptSubmit <<<"$(jq -nc --arg t "$T/transcript.jsonl" --argjson x "${2:-{\}}" \
    '{hook_event_name: "UserPromptSubmit", session_id: "s1", transcript_path: $t} + $x')"
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
}

test_silent_below_150k() {
  nudge 149999; expect_empty "$OUT"
}

test_soft_note_once_past_150k() {
  nudge 155000; expect_contains "$(context)" "~155k tokens. At the next natural break"
  expect_eq "$(jq -r .hookSpecificOutput.hookEventName <<<"$OUT")" UserPromptSubmit
  nudge 170000; expect_empty "$OUT"
}

test_firm_at_175k_then_every_25k() {
  nudge 155000
  nudge 175000; expect_contains "$(context)" "past the 175k hand-off line"
  nudge 199999; expect_empty "$OUT"
  nudge 200000; expect_contains "$(context)" "~200k tokens and you have not handed off yet"
  nudge 224000; expect_empty "$OUT"
  nudge 225000; expect_contains "$(context)" "~225k tokens and you have not handed off yet"
}

test_rearms_below_150k() {
  nudge 155000; expect_contains "$(context)" "~155k"
  nudge 120000; expect_empty "$OUT"
  nudge 160000; expect_contains "$(context)" "~160k"
}

test_silent_for_subagents() {
  nudge 180000 '{"agent_id": "a1"}'; expect_empty "$OUT"
}

test_silent_in_marathon() {
  run_hook context-nudge UserPromptExpansion marathon \
    <<<'{"hook_event_name": "UserPromptExpansion", "session_id": "s1"}'
  expect_eq "$(jq -r .decision <<<"$OUT")" block
  expect_contains "$(jq -r .reason <<<"$OUT")" "Marathon on"
  nudge 180000; expect_empty "$OUT"
}
