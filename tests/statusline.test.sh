# statusline: the SessionStart hook installs the script into the data dir; the script renders a
# status payload.

# status [EXTRA-JSON]: install the script, then render a fixture payload; sets LINE (no colors).
status() {
  run_hook statusline SessionStart <<<'{"hook_event_name": "SessionStart", "source": "startup"}'
  [ "$CODE" -eq 0 ] || fail "install exit $CODE: $ERR"
  local repo="$T/repo" now; now=$(date +%s)
  [ -d "$repo" ] || { git init -q -b feat-x "$repo"; }
  jq -n --arg cwd "$repo" --argjson r5 $((now + 7200)) --argjson r7 $((now + 3 * 86400)) --argjson x "${1:-{\}}" '{
    session_id: "s1", model: {display_name: "Opus"}, effort: {level: "high"}, workspace: {current_dir: $cwd},
    context_window: {context_window_size: 1000000,
      current_usage: {input_tokens: 2000, cache_creation_input_tokens: 1000, cache_read_input_tokens: 39000}},
    rate_limits: {five_hour: {used_percentage: 12, resets_at: $r5}, seven_day: {used_percentage: 95, resets_at: $r7}}
  } + $x' >"$T/status.json"
  export CAPACITY_USAGE="$T/usage-window.json"
  LINE=$(COLUMNS=160 bash "$CLAUDE_PLUGIN_DATA/statusline.sh" <"$T/status.json" | sed 's/\x1b\[[0-9;]*m//g')
}

test_renders_model_effort_context_and_branch() {
  status
  expect_contains "$LINE" "Opus"
  expect_contains "$LINE" "high"
  expect_contains "$LINE" "42k/150k"
  expect_contains "$LINE" "feat-x"
}

test_renders_both_rate_limit_bars() {
  status
  expect_contains "$LINE" "12%"
  expect_contains "$LINE" "95%"
  expect_eq "$(wc -l <<<"$LINE")" 2
}

test_writes_the_five_hour_window_for_capacity() {
  status
  expect_eq "$(jq -c '{used_percentage}' "$CAPACITY_USAGE")" '{"used_percentage":12}'
  [ "$(jq .resets_at "$CAPACITY_USAGE")" -gt "$(date +%s)" ] || fail "resets_at not carried: $(cat "$CAPACITY_USAGE")"
}

test_shows_full_window_in_marathon() {
  touch "$TMPDIR/claude-marathon-s1"
  status
  expect_contains "$LINE" "42k/1000k marathon"
}
