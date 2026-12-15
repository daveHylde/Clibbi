# pb: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/pb/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner shippediduda catch spec-n-ticket context7-mcp retro; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in shippediduda catch spec-n-ticket retro; do
    grep -qx 'disable-model-invocation: true' "$SKILLS/$s/SKILL.md" || fail "$s is model-invocable"
  done
}

test_autoship_and_ship_fix_are_named_only_in_history() {
  expect_empty "$(git -C "$REPO" grep -lE 'autoship|ship-fix' -- . ':!*CHANGELOG.md' ':!tests/skills.test.sh')"
  [ ! -e "$SKILLS/autoship" ] || fail "autoship skill still exists"
  [ ! -e "$REPO/plugins/pb/commands/ship-fix.md" ] || fail "ship-fix command still exists"
}

test_shippediduda_hands_review_to_the_done_gate_and_bounds_its_loop() {
  local f="$SKILLS/shippediduda/SKILL.md"
  grep -q '`CODE REVIEW`' "$f" || fail "shippediduda does not end its pre-PR step with CODE REVIEW"
  grep -q 'third failed round on one cause' "$f" || fail "shippediduda lacks the per-cause bound"
  grep -q 'sixth round overall' "$f" || fail "shippediduda lacks the overall bound"
  grep -q '.claude/skills/shippediduda/SKILL.md' "$f" || fail "shippediduda lacks the local-wins override"
  grep -q -- '--match-head-commit' "$f" || fail "shippediduda does not merge on one head SHA"
  grep -q 'wt remove' "$f" || fail "shippediduda does not remove the worktree with wt"
  if grep -qiE 'pibbi|verify_gate' "$f"; then fail "shippediduda refers back to Pibbi"; fi
}

test_spec_n_ticket_stops_on_cancel_at_the_spec_step() {
  local f="$SKILLS/spec-n-ticket/SKILL.md"
  grep -q '/to-spec' "$f" || fail "spec-n-ticket does not run /to-spec"
  grep -q '/to-tickets' "$f" || fail "spec-n-ticket does not run /to-tickets"
  grep -qiE 'cancel.*stop|stop.*cancel' "$f" || fail "spec-n-ticket does not stop on cancel at the spec step"
  grep -q 'auto-handoff' "$f" && fail "spec-n-ticket hands off to implementation"
  true
}

test_to_tickets_writes_tickets_only() {
  grep -q '\*\*Tickets only.\*\*' "$SKILLS/to-tickets/SKILL.md" || fail "to-tickets does not say it writes tickets only"
  grep -q 'Tickets only' "$SKILLS/spec-owner/SKILL.md" || fail "spec-owner does not keep /to-tickets to tickets"
}

test_retro_reads_transcripts_and_turns_repeated_findings_into_checks() {
  local f="$SKILLS/retro/SKILL.md"
  grep -qF '${CLAUDE_CONFIG_DIR:-~/.claude}/projects' "$f" || fail "retro does not name the transcript location"
  grep -q 'clibbi-stats.jsonl' "$f" || fail "retro does not read clibbi-stats.jsonl"
  grep -q '"kind": "findings"' "$f" || fail "retro does not name the findings event"
  grep -qiE 'deterministic check' "$f" || fail "retro does not propose a deterministic check"
  grep -qE 'lint rule.*test.*script' "$f" || fail "retro does not name lint rule, test or script"
  grep -q 'order of severity' "$f" || fail "retro does not order candidates by severity"
}

test_no_pi_tool_names_or_paths_remain() {
  local hits
  hits=$(grep -rnE 'ask_user_question|verify_gate|~/\.agents/|\.agents/skills|\(Pi\)' "$SKILLS" || true)
  expect_empty "$hits"
}

MATT_SKILLS="ask-matt codebase-design code-review diagnosing-bugs domain-modeling grill-with-docs implement
  implement-spec improve-codebase-architecture pr prototype research retro setup-matt-pocock-skills tdd to-spec
  to-tickets triage wayfinder wizard chief-of-staff claude-handoff loop-me perfect-docs setup-ts-deep-modules
  software-factory writing-beats writing-fragments writing-shape git-guardrails-claude-code migrate-to-shoehorn
  scaffold-exercises setup-pre-commit grilling grill-me handoff teach to-questionnaire wait-what writing-for-agents"

test_forked_matt_pocock_skills_ship_flat_in_the_skills_plugin() {
  local s n=0
  for s in $MATT_SKILLS; do
    n=$((n + 1))
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
  expect_eq "$n" 40
  [ -f "$SKILLS/wizard/template.sh" ] || fail "wizard lost its template"
  expect_empty "$(find "$SKILLS" -name openai.yaml -o -name README.md)"
}

test_forked_skills_ship_upstream_license_and_attribution() {
  local d="$REPO/plugins/pb"
  grep -q 'Copyright (c) 2026 Matt Pocock' "$d/LICENSE-matt-pocock-skills" || fail "upstream license missing"
  grep -q 'github.com/mattpocock/skills' "$d/THIRD-PARTY.md" || fail "THIRD-PARTY lacks the upstream repo"
  grep -q 'fe3b143d813e0d9f0b22531e4e4c5f239745d643' "$d/THIRD-PARTY.md" || fail "THIRD-PARTY lacks the forked commit"
  [ ! -e "$REPO/plugins/matt-skills" ] || fail "matt-skills plugin still exists"
  [ ! -e "$REPO/ci/check-matt-skills.sh" ] || fail "pin check still exists"
}

test_matt_skills_plugin_is_named_only_in_history() {
  expect_empty "$(git -C "$REPO" grep -l matt-skills -- . ':!*CHANGELOG.md' ':!plugins/pb/THIRD-PARTY.md' ':!tests/skills.test.sh' ':!tests/sitrep-setup.test.sh')"
}

test_code_review_skill_hands_the_review_to_the_done_gate() {
  local f="$SKILLS/code-review/SKILL.md"
  grep -q '`CODE REVIEW`' "$f" || fail "code-review does not end with CODE REVIEW"
  if grep -qiE 'sub-?agent|parallel|Agent tool' "$f"; then fail "code-review still launches its own reviewers"; fi
  expect_empty "$(ls "$SKILLS/code-review" | grep -vx SKILL.md)"
}

test_review_branch_command_does_not_exist() {
  expect_empty "$(git -C "$REPO" ls-files | grep -i 'review-branch')"
}

test_spec_flow_launches_no_reviewer_per_ticket() {
  local s hits
  for s in spec-owner spec-branch implement implement-spec; do
    hits=$(grep -nE 'combined-reviewer|standards-reviewer|spec-reviewer|reviewer (sub)?agents?|combined review' "$SKILLS/$s/SKILL.md" || true)
    expect_empty "$hits"
  done
  if grep -q '"code-review"' "$SKILLS/implement/SKILL.md"; then fail "implement still runs code-review per ticket"; fi
  grep -q '`TASK DONE`' "$SKILLS/spec-owner/SKILL.md" || fail "spec-owner implementers do not end with TASK DONE"
}

test_spec_branch_names_code_review_as_the_single_review() {
  local f="$SKILLS/spec-branch/SKILL.md"
  grep -q '`CODE REVIEW`' "$f" || fail "spec-branch does not end the spec with CODE REVIEW"
  grep -qiE "single (code )?review|one (code )?review" "$f" || fail "spec-branch does not call CODE REVIEW the spec's single review"
  grep -q '`CODE REVIEW`' "$SKILLS/implement-spec/SKILL.md" || fail "implement-spec does not end the spec with CODE REVIEW"
}
