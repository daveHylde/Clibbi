# pb herr-nilsson capacity.sh: the slots line tingfinn's board shows, from slots.mts.

CAP="$REPO/plugins/pb/skills/herr-nilsson/capacity.sh"

fake_machine() { # fake_machine SPECS
  mkdir -p "$T/bin" "$T/config/slots" "$T/heavy" "$T/home/.claude/herr-nilsson" "$T/r"
  export HOME="$T/home" XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" SLOTS_HEAVY_DIR="$T/heavy" PATH="$T/bin:$PATH" T
  printf '{"spec":%s,"agent":12,"heavy":2,"unfinishedSpecs":10}' "$1" >"$T/config/slots/$(uname -n).json"
  printf '#!/bin/bash\necho %s\n' "'"'{"data":{"repository":{"refs":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}'"'" >"$T/bin/gh"
  chmod +x "$T/bin/gh"
  git init -q "$T/r" && git -C "$T/r" remote add origin https://github.com/o/r.git
  cd "$T/r" || exit 1
}
working() { # spec 1 holds a spec slot, claimed just now
  mkdir -p "$T/state/slots"
  jq -n --argjson at "$(date +%s%3N)" '[{repo: "o/r", spec: 1, at: $at}]' >"$T/state/slots/specs.json"
}

test_capacity_prints_the_slots_in_use_and_says_go() {
  fake_machine 2; working
  touch "$T/heavy/slot.1"; exec 8<"$T/heavy/slot.1"; flock 8
  OUT=$("$CAP") || fail "exit non-zero on go: $OUT"
  expect_eq "$OUT" "spec slots 1/2 · heavy slots 1/2 · verdict: go"
}

test_capacity_leaves_out_a_heavy_count_it_cannot_read() {
  fake_machine 2; touch "$T/heavy/slot.1"; chmod 000 "$T/heavy"
  OUT=$("$CAP"); CODE=$?
  chmod 700 "$T/heavy"
  expect_eq "$CODE $OUT" "0 spec slots 0/2 · heavy slots 2 in all · verdict: go"
}

test_capacity_holds_when_no_spec_slot_is_free() {
  fake_machine 1; working
  OUT=$("$CAP") && fail "exit 0 with no free slot"
  expect_eq "$OUT" "spec slots 1/1 · heavy slots 0/2 · verdict: hold (no free spec slot)"
}

test_capacity_holds_on_a_pause_in_the_standing_orders() {
  fake_machine 2
  echo '- pause: release freeze' >"$T/home/.claude/herr-nilsson/o_r.orders.md"
  OUT=$("$CAP") && fail "exit 0 while paused"
  expect_eq "$OUT" "spec slots 0/2 · heavy slots 0/2 · verdict: hold (paused: release freeze)"
}

test_capacity_says_when_the_slots_cannot_be_read() {
  fake_machine 2; mkdir -p "$T/state/slots"; echo nope >"$T/state/slots/specs.json"
  OUT=$("$CAP" 2>/dev/null); CODE=$?
  expect_eq "$CODE $OUT" "2 slots cannot be read"
}
