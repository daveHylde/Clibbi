# The kit itself: what of the session that runs the suite reaches a test.

test_no_session_variable_reaches_a_test() {
  echo 'test_probe() { expect_eq "${!HERDR_*}|${!CLAUDE_*}" "|"; }' >"$T/probe.test.sh"
  local out
  out=$(HERDR_FAKE_LEAK=x CLAUDE_FAKE_LEAK=x "$REPO/tests/run.sh" "$T/probe.test.sh" 2>&1) || fail "$out"
}
