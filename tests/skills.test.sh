# skills: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/skills/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner autoship catch spec-n-ticket context7-mcp; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in autoship catch spec-n-ticket; do
    grep -qx 'disable-model-invocation: true' "$SKILLS/$s/SKILL.md" || fail "$s is model-invocable"
  done
}

test_spec_n_ticket_stops_on_cancel_at_the_spec_step() {
  local f="$SKILLS/spec-n-ticket/SKILL.md"
  grep -q '/to-spec' "$f" || fail "spec-n-ticket does not run /to-spec"
  grep -q '/to-tickets' "$f" || fail "spec-n-ticket does not run /to-tickets"
  grep -qiE 'cancel.*stop|stop.*cancel' "$f" || fail "spec-n-ticket does not stop on cancel at the spec step"
}

test_no_pi_tool_names_or_paths_remain() {
  local hits
  hits=$(grep -rnE 'ask_user_question|verify_gate|~/\.agents/|\.agents/skills|\(Pi\)' "$SKILLS" || true)
  expect_empty "$hits"
}

test_to_spec_and_to_tickets_ship_once_under_upstream_names() {
  local s
  for s in to-spec to-tickets; do
    [ -f "$REPO/plugins/matt-skills/skills/engineering/$s/SKILL.md" ] || fail "matt-skills lacks $s"
    [ ! -e "$REPO/plugins/skills/commands/$s.md" ] || fail "skills plugin still ships $s"
  done
  [ ! -e "$REPO/plugins/matt-skills/commands" ] || fail "matt-skills still ships wrapper commands"
}
