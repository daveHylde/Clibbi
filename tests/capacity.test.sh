# pb herr-nilsson capacity.sh: one line and a go/hold verdict from heavy's line, CPU pressure, free memory,
# implementation sessions, the 5-hour usage window and a pause in the standing orders.

CAP="$REPO/plugins/pb/skills/herr-nilsson/capacity.sh"

# fake_machine: a /proc with locks, cpu pressure and meminfo, heavy's dir and log, an agents.slice cgroup.
fake_machine() {
  mkdir -p "$T/proc/pressure" "$T/heavy" "$T/cg"
  : >"$T/proc/locks"
  touch "$T/heavy/slot.1" "$T/heavy/slot.2" "$T/heavy/queue"
  printf 'some avg10=5.00 avg60=%s avg300=1.00 total=1\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n' "${1:-12.34}" >"$T/proc/pressure/cpu"
  printf 'MemTotal:       65000000 kB\nMemAvailable:   %s kB\n' "${2:-36700160}" >"$T/proc/meminfo"
  echo 22548578304 >"$T/cg/memory.current"
  : >"$T/jobs.log"
  export CAPACITY_PROC="$T/proc" CAPACITY_HEAVY_DIR="$T/heavy" CAPACITY_HEAVY_LOG="$T/jobs.log" CAPACITY_CGROUP="$T/cg"
  export CAPACITY_NOW=$(date -d '2026-12-19 12:00:00' +%s) HEAVY_SLOTS=2
  export CAPACITY_AGENTS="$T/agents.json" CAPACITY_USAGE="$T/usage.json" CAPACITY_ORDERS="$T/orders.md"
}

agents() { # agents NAME...: herdr agent list output naming these agents
  jq -n '{result: {agents: ($ARGS.positional | map({name: .}))}}' --args "$@" >"$T/agents.json"
}

lock() { # lock FILE [waiter]: an flock on FILE's inode in the fake /proc/locks
  local ino; ino=$(stat -c %i "$1")
  if [ -n "${2-}" ]; then echo "1: -> FLOCK  ADVISORY  WRITE 999 00:2a:$ino 0 EOF" >>"$T/proc/locks"
  else echo "1: FLOCK  ADVISORY  WRITE 999 00:2a:$ino 0 EOF" >>"$T/proc/locks"; fi
}

test_capacity_says_go_with_headroom() {
  fake_machine
  lock "$T/heavy/slot.1"
  echo "2026-12-19 11:50:00 slot=1 others=0 waited=3s ran=9s exit=0 cmd=x" >>"$T/jobs.log"
  OUT=$("$CAP") || fail "exit non-zero on go"
  expect_eq "$OUT" "heavy 1/2 busy, 0 waiting, recent wait 3s · cpu psi some avg60 12% · mem avail 35G · agents.slice 21G · verdict: go"
}

test_capacity_holds_on_a_heavy_line_long_waits_cpu_and_memory() {
  fake_machine 72.5 5242880
  lock "$T/heavy/slot.1"; lock "$T/heavy/slot.2"; lock "$T/heavy/queue"; lock "$T/heavy/queue" waiter
  for w in 80 95 120; do echo "2026-12-19 11:55:00 slot=1 others=2 waited=${w}s ran=9s exit=0 cmd=x" >>"$T/jobs.log"; done
  echo "2026-12-19 10:00:00 slot=1 others=0 waited=0s ran=9s exit=0 cmd=old" >>"$T/jobs.log"
  OUT=$("$CAP") && fail "exit 0 on hold"
  expect_eq "$OUT" "heavy 2/2 busy, 2 waiting, recent wait 95s · cpu psi some avg60 72% · mem avail 5G · agents.slice 21G · verdict: hold (heavy line, heavy waits 95s, cpu psi 72%, mem 5G)"
}

test_capacity_thresholds_come_from_env() {
  fake_machine 30
  CAPACITY_PSI_MAX=20 "$CAP" >/dev/null && fail "CAPACITY_PSI_MAX ignored"
  CAPACITY_MEM_MIN_GB=40 "$CAP" >/dev/null && fail "CAPACITY_MEM_MIN_GB ignored"
  echo "2026-12-19 11:59:00 slot=1 others=0 waited=10s ran=9s exit=0 cmd=x" >>"$T/jobs.log"
  CAPACITY_WAIT_MAX_S=5 "$CAP" >/dev/null && fail "CAPACITY_WAIT_MAX_S ignored"
  "$CAP" >/dev/null || fail "defaults hold at psi 30"
}

test_capacity_holds_at_the_session_ceiling_except_for_a_ticket() {
  fake_machine
  agents herr-nilsson-r spec1-owner spec2-owner spec3-owner
  OUT=$("$CAP") && fail "exit 0 at 3/3 sessions"
  expect_contains "$OUT" "sessions 3/3 · verdict: hold (sessions 3/3)"
  OUT=$("$CAP" --ticket) || fail "--ticket held on the session ceiling: $OUT"
  expect_contains "$OUT" "sessions 3/3 · verdict: go"
  CAPACITY_SESSIONS_MAX=4 "$CAP" >/dev/null || fail "CAPACITY_SESSIONS_MAX ignored"
}

test_capacity_counts_track_sessions() {
  fake_machine
  agents herr-nilsson-r specabc-22-owner spec2-owner spec3-owner
  OUT=$("$CAP") && fail "exit 0 at 3/3 sessions"
  expect_contains "$OUT" "sessions 3/3"
}

test_capacity_holds_within_the_usage_reserve_even_for_a_ticket() {
  fake_machine
  jq -n --argjson r $((CAPACITY_NOW + 3600)) '{used_percentage: 70.4, resets_at: $r}' >"$CAPACITY_USAGE"
  OUT=$("$CAP" --ticket) && fail "exit 0 at 70% used"
  expect_contains "$OUT" "usage window 70% · verdict: hold (usage window 70%, reserve 30%)"
  CAPACITY_RESERVE_PCT=20 "$CAP" >/dev/null || fail "CAPACITY_RESERVE_PCT ignored"
  jq -n --argjson r $((CAPACITY_NOW - 60)) '{used_percentage: 99, resets_at: $r}' >"$CAPACITY_USAGE"
  OUT=$("$CAP") || fail "a past window still held: $OUT"
  [[ $OUT != *"usage window"* ]] || fail "a past window shown: $OUT"
}

test_capacity_holds_on_a_pause_in_the_standing_orders() {
  fake_machine
  printf '# orders\n- pause: release freeze\n' >"$CAPACITY_ORDERS"
  OUT=$("$CAP" --ticket) && fail "exit 0 while paused"
  expect_contains "$OUT" "verdict: hold (paused)"
  printf '# orders\n- merge mode: auto\n' >"$CAPACITY_ORDERS"
  "$CAP" >/dev/null || fail "held without a pause line"
}

test_capacity_never_fails_when_it_cannot_read_a_signal() {
  export CAPACITY_PROC="$T/none" CAPACITY_HEAVY_DIR="$T/none" CAPACITY_HEAVY_LOG="$T/none" CAPACITY_CGROUP="$T/none"
  export CAPACITY_AGENTS="$T/none" CAPACITY_USAGE="$T/none" CAPACITY_ORDERS="$T/none"
  OUT=$("$CAP" 2>&1) || fail "failed without signals"
  expect_eq "$OUT" "verdict: go"
}

test_capacity_reads_run_heavy_when_it_exists_else_the_runtime_dir() {
  unshare -rm true 2>/dev/null || { echo "(skip) no user namespaces, /run/heavy not tested"; return 0; }
  OUT=$(env -u CAPACITY_HEAVY_DIR CAPACITY_AGENTS=/nonexistent XDG_RUNTIME_DIR=/run/u HEAVY_SLOTS=2 unshare -rm bash -c '
    set -e
    mount -t tmpfs t /run
    mkdir -p /run/u/heavy && touch /run/u/heavy/slot.1 && exec 8</run/u/heavy/slot.1 && flock 8
    bash "$1" || true
    mkdir /run/heavy && touch /run/heavy/slot.1 /run/heavy/slot.2 && exec 9</run/heavy/slot.1 7</run/heavy/slot.2 && flock 9 && flock 7
    bash "$1" || true' _ "$CAP" | grep -o 'heavy ./2 busy')
  expect_eq "$OUT" "heavy 1/2 busy
heavy 2/2 busy"
}

test_capacity_leaves_out_a_heavy_dir_it_cannot_enter() {
  [ "$(id -u)" = 0 ] && { echo "(skip) root enters any directory"; return 0; }
  fake_machine
  chmod 0 "$T/heavy"
  OUT=$("$CAP")
  chmod 700 "$T/heavy"
  expect_eq "$OUT" "cpu psi some avg60 12% · mem avail 35G · agents.slice 21G · verdict: go"
}
