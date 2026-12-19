# pb lille-gubben capacity.sh: one line and a go/hold verdict from heavy's line, CPU pressure and free memory.

CAP="$REPO/plugins/pb/skills/lille-gubben/capacity.sh"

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

test_capacity_never_fails_when_it_cannot_read_a_signal() {
  export CAPACITY_PROC="$T/none" CAPACITY_HEAVY_DIR="$T/none" CAPACITY_HEAVY_LOG="$T/none" CAPACITY_CGROUP="$T/none"
  OUT=$("$CAP" 2>&1) || fail "failed without signals"
  expect_eq "$OUT" "verdict: go"
}
