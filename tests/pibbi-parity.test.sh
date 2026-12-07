# ci/check-pibbi-parity.sh: passes on a matching Pibbi, names the part that drifted otherwise.
# Uses the Pibbi checkout in $PIBBI_DIR when set, else clones Pibbi main.

# pibbi: copy of Pibbi in $T/pibbi.
pibbi() {
  if [ -n "${PIBBI_DIR-}" ]; then cp -r "$PIBBI_DIR" "$T/pibbi"
  else git clone -q --depth 1 https://github.com/daveHylde/Pibbi "$T/pibbi" || fail "cannot clone Pibbi"; fi
}

# parity: run the check against $T/pibbi; sets OUT, ERR, CODE.
parity() {
  CODE=0
  OUT=$("$REPO/ci/check-pibbi-parity.sh" "$T/pibbi" 2>"$T/err") || CODE=$?
  ERR=$(cat "$T/err")
}

test_passes_on_pibbi_main() {
  pibbi; parity
  [ "$CODE" -eq 0 ] || fail "exit $CODE: $ERR"
  expect_contains "$OUT" "In parity with Pibbi main"
}

test_rule_marker_drift_fails() {
  pibbi
  sed -i 's/never pgrep -f or pkill -f a pattern/never pgrep a pattern/' "$T/pibbi/extensions/core-rules.ts"
  parity
  expect_eq "$CODE" 1
  expect_contains "$ERR" "DRIFT (rules)"
  expect_contains "$ERR" "never pgrep a pattern"
}

test_rule_tool_names_are_ignored_but_text_is_not() {
  pibbi
  sed -i 's/hard bug → Diagnoser/hard bugs → Diagnoser/' "$T/pibbi/extensions/core-rules.ts"
  parity
  expect_eq "$CODE" 1
  expect_contains "$ERR" "hard bugs → diagnoser"
}

test_matt_pin_drift_fails() {
  pibbi
  sed -i '/^## Matt Pocock/,/^## /s/`[0-9a-f]\{40\}`/`0000000000000000000000000000000000000000`/' "$T/pibbi/THIRD-PARTY.md"
  parity
  expect_eq "$CODE" 1
  expect_contains "$ERR" "DRIFT (matt)"
  expect_contains "$ERR" "Pibbi pins 0000000000000000000000000000000000000000"
}

test_nudge_threshold_drift_fails() {
  pibbi
  sed -i 's/^export const HANDOFF = .*/export const HANDOFF = 180_000;/' "$T/pibbi/extensions/context-nudge-lib.ts"
  parity
  expect_eq "$CODE" 1
  expect_contains "$ERR" "DRIFT (nudge)"
  expect_contains "$ERR" "hand-off 180000"
}

test_implement_delta_drift_fails() {
  pibbi
  echo "- **Extra.** A bullet only Pibbi has." >>"$T/pibbi/prompts/implement-spec.md"
  parity
  expect_eq "$CODE" 1
  expect_contains "$ERR" "DRIFT (delta)"
  expect_contains "$ERR" "work-spec.md bullets differ"
}
