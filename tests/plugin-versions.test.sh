# ci/check-plugin-versions.sh: a PR that changes a plugin raises its version above the base ref's.

# A repo in $T/repo with the script, plugin `a` at 0.1.0 on main, and a branch `work` checked out.
setup_versions() {
  mkdir -p "$T/repo/ci" && cd "$T/repo" && git init -q -b main && git config user.email t@t && git config user.name t
  cp "$REPO/ci/check-plugin-versions.sh" ci/
  plugin a 0.1.0; commit init; git checkout -qb work
}
# plugin NAME VERSION: its plugin.json at VERSION, with a matching top changelog section.
plugin() {
  mkdir -p "plugins/$1/.claude-plugin"
  printf '{"name": "%s", "version": "%s"}\n' "$1" "$2" >"plugins/$1/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## %s - 2026-01-02\n\n- Change.\n' "$2" >"plugins/$1/CHANGELOG.md"
}
commit() { git add -A && git commit -qm "$1"; }
check() { OUT=$(ci/check-plugin-versions.sh "$@" 2>&1); CODE=$?; }

test_two_branches_claim_one_version_and_the_second_to_land_fails() {
  setup_versions
  plugin a 0.2.0; echo one >plugins/a/one; commit one
  git checkout -q main; git checkout -qb other; plugin a 0.2.0; echo two >plugins/a/two; commit two
  check main; expect_eq "$CODE" 0
  git checkout -q main; git merge -q work; git checkout -q other
  check main; expect_eq "$CODE" 1
  expect_contains "$OUT" "a: version 0.2.0 is not higher than 0.2.0 on main"
  # As CI sees it: the PR merged into main.
  git merge -q main -m merge; check main; expect_eq "$CODE" 1
}

test_higher_is_semver_order_against_the_base_tip() {
  setup_versions
  plugin a 0.9.0; commit nine; git checkout -q main; git merge -q work; git checkout -q work
  plugin a 0.10.0; commit ten
  check main; expect_eq "$CODE" 0
  plugin a 0.8.0; commit eight
  check main; expect_eq "$CODE" 1; expect_contains "$OUT" "a: version 0.8.0 is not higher than 0.9.0"
}

test_the_first_dated_heading_of_the_changelog_carries_the_version() {
  setup_versions
  plugin a 0.2.0; printf '# Changelog\n\n## Notes\n\n## 0.1.0 - 2026-01-01\n\n## 0.2.0 - 2026-01-02\n' >plugins/a/CHANGELOG.md; commit under
  check main; expect_eq "$CODE" 1
  expect_contains "$OUT" "a: the top section of plugins/a/CHANGELOG.md is 0.1.0, plugin.json says 0.2.0 (on main: 0.1.0)"
}

test_a_deletion_and_both_sides_of_a_move_count_as_changes() {
  setup_versions
  git checkout -q main; plugin b 0.1.0; echo x >plugins/a/x; echo gone >plugins/b/gone; commit b
  git checkout -qb move; git mv plugins/a/x plugins/b/x; commit move
  check main; expect_eq "$CODE" 1
  expect_contains "$OUT" "a: version 0.1.0 is not higher"; expect_contains "$OUT" "b: version 0.1.0 is not higher"
  git checkout -q main; git checkout -qb remove; git rm -q plugins/b/gone; commit remove
  check main; expect_eq "$CODE" 1; expect_contains "$OUT" "b: version 0.1.0 is not higher"
}

test_a_plugin_only_the_base_changed_is_not_checked() {
  setup_versions
  echo w >w; commit work; git checkout -q main; echo y >plugins/a/y; commit base-only; git checkout -q work
  check main; expect_eq "$CODE" 0
}

test_a_new_plugin_needs_only_its_changelog_and_a_deleted_one_nothing() {
  setup_versions
  plugin new 0.1.0; git rm -qr plugins/a; commit swap
  check main; expect_eq "$CODE" 0
  rm plugins/new/CHANGELOG.md; commit bare
  check main; expect_eq "$CODE" 1; expect_contains "$OUT" "new: the top section of plugins/new/CHANGELOG.md is missing"
}

test_the_default_base_is_origin_main_and_an_unreadable_base_is_an_error() {
  setup_versions
  echo x >plugins/a/x; commit x
  check; expect_eq "$CODE" 2; expect_contains "$OUT" "Cannot read base ref origin/main"
  git update-ref refs/remotes/origin/main main
  check; expect_eq "$CODE" 1
  git checkout -q --orphan lone; commit lone
  check main; expect_eq "$CODE" 2; expect_contains "$OUT" "No merge base"
}

test_changes_outside_a_plugin_folder_need_no_bump() {
  setup_versions
  mkdir tests; echo x >README.md; echo x >tests/x; echo x >plugins/README.md; commit outside
  check main; expect_eq "$CODE" 0
}

test_a_plugin_left_without_a_readable_version_fails() {
  setup_versions
  printf '{"name": "a"}\n' >plugins/a/.claude-plugin/plugin.json; commit no-version
  check main; expect_eq "$CODE" 1; expect_contains "$OUT" "a: version '' (on main: 0.1.0) is not x.y.z"
  git rm -q plugins/a/.claude-plugin/plugin.json; commit no-json
  check main; expect_eq "$CODE" 1; expect_contains "$OUT" "a: version '' (on main: 0.1.0) is not x.y.z"
}
