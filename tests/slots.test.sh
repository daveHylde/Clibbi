# pb herr-nilsson slots.mts: the machine's slots, against stand-in herdr, in temp dirs, with a set clock.

SLOTS="$REPO/plugins/pb/skills/herr-nilsson/slots.mts"
NOW=1800000000

# fake_slots: config, state, heavy and HOME under $T, a fake herdr listing $T/agents.json and a repo checkout.
fake_slots() {
  mkdir -p "$T/bin" "$T/config/slots" "$T/state" "$T/heavy" "$T/home"
  export HOME="$T/home" XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" SLOTS_HEAVY_DIR="$T/heavy"
  export SLOTS_NOW=$NOW PATH="$T/bin:$PATH" T
  printf '#!/bin/bash\n[ "$1 $2" = "agent list" ] && cat "$T/agents.json"\n' >"$T/bin/herdr"
  chmod +x "$T/bin/herdr"
  echo '{"result":{"agents":[]}}' >"$T/agents.json"
  checkout r; checkout other
  cd "$T/r" || exit 1
}
checkout() { git init -q "$T/$1" && git -C "$T/$1" remote add origin "https://github.com/o/$1.git"; }
machine_file() { printf '%s' "$1" >"$T/config/slots/$(uname -n).json"; }
herdr_shows() { # herdr_shows NAME:STATUS:REPO...
  jq -n '{result: {agents: [$ARGS.positional[] | split(":") | {name: .[0], agent_status: .[1], cwd: "\(env.T)/\(.[2])"}]}}' \
    --args "$@" >"$T/agents.json"
}
slots() { OUT=$("$SLOTS" "$@" 2>"$T/err"); CODE=$?; ERR=$(cat "$T/err"); }
claim() { slots claim spec --spec "$1" "${@:2}"; }
used() { slots status --json; jq .spec.used <<<"$OUT"; }
records() { cat "$T/state/slots/specs.json"; }

test_the_machine_file_gives_its_numbers() {
  fake_slots; machine_file '{"spec": 10, "agent": 24, "heavy": 2, "unfinishedSpecs": 20}'
  slots status --json
  expect_eq "$CODE $OUT$ERR" '0 {"spec":{"used":0,"total":10},"agent":{"total":24},"heavy":{"used":0,"total":2},"unfinishedSpecs":{"limit":20}}'
}

test_no_machine_file_gives_the_defaults_without_a_warning() {
  fake_slots
  slots status
  expect_eq "$OUT" "spec slots 0/5 · agent slots 12 in all · heavy slots 0/2 · unfinished specs limit 10"
  expect_empty "$ERR"
}

test_a_broken_machine_file_gives_the_defaults_and_a_warning() {
  fake_slots
  for bad in '{nope' '{"spec":-1,"agent":1,"heavy":1,"unfinishedSpecs":1}' '{"spec":1.5,"agent":1,"heavy":1,"unfinishedSpecs":1}' 'null'; do
    machine_file "$bad"
    slots status --json
    expect_eq "$CODE $(jq -c '[.spec.total,.agent.total,.heavy.total,.unfinishedSpecs.limit]' <<<"$OUT")" "0 [5,12,2,10]"
    expect_contains "$ERR" "using 5 spec, 12 agent, 2 heavy, 10 unfinished specs"
  done
}

test_an_unreadable_heavy_directory_leaves_the_heavy_count_out() {
  fake_slots; touch "$T/heavy/slot.1"; chmod 000 "$T/heavy"
  slots status --json
  JSON="$CODE $(jq -c .heavy <<<"$OUT" 2>/dev/null)"
  slots status
  chmod 700 "$T/heavy"
  expect_eq "$JSON" '0 {"total":2}'
  expect_eq "$CODE $OUT" "0 spec slots 0/5 · agent slots 12 in all · heavy slots 2 in all · unfinished specs limit 10"
}

test_heavy_slots_in_use_are_read_from_heavys_locks() {
  fake_slots; touch "$T/heavy/slot.1" "$T/heavy/slot.2"
  exec 8<"$T/heavy/slot.2"; flock 8
  slots status --json
  expect_eq "$(jq -c .heavy <<<"$OUT")" '{"used":1,"total":2}'
}

test_a_claim_with_no_free_slot_exits_3_and_says_why() {
  fake_slots; machine_file '{"spec":1,"agent":1,"heavy":1,"unfinishedSpecs":1}'
  claim 1; expect_eq "$CODE" 0
  claim 1; expect_eq "$CODE $(used)" "0 1"
  claim 2; expect_eq "$CODE" 3
  expect_contains "$ERR" "no free spec slot"
  slots release spec --spec 1; expect_eq "$CODE $(used)" "0 0"
  claim abc-22; expect_eq "$CODE $(records)" "0 [{\"repo\":\"o/r\",\"spec\":\"ABC-22\",\"at\":${NOW}000}]"
}

test_a_track_spec_is_written_by_its_key_and_holds_one_slot_with_its_session() {
  fake_slots; machine_file '{"spec":1,"agent":1,"heavy":1,"unfinishedSpecs":1}'
  claim abc-22
  herdr_shows specabc-22-owner:working:r
  expect_eq "$(used)" 1
  claim abc-23; expect_eq "$CODE" 3
  expect_contains "$ERR" "o/r ABC-23 waits"
  expect_contains "$ERR" "held by o/r ABC-22"
  claim 7; expect_contains "$ERR" "o/r#7 waits"
}

test_the_record_format_is_pibbis() {
  fake_slots; machine_file '{"spec":2,"agent":1,"heavy":1,"unfinishedSpecs":1}'
  mkdir -p "$T/state/slots"
  # As Pibbi writes specs.json: a JSON array of repo, spec and time in milliseconds.
  printf '[{"repo":"O/Pi","spec":7,"at":%s000}]' $((NOW - 30)) >"$T/state/slots/specs.json"
  claim 42
  expect_eq "$CODE $(records)" "0 [{\"repo\":\"O/Pi\",\"spec\":7,\"at\":$((NOW - 30))000},{\"repo\":\"o/r\",\"spec\":42,\"at\":${NOW}000}]"
  claim 43; expect_eq "$CODE" 3
  [ -e "$T/state/slots/lock" ] || fail "no lock file"
}

test_a_claim_holds_for_2_minutes_and_a_working_session_for_as_long_as_it_works() {
  fake_slots
  claim 1
  SLOTS_NOW=$((NOW + 119)); expect_eq "$(used)" 1
  SLOTS_NOW=$((NOW + 120)); expect_eq "$(used)" 0
  herdr_shows spec1-owner:working:r
  SLOTS_NOW=$((NOW + 600)); expect_eq "$(used)" 1
  # Renewed in the shared records, so Pibbi counts it too.
  expect_eq "$(records)" "[{\"repo\":\"o/r\",\"spec\":1,\"at\":$((NOW + 600))000}]"
}

test_an_idle_done_or_blocked_session_holds_no_slot() {
  fake_slots
  for status in idle done blocked; do
    herdr_shows spec1-owner:working:r; expect_eq "$(used)" 1
    herdr_shows spec1-owner:$status:r; expect_eq "$status $(used)" "$status 0"
  done
}

test_a_claim_outlives_a_session_that_worked_and_went_idle_within_its_2_minutes() {
  fake_slots; claim 1
  herdr_shows spec1-owner:working:r; SLOTS_NOW=$((NOW + 10)); expect_eq "$(used)" 1
  herdr_shows spec1-owner:idle:r
  SLOTS_NOW=$((NOW + 60)); expect_eq "$(used)" 1
  SLOTS_NOW=$((NOW + 121)); expect_eq "$(used)" 0
}

test_the_same_issue_in_two_repos_counts_as_two_specs() {
  fake_slots
  herdr_shows spec1-owner:working:r spec1-owner:working:other specabc-22-owner:working:r herr-nilsson-r:working:r
  expect_eq "$(used)" 3
  claim 1; expect_eq "$CODE $(used)" "0 3"
}

test_claims_at_once_never_go_over_the_machines_number() {
  fake_slots; machine_file '{"spec":3,"agent":1,"heavy":1,"unfinishedSpecs":1}'
  for i in $(seq 1 12); do
    (cd "$T/$([ $((i % 2)) = 0 ] && echo r || echo other)" && "$SLOTS" claim spec --spec "$i" >/dev/null 2>&1; echo $? >>"$T/codes") &
  done
  wait
  expect_eq "$(sort "$T/codes" | uniq -c | xargs)" "3 0 9 3"
  expect_eq "$(records | jq length)" 3
}

test_unreadable_slots_fail_with_the_reason() {
  fake_slots
  mkdir -p "$T/state/slots"; echo 'garbage' >"$T/state/slots/specs.json"
  claim 1; expect_eq "$CODE" 1
  expect_contains "$ERR" "slots:"
  expect_eq "$(records)" garbage
  rm "$T/state/slots/specs.json"; echo 'no server' >"$T/agents.json"
  claim 1; expect_eq "$CODE" 1
  expect_contains "$ERR" "herdr"
}

test_pause_prints_the_reason_in_the_repos_standing_orders() {
  fake_slots
  slots pause; expect_eq "$CODE [$OUT]" "0 []"
  mkdir -p "$T/home/.claude/herr-nilsson"
  printf '# orders\n- pause: release freeze\n' >"$T/home/.claude/herr-nilsson/o_r.orders.md"
  slots pause; expect_eq "$OUT" "paused: release freeze"
}

test_bad_arguments_exit_2() {
  fake_slots
  for args in "" "claim spec" "claim spec --spec x" "claim agent --spec 1" "status --yaml"; do
    slots $args; expect_eq "$args: $CODE" "$args: 2"
  done
}
