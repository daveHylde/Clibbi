# agents: subagent definitions; light-reviewer is the verify gate's read-only one-pass review.

AGENTS="$REPO/plugins/agents/agents"

# Case-insensitive: Explore keeps its capital to replace the built-in agent.
test_every_agent_name_matches_its_file() {
  local f
  for f in "$AGENTS"/*.md; do
    expect_eq "$(sed -n 's/^name: //p' "$f" | head -1 | tr A-Z a-z)" "$(basename "$f" .md)"
  done
}

test_light_reviewer_ships_read_only() {
  local f="$AGENTS/light-reviewer.md" tools
  [ -f "$f" ] || fail "missing light-reviewer.md"
  tools=$(sed -n 's/^tools: //p' "$f")
  expect_contains "$tools" "Read"
  [[ "$tools" =~ (Edit|Write|NotebookEdit|Agent) ]] && fail "light-reviewer may write or delegate: $tools"
  grep -q 'Modify no files' "$f" || fail "light-reviewer body lacks the no-modify rule"
}
