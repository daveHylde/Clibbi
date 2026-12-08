# skills: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/skills/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner autoship catch context7-mcp; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in autoship catch; do
    grep -qx 'disable-model-invocation: true' "$SKILLS/$s/SKILL.md" || fail "$s is model-invocable"
  done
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
