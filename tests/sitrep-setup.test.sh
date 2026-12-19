# sitrep setup: plugins/sitrep/setup/setup.sh plan|apply <mode>, run against a temp HOME and a stub
# `claude` on PATH that logs its calls.

# stub_claude [MARKETPLACES-JSON]: put a logging `claude` first on PATH. `plugin list --json` prints
# $T/installed.json (see installed). Installs or uninstalls of plugins named in $FAIL_INSTALL exit 1.
stub_claude() {
  mkdir -p "$T/bin" "$T/home/.claude"
  printf '%s\n' "${1:-[]}" >"$T/marketplaces.json"
  echo '[]' >"$T/installed.json"
  cat >"$T/bin/claude" <<EOF
#!/bin/bash
echo "\$*" >>"$T/calls"
case "\$*" in
  "plugin marketplace list --json") cat "$T/marketplaces.json" ;;
  "plugin list --json") cat "$T/installed.json" ;;
  "plugin install "*|"plugin uninstall "*) for p in \$FAIL_INSTALL; do [[ "\$3" == "\$p@clibbi" ]] && exit 1; done ;;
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

# installed NAME...: the stub reports these Clibbi plugins as installed at user scope, plus a
# project-scope Clibbi plugin and another marketplace's plugin that setup must ignore.
installed() {
  printf '%s\n' "$@" | jq -R 'select(. != "") | {id: (. + "@clibbi"), scope: "user"}' | jq -s \
    '. + [{id: "agents@clibbi", scope: "project"}, {id: "other@elsewhere", scope: "user"}]' >"$T/installed.json"
}

FULL="sitrep statusline agents context-nudge pb style done-gate usage-stats herdr-names nilsson-dash"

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

test_apply_full_uninstalls_the_retired_matt_skills_plugin() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL matt-skills
  setup plan full
  expect_contains "$OUT" "Uninstall (user scope): matt-skills"
  setup apply full
  expect_eq "$CODE" 0
  expect_contains "$(calls)" "plugin uninstall matt-skills@clibbi -s user"
  [[ "$(calls)" != *"plugin install"* ]] || fail "reinstalled: $(calls)"
}

test_apply_full_swaps_the_renamed_skills_plugin_for_pb() {
  stub_claude '[{"name": "clibbi"}]'
  installed ${FULL/pb/skills}
  setup apply full
  expect_eq "$CODE" 0
  expect_contains "$(calls)" "plugin install pb@clibbi -s user"
  expect_contains "$(calls)" "plugin uninstall skills@clibbi -s user"
}

test_plan_full_shows_auto_compact_window_in_diff() {
  stub_claude
  echo '{"model": "opus"}' >"$SETTINGS"
  setup plan full
  expect_eq "$CODE" 0
  expect_contains "$OUT" '+  "autoCompactWindow": 183000'
  expect_contains "$OUT" '+  "statusLine": {'
  expect_eq "$(cat "$SETTINGS")" '{"model": "opus"}'
}

test_apply_full_writes_auto_compact_window_keeps_other_keys() {
  stub_claude
  echo '{"model": "opus", "autoCompactWindow": 1}' >"$SETTINGS"
  setup apply full
  expect_eq "$CODE" 0
  expect_eq "$(jq -c '{model, autoCompactWindow, t: .statusLine.type}' "$SETTINGS")" \
    '{"model":"opus","autoCompactWindow":183000,"t":"command"}'
}

test_apply_visuals_leaves_auto_compact_window_alone() {
  stub_claude
  echo '{"autoCompactWindow": 123}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$(jq .autoCompactWindow "$SETTINGS")" 123
}

test_plan_downgrade_lists_plugins_to_uninstall() {
  stub_claude
  installed $FULL
  setup plan visuals
  expect_eq "$CODE" 0
  expect_contains "$OUT" "Install (user scope): none"
  expect_contains "$OUT" "Uninstall (user scope): agents context-nudge pb style done-gate"
  [[ "$(calls)" != *install* ]] || fail "plan ran: $(calls)"
}

test_apply_downgrade_uninstalls_workflow_plugins_at_user_scope() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  setup apply visuals
  expect_eq "$CODE" 0
  local p
  for p in agents context-nudge pb style done-gate; do
    expect_contains "$(calls)" "plugin uninstall $p@clibbi -s user"
  done
  [[ "$(calls)" != *"plugin install"* ]] || fail "reinstalled: $(calls)"
  [[ "$(calls)" != *"uninstall sitrep"* && "$(calls)" != *"uninstall statusline"* ]] || fail "removed visuals"
  [[ "$(calls)" != *"other@elsewhere"* ]] || fail "touched another marketplace"
}

test_apply_downgrade_removes_auto_compact_window_written_by_setup() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  echo '{"model": "opus", "autoCompactWindow": 183000}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 0
  expect_eq "$(jq -c '{model, a: (has("autoCompactWindow"))}' "$SETTINGS")" '{"model":"opus","a":false}'
}

test_apply_downgrade_removes_legacy_150k_window() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  echo '{"autoCompactWindow": 150000}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 0
  expect_eq "$(jq -c 'has("autoCompactWindow")' "$SETTINGS")" 'false'
}

test_apply_full_raises_legacy_150k_window() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  echo '{"autoCompactWindow": 150000}' >"$SETTINGS"
  setup apply full
  expect_eq "$CODE" 0
  expect_eq "$(jq -c .autoCompactWindow "$SETTINGS")" '183000'
}

test_apply_downgrade_removes_legacy_250k_window() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  echo '{"autoCompactWindow": 250000}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 0
  expect_eq "$(jq -c 'has("autoCompactWindow")' "$SETTINGS")" false
}

test_plan_downgrade_shows_auto_compact_window_removal() {
  stub_claude
  echo '{"autoCompactWindow": 183000}' >"$SETTINGS"
  setup plan visuals
  expect_contains "$OUT" '-  "autoCompactWindow": 183000'
  expect_eq "$(grep -c '^+.*autoCompactWindow' <<<"$OUT")" 0
}

test_apply_downgrade_keeps_users_own_auto_compact_window() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  echo '{"autoCompactWindow": 123}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$(jq .autoCompactWindow "$SETTINGS")" 123
}

test_apply_upgrade_installs_only_missing_plugins() {
  stub_claude '[{"name": "clibbi"}]'
  installed sitrep statusline
  setup apply full
  expect_eq "$CODE" 0
  expect_eq "$(grep -c '^plugin install ' "$T/calls")" "$(( $(wc -w <<<"$FULL") - 2 ))"
  [[ "$(calls)" != *"install sitrep@"* && "$(calls)" != *"install statusline@"* ]] || fail "reinstalled: $(calls)"
  [[ "$(calls)" != *uninstall* ]] || fail "uninstalled: $(calls)"
}

# verify-gate was renamed done-gate: a full setup swaps the old plugin for the new one.
test_plan_full_swaps_verify_gate_for_done_gate() {
  stub_claude
  installed ${FULL/done-gate/verify-gate}
  setup plan full
  expect_eq "$CODE" 0
  expect_contains "$OUT" "Install (user scope): done-gate"$'\n'
  expect_contains "$OUT" "Uninstall (user scope): verify-gate"$'\n'
  [[ "$(calls)" != *install* ]] || fail "plan ran: $(calls)"
}

test_apply_full_swaps_verify_gate_for_done_gate() {
  stub_claude '[{"name": "clibbi"}]'
  installed ${FULL/done-gate/verify-gate}
  setup apply full
  expect_eq "$CODE" 0
  expect_contains "$(calls)" "plugin install done-gate@clibbi -s user"
  expect_contains "$(calls)" "plugin uninstall verify-gate@clibbi -s user"
  expect_eq "$(grep -cE '^plugin (un)?install ' "$T/calls")" 2
}

# same_mode_rerun MODE PLUGINS SETTINGS: the state setup leaves behind; a rerun touches nothing.
same_mode_rerun() {
  stub_claude '[{"name": "clibbi"}]'
  installed $2
  echo "$3" >"$SETTINGS"
  setup apply "$1"
  expect_eq "$CODE" 0
  expect_eq "$(grep -cE '^plugin (un)?install ' "$T/calls")" 0
  expect_eq "$(cat "$SETTINGS")" "$3"
  [ ! -e "$SETTINGS.bak" ] || fail "wrote a backup"
  expect_contains "$OUT" "nothing to change"
}

test_same_mode_rerun_visuals_changes_nothing() {
  same_mode_rerun visuals "sitrep statusline" "$(jq -n '{statusLine: {type: "command", command: "bash ~/.claude/plugins/data/statusline-clibbi/statusline.sh", hideVimModeIndicator: true}}')"
}

test_same_mode_rerun_full_changes_nothing() {
  same_mode_rerun full "$FULL" "$(jq -n '{statusLine: {type: "command", command: "bash ~/.claude/plugins/data/statusline-clibbi/statusline.sh", hideVimModeIndicator: true}, autoCompactWindow: 183000}')"
}

test_same_mode_rerun_fixes_drift() {
  stub_claude '[{"name": "clibbi"}]'
  installed sitrep
  setup apply visuals
  expect_eq "$CODE" 0
  expect_eq "$(grep '^plugin install ' "$T/calls")" "plugin install statusline@clibbi -s user"
  expect_eq "$(jq -r .statusLine.type "$SETTINGS")" command
}

test_failed_uninstall_is_reported_and_settings_untouched() {
  stub_claude '[{"name": "clibbi"}]'
  installed $FULL
  echo '{"autoCompactWindow": 150000}' >"$SETTINGS"
  FAIL_INSTALL=style setup apply visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "failed to uninstall: style"
  expect_eq "$(cat "$SETTINGS")" '{"autoCompactWindow": 150000}'
}

# Dependency doctor (#17). without TOOL...: PATH keeps $T/bin and a copy of /usr/bin minus TOOLs,
# so the script cannot find them. stub_manager NAME: a logging package manager in $T/bin; brew's
# `install jq` puts the real jq into $T/bin.
without() {
  mkdir -p "$T/sys"
  local f n
  for f in /usr/bin/*; do
    n=${f##*/}
    [[ " $* " == *" $n "* ]] || ln -s "$f" "$T/sys/$n"
  done
  export PATH="$T/bin:$T/sys"
}

stub_manager() {
  cat >"$T/bin/$1" <<EOS
#!/bin/bash
echo "$1 \$*" >>"$T/calls"
[ "$1 \$*" = "brew install jq" ] && ln -s "$(command -v jq)" "$T/bin/jq"
exit 0
EOS
  chmod +x "$T/bin/$1"
}

NO_JQ="jq brew pacman apt"

test_plan_without_jq_brew_offers_brew_install() {
  stub_claude; without $NO_JQ; stub_manager brew
  setup plan visuals
  expect_eq "$CODE" 0
  expect_contains "$OUT" "jq"
  expect_contains "$OUT" "brew install jq"
  [[ "$(calls)" != *"brew "* ]] || fail "plan ran brew"
}

test_apply_without_jq_brew_installs_jq_and_defers_settings() {
  stub_claude; without $NO_JQ; stub_manager brew
  echo '{"model": "opus"}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 0
  expect_contains "$(calls)" "brew install jq"
  expect_eq "$(cat "$SETTINGS")" '{"model": "opus"}'
  [[ "$(calls)" != *"plugin install"* ]] || fail "installed plugins without jq: $(calls)"
  expect_contains "$OUT" "rerun /sitrep:setup"
}

test_without_jq_pacman_prints_sudo_command_never_runs_it() {
  stub_claude; without $NO_JQ; stub_manager pacman
  setup plan visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "! sudo pacman -S jq"
  setup apply visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "! sudo pacman -S jq"
  expect_contains "$OUT" "rerun /sitrep:setup"
  [[ "$(calls)" != *pacman* && "$(calls)" != *"plugin install"* ]] || fail "ran: $(calls)"
  [ ! -e "$SETTINGS" ] || fail "settings written without jq"
}

test_without_jq_apt_prints_sudo_command_never_runs_it() {
  stub_claude; without $NO_JQ; stub_manager apt
  echo '{"model": "opus"}' >"$SETTINGS"
  setup apply visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "! sudo apt install jq"
  expect_eq "$(cat "$SETTINGS")" '{"model": "opus"}'
  [[ "$(calls)" != *apt* && "$(calls)" != *"plugin install"* ]] || fail "ran: $(calls)"
}

test_without_jq_and_no_manager_prints_manual_steps() {
  stub_claude; without $NO_JQ
  setup plan visuals
  expect_eq "$CODE" 1
  expect_contains "$OUT" "https://jqlang.org/download"
  expect_contains "$OUT" "rerun /sitrep:setup"
}

test_plan_states_nerd_font_notice() {
  stub_claude
  setup plan visuals
  expect_contains "$OUT" "Nerd Font"
  without $NO_JQ
  setup plan visuals
  expect_contains "$OUT" "Nerd Font"
}

test_plan_full_reports_missing_workflow_tools() {
  stub_claude; without gh wt node
  setup plan full
  expect_eq "$CODE" 0
  expect_contains "$OUT" "gh not found"
  expect_contains "$OUT" "wt not found"
  expect_contains "$OUT" "node not found"
  setup plan visuals
  [[ "$OUT" != *"not found"* ]] || fail "visuals reported workflow tools: $OUT"
}
