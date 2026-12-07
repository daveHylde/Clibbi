# Changelog

## 0.3.0 - 2026-12-07

- Restored `to-spec` and `to-tickets` verbatim (40 skills): Matt's skills keep upstream names. Removed the `/work-ticket` and `/work-spec` wrappers; use upstream `/implement` and `/implement-spec`.

## 0.2.1 - 2026-12-07

- The upstream pin is Clibbi's own; refresh no longer follows Pibbi's pin.

## 0.2.0 - 2026-12-07

- Dropped `to-spec` and `to-tickets` from the snapshot (38 skills): the `skills` plugin's `/skills:to-spec` and `/skills:to-tickets` now carry their steps, so the command list has one of each. `ci/check-matt-skills.sh` skips them.

## 0.1.0 - 2026-12-03

- First release: mattpocock/skills at `fe3b143d813e0d9f0b22531e4e4c5f239745d643` (upstream v1.3.2, the commit Pibbi pins), all four maintained suites, 40 skills, unmodified, with upstream LICENSE and attribution in THIRD-PARTY.md.
- `/work-ticket` and `/work-spec` run the vendored `implement` and `implement-spec` skills with Pibbi's branch delta: published ticket or spec only, `<n>-<slug>` / `spec/<n>-<slug>` branch in its own worktree, resume from `docs/wip/<branch>/RESUME.md`, RESUME.md kept current and deleted in the finishing commit.
