# agents: subagent definitions. Reviewers read only and list findings in one line format;
# prove-it-works runs the real thing and ends with a verdict line.

AGENTS="$REPO/plugins/agents/agents"
REVIEWERS=(combined-reviewer standards-reviewer spec-reviewer)

# Case-insensitive: Explore keeps its capital to replace the built-in agent.
test_every_agent_name_matches_its_file() {
  local f
  for f in "$AGENTS"/*.md; do
    expect_eq "$(sed -n 's/^name: //p' "$f" | head -1 | tr A-Z a-z)" "$(basename "$f" .md)"
  done
}

test_reviewers_ship_read_only_with_the_finding_line_format() {
  local a f tools
  for a in "${REVIEWERS[@]}"; do
    f="$AGENTS/$a.md"
    [ -f "$f" ] || fail "missing $a.md"
    tools=$(sed -n 's/^tools: //p' "$f")
    expect_contains "$tools" "Read"
    [[ "$tools" =~ (Edit|Write|NotebookEdit|Agent) ]] && fail "$a may write or delegate: $tools"
    grep -q 'Modify no files' "$f" || fail "$a body lacks the no-modify rule"
    grep -qF -- '`- <file>:<line> — <short text>`' "$f" || fail "$a lacks the finding line format"
  done
}

test_spec_reviewer_quotes_the_spec_line_behind_each_finding() {
  grep -q 'quote the spec line' "$AGENTS/spec-reviewer.md" || fail "spec-reviewer does not quote the spec"
}

test_prove_it_works_ends_with_a_verdict_line() {
  local f="$AGENTS/prove-it-works.md"
  [ -f "$f" ] || fail "missing prove-it-works.md"
  grep -qF '`VERDICT: PASS` or `VERDICT: FAIL`' "$f" || fail "prove-it-works lacks the verdict line"
  grep -q 'proveItWorks' "$f" || fail "prove-it-works does not follow a named proveItWorks skill"
}

test_no_old_agent_name_outside_changelogs() {
  local hits
  hits=$(cd "$REPO" && git grep -nIE '(light|correctness)-reviewer|verifier' -- . ':!**/CHANGELOG.md' ':!tests/agents.test.sh')
  [ -z "$hits" ] || fail "old agent names left:
$hits"
}

test_glossary_defines_the_gate_vocabulary() {
  local t
  for t in Verification "Code review" "Done gate" Check "Prove it works"; do
    grep -q "^\*\*$t\*\*:" "$REPO/GLOSSARY.md" || fail "GLOSSARY.md lacks $t"
  done
}
