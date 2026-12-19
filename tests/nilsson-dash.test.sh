# nilsson-dash: the SessionStart hook links the plugin into the cache dir; build.sh builds the binary there only
# when it is missing or older than the source.

start() {
  export XDG_CACHE_HOME="$T/cache"
  run_hook nilsson-dash SessionStart <<<'{"hook_event_name": "SessionStart", "source": "startup"}'
  [ "$CODE" -eq 0 ] || fail "hook exit $CODE: $ERR"
}

# fake_go: a `go` on PATH that logs each call and writes the -o file.
fake_go() {
  mkdir -p "$T/bin"
  cat >"$T/bin/go" <<SH
#!/bin/bash
echo "\$*" >>"$T/go-calls"
printf '#!/bin/sh\n' >"\$3"; chmod +x "\$3"
SH
  chmod +x "$T/bin/go"
  export PATH="$T/bin:$PATH"
}

builds() { [ -f "$T/go-calls" ] && wc -l <"$T/go-calls" || echo 0; }

test_hook_links_plugin_into_cache() {
  start
  expect_eq "$(readlink "$XDG_CACHE_HOME/nilsson-dash/plugin")" "$CLAUDE_PLUGIN_ROOT"
  start
  expect_eq "$(readlink "$XDG_CACHE_HOME/nilsson-dash/plugin")" "$CLAUDE_PLUGIN_ROOT"
  [ -x "$XDG_CACHE_HOME/nilsson-dash/plugin/build.sh" ] || fail "build.sh not reachable through the link"
}

test_build_only_when_missing_or_stale() {
  start; fake_go
  local b="$XDG_CACHE_HOME/nilsson-dash/plugin/build.sh" bin="$XDG_CACHE_HOME/nilsson-dash/nilsson-dash"
  expect_eq "$(bash "$b")" "$bin"
  expect_eq "$(builds)" 1
  touch -d '-1 hour' "$CLAUDE_PLUGIN_ROOT/main.go"
  expect_eq "$(bash "$b")" "$bin"
  expect_eq "$(builds)" 1
  touch -d '+1 hour' "$CLAUDE_PLUGIN_ROOT/main.go"
  bash "$b" >/dev/null
  expect_eq "$(builds)" 2
  cp -r "$CLAUDE_PLUGIN_ROOT" "$T/other"
  touch -d '-1 hour' "$T/other/main.go"
  bash "$T/other/build.sh" >/dev/null
  expect_eq "$(builds)" 3
  [ -z "$(ls -A "$XDG_CACHE_HOME/nilsson-dash" | grep '^\.build')" ] || fail "temp build file left behind"
}

test_build_without_go_says_so() {
  start
  mkdir -p "$T/nogo"
  for c in dirname find mkdir mv; do ln -s "$(command -v $c)" "$T/nogo/$c"; done
  OUT=$(PATH="$T/nogo" "$(command -v bash)" "$XDG_CACHE_HOME/nilsson-dash/plugin/build.sh" 2>&1) && fail "build.sh succeeded without go"
  expect_contains "$OUT" "Go is not installed"
}
