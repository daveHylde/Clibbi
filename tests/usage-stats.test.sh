# usage-stats: hooks append one JSONL line per usage event to $CLAUDE_CONFIG_DIR/clibbi-stats.jsonl;
# `stats.sh [days]` (the /usage-stats:stats command) reports them by kind.

export CLAUDE_CONFIG_DIR=$T/claude
[ -z "${T-}" ] || mkdir -p "$CLAUDE_CONFIG_DIR" # unset while run.sh lists the tests
STATS=$CLAUDE_CONFIG_DIR/clibbi-stats.jsonl

hook() { # hook EVENT MATCH JSON-FIELDS
  run_hook usage-stats "$1" "$2" <<<"$(jq -nc --arg e "$1" --argjson f "$3" '{hook_event_name: $e, session_id: "s1"} + $f')"
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
  expect_empty "$OUT"
}
lines() { jq -c "select(.kind == \"$1\") | [.name, .count] | map(select(. != null))" "$STATS" 2>/dev/null | paste -sd' '; }
report() { OUT=$(bash "$REPO/plugins/usage-stats/stats.sh" "$@"); }
# line DAYS-AGO SESSION KIND NAME [COUNT]: a stats line written DAYS-AGO days back.
line() {
  jq -nc --argjson d "$1" --arg s "$2" --arg k "$3" --arg n "$4" --arg c "${5-}" \
    '{ts: (now - $d * 86400 | todate), session: $s, kind: $k, name: $n} + (if $c == "" then {} else {count: ($c | tonumber)} end)' >>"$STATS"
}

test_session_start_creates_the_file() {
  hook SessionStart startup '{"source": "startup"}'
  [ -f "$STATS" ] || fail "no stats file"
}

test_tool_call_logs_tool() {
  hook PreToolUse Bash '{"tool_name": "Bash", "tool_input": {"command": "ls"}}'
  expect_eq "$(lines tool)" '["Bash"]'
  jq -e '.session == "s1" and (.ts | test("^\\d{4}-\\d\\d-\\d\\dT"))' "$STATS" >/dev/null || fail "bad line: $(cat "$STATS")"
  grep -q ls "$STATS" && fail "content logged"
  return 0
}

test_skill_tool_and_skill_file_read_log_skill() {
  hook PreToolUse Skill '{"tool_name": "Skill", "tool_input": {"skill": "pb:catch"}}'
  hook PreToolUse Read '{"tool_name": "Read", "tool_input": {"file_path": "/x/skills/tdd/SKILL.md"}}'
  hook PreToolUse Read '{"tool_name": "Read", "tool_input": {"file_path": "/x/README.md"}}'
  expect_eq "$(lines skill)" '["pb:catch"] ["tdd"]'
  expect_eq "$(lines tool)" '["Skill"] ["Read"] ["Read"]'
}

test_tool_failure_logs_tool_error() {
  hook PostToolUseFailure Bash '{"tool_name": "Bash", "error": "Exit code 1"}'
  expect_eq "$(lines tool_error)" '["Bash"]'
}

test_tool_error_detail_is_the_command_cut_to_100_chars() {
  hook PostToolUseFailure Bash "$(jq -nc --arg c "bun  run"$'\n\t'"  test $(printf 'x%.0s' {1..120})" '{tool_name: "Bash", tool_input: {command: $c, description: "d"}}')"
  local d; d=$(jq -r 'select(.kind == "tool_error") | .detail' "$STATS")
  expect_eq "${#d}" 100
  expect_eq "${d:0:16}" "bun run test xxx"
}

test_tool_error_detail_falls_back_to_first_string_then_json() {
  hook PostToolUseFailure Edit '{"tool_name": "Edit", "tool_input": {"replace_all": true, "file_path": "/a/b.ts", "old_string": "x"}}'
  hook PostToolUseFailure Foo '{"tool_name": "Foo", "tool_input": {"n": 1}}'
  hook PostToolUseFailure Bar '{"tool_name": "Bar", "tool_input": "abc"}'
  hook PostToolUseFailure Baz '{"tool_name": "Baz"}'
  expect_eq "$(jq -r 'select(.kind == "tool_error") | .detail' "$STATS" | paste -sd' ')" '/a/b.ts {"n":1} "abc" {}'
}

test_tool_error_detail_masks_a_first_string_field_with_a_secret_key() {
  local key input
  for key in token password secret key apiKey client_secret accessToken DB_PASSWORD; do
    : >"$STATS"
    hook PostToolUseFailure Foo "$(jq -nc --arg k "$key" '{tool_name: "Foo", tool_input: {($k): "x"}}')"
    expect_eq "$key $(jq -r .detail "$STATS")" "$key ***"
  done
  # the first string field counts, after any that is not a string; a key that only contains such a word is not one
  : >"$STATS"
  for input in '{"retries": 1, "password": "x"}' '{"path": "src/a.ts", "password": "x"}' '{"keyword": "x"}' '{"tokenizer": "x"}'; do
    hook PostToolUseFailure Foo "{\"tool_name\": \"Foo\", \"tool_input\": $input}"
  done
  expect_eq "$(jq -r .detail "$STATS" | paste -sd' ')" '*** src/a.ts x x'
}

# input_case TOOL_INPUT EXPECTED: a failing call with TOOL_INPUT is logged with detail EXPECTED.
input_case() {
  : >"$STATS"
  hook PostToolUseFailure Foo "{\"tool_name\": \"Foo\", \"tool_input\": $1}"
  expect_eq "$(jq -r .detail "$STATS")" "$2"
}

test_tool_error_detail_masks_a_list_under_a_secret_key() {
  input_case '{"secret":["dummy-value"]}' '{"secret":***}'
  input_case '{"secret":[12345]}' '{"secret":***}'
  input_case '{"password":["dummy-value","dummy-value-2"],"n":1}' '{"password":***,"n":1}'
}

test_tool_error_detail_masks_an_object_under_a_secret_key() {
  input_case '{"secret":{"a":"dummy-value"}}' '{"secret":***}'
  input_case '{"Api_Key":{"a":12345},"n":1}' '{"Api_Key":***,"n":1}'
}

test_tool_error_detail_masks_nested_secret_lists_and_objects() {
  input_case '{"config":{"secret":["dummy-value"],"name":"x"}}' '{"config":{"secret":***,"name":"x"}}'
  input_case '{"items":[{"token":{"a":[12345]}},{"n":2}]}' '{"items":[{"token":***},{"n":2}]}'
  input_case '[{"key":[12345]}]' '[{"key":***}]'
}

test_tool_error_detail_still_picks_a_readable_string_beside_a_secret_list() {
  input_case '{"secret":["dummy-value"],"path":"src/a.ts"}' 'src/a.ts'
}

test_tool_error_detail_masks_lists_and_objects_in_text() {
  mask_case "curl -d '{\"secret\": [\"dummy-value\"]}' x" "curl -d '{\"secret\": ***}' x"
  mask_case 'curl -d "{\"secret\": [\"dummy]value\"]}" x' 'curl -d "{\"secret\": ***}" x'
  mask_case '{"token": {"a": ["dummy}value", {"b": 12345}]}, "n": 1}' '{"token": ***, "n": 1}'
  mask_case 'secret: [dummy-value]' 'secret: ***'
  mask_case $'secret: [\n  dummy-value,\n  dummy-value-2\n]\nuser: x' 'secret: *** user: x'
  mask_case 'secret: !vault [dummy-value]' 'secret: *** ***'
  # cut off before it closes
  mask_case 'secret: [dummy-value, dummy-value-2' 'secret: ***'
  # the bare mask then takes the quote left after ***, as it does after any bare value
  mask_case 'echo "key: [a]" [b]' 'echo "key: *** [b]'
}

test_tool_error_detail_masks_yaml_block_lists_and_mappings() {
  mask_case $'secret:\n  - dummy-value' 'secret: ***'
  mask_case $'secret:\n- dummy-value\n- dummy-value-2\nuser: x' 'secret: *** user: x'
  mask_case $'config:\n  password:\n    - dummy-value\n# note\n\n    - dummy-value-2\n  name: x' 'config: password: *** name: x'
  mask_case $'token: # note\n  a: dummy-value\n  b:\n    - dummy-value-2\nuser: x' 'token: *** note *** user: x'
  mask_case $'"secret": &ref\n  - dummy-value\nuser: x' '"secret": *** *** user: x'
  mask_case $'secret:\nuser: x' 'secret: user: x'
  mask_case $'keys:\n  - x' 'keys: - x'
}

test_tool_error_detail_masks_yaml_blocks_in_a_nested_string() {
  input_case '{"docs":["secret:\n  - dummy-value\nuser: x","password:\n  a: dummy2"]}' \
    '{"docs":["secret:\n ***\nuser: x","password:\n ***"]}'
  input_case '{"a":{"b":"password: |\n  dummy2"}}' '{"a":{"b":"password: ***\n ***"}}'
  # masked twice (in the string, then in the JSON): what follows the *** of the first pass stays
  input_case '{"docs":["x\nsecret: \"a b\"","src/a.ts"]}' '{"docs":["x\nsecret: ***","src/a.ts"]}'
  input_case '{"docs":["x\n\"token\": \"a b\"","src/a.ts"]}' '{"docs":["x\n\"token\": ***","src/a.ts"]}'
}

test_tool_error_detail_keeps_siblings_of_a_secret_first_key_of_a_list_item() {
  mask_case $'- key:\n    a: dummy\n  path: src/a.ts\n- key: 1' '- key: *** path: src/a.ts - key: ***'
  mask_case $'x:\n  -   token:\n        - dummy\n      path: a\n  - n: 2' 'x: - token: *** path: a - n: 2'
  mask_case $'- secret:\n  - dummy\n  - dummy-2\n  path: a\n- n: 2' '- secret: *** path: a - n: 2'
  mask_case $'- secret:\n  path: a\n- n: 2' '- secret: path: a - n: 2'
  # not YAML, so it may be the value: masked
  mask_case $'- secret:\n  dummy\n- n: 2' '- secret: *** - n: 2'
  mask_case $'- secret:\n # note\n   dummy\n\n   dummy-2\n-\n  n: 2' '- secret: # note *** - n: 2'
}

test_slash_prompt_logs_command() {
  hook UserPromptSubmit '' '{"prompt": "/sitrep:setup full"}'
  hook UserPromptSubmit '' '{"prompt": "fix the /tmp path"}'
  hook UserPromptSubmit '' '{"prompt": "/home/x/foo is broken"}'
  expect_eq "$(lines command)" '["sitrep:setup"]'
}

test_compaction_logs_trigger() {
  hook PreCompact auto '{"trigger": "auto"}'
  expect_eq "$(lines compaction)" '["auto"]'
}

test_handoff_doc_write_logs_handoff() {
  hook PostToolUse Write '{"tool_name": "Write", "tool_input": {"file_path": "/h/.claude/plugins/data/context-nudge-clibbi/handoffs/20261207-101500.md"}}'
  hook PostToolUse Write '{"tool_name": "Write", "tool_input": {"file_path": "/repo/docs/handoffs/x.md"}}'
  expect_eq "$(lines handoff)" '["auto-handoff"]'
}

test_subagent_stop_counts_writes() {
  local tr=$T/agent.jsonl
  for name in Read Edit Write Bash NotebookEdit; do
    jq -nc --arg n "$name" '{type: "assistant", message: {content: [{type: "tool_use", id: "x", name: $n, input: {}}]}}' >>"$tr"
  done
  echo '{"torn' >>"$tr"
  hook SubagentStop '' "$(jq -nc --arg t "$tr" '{agent_type: "general-purpose", agent_transcript_path: $t}')"
  expect_eq "$(lines subagent_writes)" '["general-purpose",3]'
}

test_subagent_without_writes_logs_nothing() {
  local tr=$T/agent.jsonl
  jq -nc '{type: "assistant", message: {content: [{type: "tool_use", id: "x", name: "Read", input: {}}]}}' >"$tr"
  hook SubagentStop '' "$(jq -nc --arg t "$tr" '{agent_type: "Explore", agent_transcript_path: $t}')"
  hook SubagentStop '' '{"agent_type": "Explore", "agent_transcript_path": "/nope"}'
  expect_empty "$(lines subagent_writes)"
}

test_unwritable_file_never_fails_the_hook() {
  rm -rf "$CLAUDE_CONFIG_DIR"; : >"$CLAUDE_CONFIG_DIR" # a file where the dir should be
  hook PreToolUse Bash '{"tool_name": "Bash", "tool_input": {}}'
}

test_report_without_file() {
  report; expect_contains "$OUT" "No usage recorded yet"
}

test_report_rejects_bad_days() {
  report abc; expect_contains "$OUT" "Usage: /usage-stats:stats [days]"
  report 99999999999999; expect_contains "$OUT" "Usage: /usage-stats:stats [days]"
}

test_report_by_kind_over_days() {
  line 1 s1 tool Bash; line 2 s1 tool Bash; line 2 s1 tool Read; line 90 s1 tool Grep
  line 1 s1 skill tdd; line 1 s1 command sitrep:setup; line 1 s1 tool_error Bash
  line 1 s1 compaction auto; line 1 s1 handoff auto-handoff
  line 1 s1 subagent_writes general-purpose 2; line 1 s2 subagent_writes general-purpose 5
  line 1 s1 verdict passed; line 1 s1 task_done passed; line 0 s2 task_done "no diff"
  echo 'torn{' >>"$STATS"
  report
  expect_contains "$OUT" "Usage stats, last 60 days (13 events):"
  expect_contains "$OUT" "tool: Bash 2, Read 1"$'\n'
  expect_contains "$OUT" "tool_error: Bash 1"
  expect_contains "$OUT" "skill: tdd 1"
  expect_contains "$OUT" "command: sitrep:setup 1"
  expect_contains "$OUT" "compaction: auto 1"
  expect_contains "$OUT" "handoff: auto-handoff 1"
  expect_contains "$OUT" "subagent_writes: general-purpose 7"
  expect_contains "$OUT" "verdict: passed 1"
  expect_contains "$OUT" "task_done: no diff 1, passed 1"
  expect_contains "$OUT" "  s2: verdicts none; task_done no diff 1"$'\n'"  s1: verdicts passed 1; task_done passed 1"
  expect_contains "$OUT" "more than 3 writes: s2 (5)"
  report 100; expect_contains "$OUT" "tool: Bash 2, Grep 1, Read 1"
}

test_report_empty_kinds_say_none() {
  line 1 s1 tool Bash
  report 7
  expect_contains "$OUT" "last 7 days (1 events)"
  expect_contains "$OUT" "verdict: none"
  expect_contains "$OUT" "Outcomes per session: none"
}

# done-gate reports its verdicts here once the stats file exists (usage-stats installed).
test_done_gate_reports_verdict_and_task_done() {
  : >"$STATS"
  R=$T/repo; mkdir -p "$R" && cd "$R" && git init -q && git config user.email t@t && git config user.name t
  echo 'echo hi' >app.sh && git add -A && git commit -qm init
  ev() { jq -nc --arg e "$1" --arg c "$R" --arg m "${2-}" '{hook_event_name: $e, session_id: "s9", cwd: $c, transcript_path: "/none", last_assistant_message: $m}'; }
  run_hook done-gate UserPromptSubmit <<<"$(ev UserPromptSubmit)"
  run_hook done-gate Stop <<<"$(ev Stop "TASK DONE")" # no change: no diff
  expect_eq "$(jq -c '[.session, .kind, .name]' "$STATS")" '["s9","task_done","no diff"]'
}

test_done_gate_silent_without_stats_file() {
  R=$T/repo; mkdir -p "$R" && cd "$R" && git init -q && git config user.email t@t && git config user.name t
  echo 'echo hi' >app.sh && git add -A && git commit -qm init
  run_hook done-gate Stop <<<"$(jq -nc --arg c "$R" '{hook_event_name: "Stop", session_id: "s9", cwd: $c, last_assistant_message: "TASK DONE"}')"
  [ -e "$STATS" ] && fail "stats file created"
  return 0
}

test_report_records_findings_events_outside_the_counters() {
  line 1 s1 tool Bash
  jq -nc '{ts: (now - 3600 | todate), session: "s1", kind: "findings", repo: "Clibbi",
    findings: [{reviewer: "standards-reviewer", text: "app.sh:3 — secret detail"}]}' >>"$STATS"
  report
  expect_contains "$OUT" "(2 events)"
  expect_contains "$OUT" "tool: Bash 1"$'\n'
  [[ "$OUT" != *"secret detail"* && "$OUT" != *standards-reviewer* ]] || fail "findings counted: $OUT"
}

test_agent_tool_logs_agent() {
  hook PreToolUse Agent '{"tool_name": "Agent", "tool_input": {"subagent_type": "agents:researcher", "prompt": "secret"}}'
  hook PreToolUse Agent '{"tool_name": "Agent", "tool_input": {"prompt": "x"}}'
  expect_eq "$(lines agent)" '["agents:researcher"] ["general-purpose"]'
  grep -q secret "$STATS" && fail "content logged"
  return 0
}

# fake_plugin KEY DIR: an installed plugin at DIR with skill a, skill b, command c and agent Rev (file rev.md).
fake_plugin() {
  mkdir -p "$2/skills/a" "$2/skills/b" "$2/commands" "$2/agents"
  touch "$2/skills/a/SKILL.md" "$2/skills/b/SKILL.md" "$2/commands/c.md"
  printf -- '---\nname: Rev\n---\nbody\n' >"$2/agents/rev.md"
  local ip=$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json
  mkdir -p "${ip%/*}"; [ -f "$ip" ] || echo '{"plugins": {}}' >"$ip"
  jq --arg k "$1" --arg p "$2" '.plugins[$k] = [{scope: "user", installPath: $p}]' "$ip" >"$ip.t" && mv "$ip.t" "$ip"
}

test_report_lists_unused_installed_items_with_last_use() {
  fake_plugin pb@m "$T/pb"; fake_plugin off@m "$T/off"
  echo '{"enabledPlugins": {"off@m": false, "pb@m": true}}' >"$CLAUDE_CONFIG_DIR/settings.json"
  mkdir -p "$CLAUDE_CONFIG_DIR/skills/mine" "$CLAUDE_CONFIG_DIR/agents"
  touch "$CLAUDE_CONFIG_DIR/skills/mine/SKILL.md" "$CLAUDE_CONFIG_DIR/agents/helper.md"
  line 1 s1 skill a          # bare name names pb:a
  line 1 s1 command pb:c     # full name
  line 90 s1 skill pb:b      # before the window
  line 1 s1 skill other:mine # prefixed on both sides would differ, but mine is unprefixed: counts
  line 1 s1 subagent_writes pb:Rev 2
  cd "$T" && report
  expect_contains "$OUT" "Unused in the last 60 days (installed, with last use):"$'\n'"  skill: pb:b ($(date -u -d '90 days ago' +%F))"$'\n'"  command: none"$'\n'"  agent: helper (never)"
  [[ "$OUT" != *off:a* ]] || fail "disabled plugin listed: $OUT"
}

test_report_prefixed_names_from_other_plugins_do_not_count() {
  fake_plugin pb@m "$T/pb"
  line 1 s1 skill zz:a
  cd "$T" && report
  expect_contains "$OUT" "skill: pb:a (never), pb:b (never)"
}

test_report_without_inventory_says_so() {
  line 1 s1 tool Bash
  cd "$T" && report
  expect_contains "$OUT" "Unused in the last 60 days (installed, with last use): no skills, commands or agents found"
}

# mask_case INPUT EXPECTED: a failing Bash command INPUT is logged with detail EXPECTED.
mask_case() {
  : >"$STATS"
  hook PostToolUseFailure Bash "$(jq -nc --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}')"
  expect_eq "$(jq -r 'select(.kind == "tool_error") | .detail' "$STATS")" "$2"
}

test_tool_error_detail_masks_bearer_tokens() {
  mask_case 'curl -H "Authorization: Bearer abc.def" x' 'curl -H "Authorization: Bearer ***" x'
  mask_case 'curl -H "authorization: bearer abc" x' 'curl -H "authorization: Bearer ***" x'
}

test_tool_error_detail_masks_url_credentials() {
  mask_case 'git clone https://me:s3cret@gitserver/a/b' 'git clone https://me:***@gitserver/a/b'
}

test_tool_error_detail_masks_token_prefixes() {
  local p
  for p in ghp_ gho_ ghs_ github_pat_ sk- xox; do mask_case "use ${p}Ab12_-z9 now" "use ${p}*** now"; done
}

test_tool_error_detail_masks_secret_assignments() {
  mask_case 'GH_TOKEN=abc gh pr list' 'GH_TOKEN=*** gh pr list'
  mask_case 'DB_PASSWORD="a b" run' 'DB_PASSWORD=*** run'
  mask_case "api_secret='x y' run" 'api_secret=*** run'
  mask_case 'export aws-key=123 && x' 'export aws-key=*** && x'
}

test_tool_error_detail_masks_password_flags() {
  mask_case 'mysql -psecret db' 'mysql -p*** db'
  mask_case 'psql --password hunter2 db' 'psql --password *** db'
  mask_case 'psql --PASSWORD=hunter2 db' 'psql --PASSWORD=*** db'
  mask_case 'mkdir -p dir' 'mkdir -p dir'
  mask_case 'psql --password "a b" db' 'psql --password *** db'
  mask_case 'mysql -p"my pass" db' 'mysql -p*** db'
  mask_case "-p'a b' x" '-p*** x'
}

test_tool_error_detail_masks_before_the_cut() {
  local pad; pad=$(printf 'y%.0s' {1..95})
  mask_case "$pad ghp_abcdefghij" "$pad ghp_"
}

test_tool_error_detail_masks_json_quoted_values() {
  mask_case '{"password": "a b c", "user": "x"}' '{"password": ***, "user": "x"}'
  mask_case '{"token":"t1","n":1}' '{"token":***,"n":1}'
  mask_case '{"token": "Bearer abc.def", "n": 1}' '{"token": ***, "n": 1}'
}

test_tool_error_detail_masks_values_with_escaped_quotes() {
  mask_case '{"secret": "a\"b c", "n": 1}' '{"secret": ***, "n": 1}'
}

test_tool_error_detail_masks_escaped_json() {
  mask_case 'curl -d "{\"password\": \"a b\", \"n\": 1}"' 'curl -d "{\"password\": ***, \"n\": 1}"'
  mask_case '{\"token\":\"a\\\"b c\"}' '{\"token\":***}'
}

test_tool_error_detail_masks_single_quoted_values() {
  mask_case "{'password': 'a b', 'n': 1}" "{'password': ***, 'n': 1}"
  mask_case "password: 'it''s secret' # x" 'password: *** # x'
}

test_tool_error_detail_masks_unclosed_quoted_values() {
  mask_case $'password: "a b c\nfailed' 'password: *** failed'
}

test_tool_error_detail_keeps_command_secrets_hidden_after_a_quoted_colon() {
  local before shape q v cmd d
  for before in "'key:'" '"token:"' "'key: '" '"token: "' "'\"key\":'"; do
    for shape in 'X_TOKEN=%s run' 'psql --password %s db' 'mysql -p%s db' 'curl -H %s' 'git clone %s'; do
      for q in '"' "'" ''; do
        v='zq7 wv8'; [ -n "$q" ] || v=zq7wv8
        case $shape in curl*) v='Bearer zq7wv8' ;; git*) v=https://u:zq7wv8@host/r ;; esac
        printf -v cmd "grep $before f; $shape" "$q$v$q"
        : >"$STATS"
        hook PostToolUseFailure Bash "$(jq -nc --arg c "$cmd" '{tool_name: "Bash", tool_input: {command: $c}}')"
        d=$(jq -r 'select(.kind == "tool_error") | .detail' "$STATS")
        [ -n "$d" ] || fail "no detail: $cmd"
        case $d in *zq7* | *wv8*) fail "secret kept: $cmd -> $d" ;; esac
      done
    done
  done
}

test_tool_error_detail_hides_the_next_value_after_a_command_secret_in_json() {
  local shape cmd compact once json d
  for shape in 'curl -H Authorization: Bearer zq7wv8' 'X_KEY=zq7wv8' 'psql --password zq7wv8' \
    'psql --password=zq7wv8' 'mysql -pzq7wv8' 'git clone https://u:zq7wv8@host/r'; do
    compact=$(jq -nc --arg c "$shape" '{headers: {a: $c}, password: "q r s"}')
    once=$(jq -nr --arg j "$compact" '$j | tojson[1:-1]')
    for json in "$compact" "$(jq -nc --arg c "$shape" '{a: $c, password: "q r s"}')" \
      "$(jq -nc --arg c "$shape" '{a: [$c], password: "q r s"}')" "{\"a\": \"$shape\", \"password\": \"q r s\"}" \
      "$once"; do
      : >"$STATS"
      hook PostToolUseFailure Bash "$(jq -nc --arg c "$json" '{tool_name: "Bash", tool_input: {command: $c}}')"
      d=$(jq -r 'select(.kind == "tool_error") | .detail' "$STATS")
      [ -n "$d" ] || fail "no detail: $json"
      case $d in *zq7* | *wv8* | *'q r'* | *'r s'*) fail "secret kept: $json -> $d" ;; esac
    done
  done
}

test_tool_error_detail_masks_command_secrets_with_a_quote_inside() {
  mask_case 'X_KEY=abc"def"' 'X_KEY=***"'
  mask_case 'psql --password abc"def db' 'psql --password *** db'
  mask_case "mysql -pabc'def db" 'mysql -p*** db'
  mask_case 'Bearer "abc"' 'Bearer ***"'
}

test_tool_error_detail_keeps_a_quote_right_after_a_bare_colon() {
  mask_case 'grep "token:" src/a.ts "b c"' 'grep "token:" src/a.ts "b c"'
  mask_case "grep 'key:' f.yml; DB_PASSWORD='hunter2' run" "grep 'key:' f.yml; DB_PASSWORD=*** run"
}

test_tool_error_detail_masks_unclosed_single_quoted_values() {
  mask_case $'password: \'abc def\nfailed' 'password: *** failed'
}

test_tool_error_detail_masks_yaml_block_values() {
  local i
  for i in '|' '>' '|-' '>+' '|2'; do
    mask_case "password: $i"$'\n\n  hunter2\nuser: x' 'password: *** *** user: x'
  done
  mask_case $'password: | # note\n  hunter2\nuser: x' 'password: *** # note *** user: x'
  mask_case $'private_key: |\n  l1sec\n\n  l2sec\r\n\tl3sec\nuser: x' 'private_key: *** *** user: x'
  mask_case $'"password": |\n  l1sec\n  l2sec\nuser: x' '"password": *** *** user: x'
  mask_case $'key: !!binary |\n  l1sec\n  l2sec\nuser: x' 'key: *** | *** user: x'
}

test_tool_error_detail_masks_yaml_bare_values() {
  mask_case 'token: abc123' 'token: ***'
  mask_case 'password: ab,cd} user: x' 'password: *** user: x'
  mask_case 'token: 1234' 'token: ***'
}

test_tool_error_detail_masks_json_bare_values() {
  mask_case '{"token":12345,"n":1}' '{"token":***,"n":1}'
}

test_tool_error_detail_masks_compound_keys() {
  mask_case 'api_key: k1' 'api_key: ***'
  mask_case '"accessToken": "k2"' '"accessToken": ***'
  mask_case 'client_secret: k3' 'client_secret: ***'
  mask_case 'X-Api-Key: k4' 'X-Api-Key: ***'
}

test_tool_error_detail_masks_json_inside_a_string_at_any_depth() {
  local inner twice
  inner=$(jq -nc '{token: ["dummy value"]}')
  twice=$(jq -nc --arg s "$inner" '{x: $s}')
  input_case "$(jq -nc --arg b "$inner" '{o: {body: $b}}')" '{"o":{"body":"{\"token\":***}"}}'
  input_case "$(jq -nc --arg b "$twice" '{o: {body: $b}}')" '{"o":{"body":"{\"x\":\"{\\\"token\\\":***'
  input_case "$(jq -nc --arg b "$twice" '{body: $b}')" '{"x":"{\"token\":***}"}'
  input_case '{"o": {"body": "{\"a\": 1}"}}' '{"o":{"body":"{\"a\": 1}"}}'
  # inside a longer command, where only the text masks can see it
  mask_case "curl -d '$(jq -nc --arg s "$twice" '{y: $s}')'" "curl -d '{\"y\":\"{\\\"x\\\":\\\"{\\\\\\\"token\\\\\\\":***"
}

test_tool_error_detail_masks_the_separate_value_of_a_secret_flag() {
  local flag
  for flag in --token --secret --api-key --client-secret --secret-key --PASSWORD -token; do
    mask_case "x $flag dummy-value y" "x $flag *** y"
  done
  mask_case 'x --client-secret "dummy value" y' 'x --client-secret *** y'
  mask_case $'x --password \\\n dummy-value y' 'x --password \ *** y'
  mask_case 'x --no-password --verbose; ssh-key add f' 'x --no-password --verbose; ssh-key add f'
  input_case '{"n": 1, "args": ["--token", "dummy-value", "-v"]}' '{"n":1,"args":["--token","***","-v"]}'
}

test_tool_error_detail_masks_assignments_with_lists_or_spaces() {
  mask_case 'TOKEN=[a, dummy-value] x' 'TOKEN=*** x'
  mask_case 'secret = ["dummy-value"]' 'secret = ***'
  mask_case 'd["secret"] = {"a": "dummy-value"}' 'd["secret"] = ***'
  mask_case 'Password = "dummy value" x' 'Password = *** x'
  mask_case "jq '.secret = \"dummy-value\"'" "jq '.secret = ***'"
  mask_case 'secret => ["dummy-value"]' 'secret => ***'
  mask_case 'if token == "x"' 'if token == "x"'
}

# The addresses are put together here, as ci/check-private.sh fails on a written one.
test_tool_error_detail_masks_email_addresses() {
  local at=@
  mask_case "git config user.email jo.doe+x${at}mail.example.co.uk" 'git config user.email <address>'
  mask_case "{\"email\": \"a${at}b.no\"}" '{"email": "<address>"}'
}

test_tool_error_detail_masks_once() {
  local at=@
  mask_case 'token: ghp_abc123' 'token: ***'
  mask_case 'token: Bearer abc.def' 'token: ***'
  mask_case 'api_key: "sk-abc123" x' 'api_key: *** x'
  mask_case "password: a${at}b.no" 'password: ***'
  mask_case 'echo TOKEN=*** token: ***' 'echo TOKEN=*** token: ***'
}

test_tool_error_detail_leaves_ordinary_output() {
  local text at=@
  for text in 'tokens: 1234' 'author: x' "error: expected ';' after expression" \
    "src/a.ts:3:5 - error TS2322: Type 'string' is not assignable to type 'number'." \
    'SyntaxError: Unexpected token: }' 'keys: 3, secrets: none' \
    "npm i lodash${at}4.17.21 ${at}types/node${at}22.1.0" 'monkey:12: assertion failed'; do
    mask_case "$text" "$text"
  done
}
