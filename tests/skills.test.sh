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
