# skills: the plugin ships Pibbi's own skills, adapted to Claude Code tool names.

SKILLS="$REPO/plugins/skills/skills"

test_ships_the_pibbi_skills_with_matching_names() {
  for s in spec-branch autoship catch context7-mcp; do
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

test_to_spec_and_to_tickets_exist_once_and_self_contained() {
  local s
  for s in to-spec to-tickets; do
    [ ! -e "$REPO/plugins/matt-skills/skills/engineering/$s" ] || fail "matt-skills still ships $s"
    grep -q '^## Process' "$REPO/plugins/skills/commands/$s.md" || fail "$s command lacks the upstream steps"
    ! grep -q "Use the \`$s\` skill" "$REPO/plugins/skills/commands/$s.md" || fail "$s command still loads the skill"
  done
}
