# sitrep setup: plugins/sitrep/setup/setup.sh plan|apply <mode>, run against a temp HOME and a stub
# `claude` on PATH that logs its calls.

# stub_claude [MARKETPLACES-JSON]: put a logging `claude` first on PATH. Installs of plugins named in
# $FAIL_INSTALL exit 1.
stub_claude() {
  mkdir -p "$T/bin" "$T/home/.claude"
  printf '%s\n' "${1:-[]}" >"$T/marketplaces.json"
  cat >"$T/bin/claude" <<EOF
#!/bin/bash
echo "\$*" >>"$T/calls"
case "\$*" in
  "plugin marketplace list --json") cat "$T/marketplaces.json" ;;
  "plugin install "*) for p in \$FAIL_INSTALL; do [[ "\$3" == "\$p@clibbi" ]] && exit 1; done ;;
esac
exit 0
EOF
  chmod +x "$T/bin/claude"
  export HOME="$T/home" PATH="$T/bin:$PATH"
  unset CLAUDE_CONFIG_DIR
  SETTINGS="$T/home/.claude/settings.json"
}

# setup ARGS...: run the script; sets OUT (stdout+stderr) and CODE.
setup() {
  OUT=$(bash "$REPO/plugins/sitrep/setup/setup.sh" "$@" 2>&1)
  CODE=$?
}

calls() { cat "$T/calls" 2>/dev/null; }

test_plan_visuals_lists_plugins_and_diff_and_writes_nothing() {
  stub_claude
  echo '{"model": "opus"}' >"$SETTINGS"
  setup plan visuals
  expect_eq "$CODE" 0
  expect_contains "$OUT" "sitrep"
  expect_contains "$OUT" "statusline"
  expect_contains "$OUT" '+  "statusLine": {'
  expect_eq "$(cat "$SETTINGS")" '{"model": "opus"}'
  [ ! -e "$SETTINGS.bak" ] || fail "plan wrote a backup"
  [[ "$(calls)" != *install* && "$(calls)" != *"marketplace add"* ]] || fail "plan ran: $(calls)"
}

test_apply_visuals_adds_marketplace_and_installs_at_user_scope() {
  stub_claude
  setup apply visuals
  expect_eq "$CODE" 0
  expect_contains "$(calls)" "plugin marketplace add daveHylde/Clibbi"
  expect_contains "$(calls)" "plugin install sitrep@clibbi -s user"
  expect_contains "$(calls)" "plugin install statusline@clibbi -s user"
}

test_apply_skips_marketplace_add_when_present() {
  stub_claude '[{"name": "clibbi"}]'
  setup apply visuals
  expect_eq "$CODE" 0
  [[ "$(calls)" != *"marketplace add"* ]] || fail "added marketplace again"
}

test_apply_writes_statusline_keeps_other_keys_and_backup() {
  stub_claude
  echo '{"model": "opus", "env": {"A": "1"}}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 0
  expect_eq "$(cat "$SETTINGS.bak")" '{"model": "opus", "env": {"A": "1"}}'
  expect_eq "$(jq -c . "$SETTINGS")" \
    '{"model":"opus","env":{"A":"1"},"statusLine":{"type":"command","command":"bash ~/.claude/plugins/data/statusline-clibbi/statusline.sh","hideVimModeIndicator":true}}'
}

test_apply_creates_settings_when_missing() {
  stub_claude
  setup apply visuals
  expect_eq "$CODE" 0
  expect_eq "$(jq -r .statusLine.type "$SETTINGS")" command
}

test_apply_ends_with_reload_reminder() {
  stub_claude
  setup apply visuals
  expect_contains "$(tail -1 <<<"$OUT")" "/reload-plugins"
}

test_missing_claude_cli_errors_and_changes_nothing() {
  stub_claude
  rm "$T/bin/claude"
  echo '{}' >"$SETTINGS"
  PATH="$T/bin:/usr/bin:/bin"
  command -v claude >/dev/null && return 0  # a real claude in /usr/bin: nothing to hide it from
  setup apply visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "claude CLI not found"
  expect_eq "$(cat "$SETTINGS")" '{}'
}

test_failed_install_is_reported_by_name() {
  stub_claude
  echo '{}' >"$SETTINGS"
  FAIL_INSTALL=statusline setup apply visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "failed to install: statusline"
  expect_contains "$(calls)" "plugin install sitrep@clibbi -s user"
  expect_eq "$(cat "$SETTINGS")" '{}'
}

test_unknown_mode_is_rejected() {
  stub_claude
  setup apply bogus
  expect_eq "$CODE" 2
  expect_contains "$OUT" "usage"
}

test_invalid_settings_json_changes_nothing() {
  stub_claude
  echo '{oops' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "not valid JSON"
  expect_eq "$(cat "$SETTINGS")" '{oops'
  [[ "$(calls)" != *install* ]] || fail "installed despite bad settings"
}

# full_plugins: the full-mode list as plan prints it, one per line, sorted.
full_plugins() {
  setup plan full
  sed -n 's/^Install (user scope): //p' <<<"$OUT" | tr ' ' '\n' | sort
}

test_full_mode_matches_marketplace_manifest() {
  stub_claude
  expect_eq "$(full_plugins)" "$(jq -r '.plugins[].name' "$REPO/.claude-plugin/marketplace.json" | sort)"
}

test_apply_full_installs_every_marketplace_plugin_at_user_scope() {
  stub_claude
  setup apply full
  expect_eq "$CODE" 0
  local p
  for p in $(jq -r '.plugins[].name' "$REPO/.claude-plugin/marketplace.json"); do
    expect_contains "$(calls)" "plugin install $p@clibbi -s user"
  done
}

test_plan_full_shows_auto_compact_window_in_diff() {
  stub_claude
  echo '{"model": "opus"}' >"$SETTINGS"
  setup plan full
  expect_eq "$CODE" 0
  expect_contains "$OUT" '+  "autoCompactWindow": 250000'
  expect_contains "$OUT" '+  "statusLine": {'
  expect_eq "$(cat "$SETTINGS")" '{"model": "opus"}'
}

test_apply_full_writes_auto_compact_window_keeps_other_keys() {
  stub_claude
  echo '{"model": "opus", "autoCompactWindow": 1}' >"$SETTINGS"
  setup apply full
  expect_eq "$CODE" 0
  expect_eq "$(jq -c '{model, autoCompactWindow, t: .statusLine.type}' "$SETTINGS")" \
    '{"model":"opus","autoCompactWindow":250000,"t":"command"}'
}

test_apply_visuals_leaves_auto_compact_window_alone() {
  stub_claude
  echo '{"autoCompactWindow": 123}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$(jq .autoCompactWindow "$SETTINGS")" 123
}
