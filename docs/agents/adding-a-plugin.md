# Adding a plugin

A new plugin is more than its folder. Each of these belongs in the same PR and is in scope:

- `plugins/<name>/.claude-plugin/plugin.json` (version `0.1.0`) and `plugins/<name>/CHANGELOG.md`.
- An entry in `.claude-plugin/marketplace.json`.
- A row in the README's `## Plugins` table.
- `/sitrep:setup`'s full mode installs every marketplace plugin: add it to the `full)` list in
  `plugins/sitrep/setup/setup.sh` and to `FULL` in `tests/sitrep-setup.test.sh`, and bump sitrep's version and
  changelog. `test_full_mode_matches_marketplace_manifest` fails until the lists match the marketplace.
- Hook tests in `tests/<name>.test.sh` when the plugin has hooks (`tests/run.sh` picks them up).
