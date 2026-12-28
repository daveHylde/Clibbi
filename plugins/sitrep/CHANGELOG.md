# Changelog

## 0.11.6 - 2026-12-28

- `/sitrep:setup` full workflow no longer installs `tingfinn`, which is removed.

## 0.11.5 - 2026-12-19

- `/sitrep:setup` full workflow installs the dashboard under its new name, `tingfinn`.

## 0.11.4 - 2026-12-19

- `/sitrep:setup` full workflow installs the dashboard under its new name, `nilsson-dash`.

## 0.11.3 - 2026-12-18

- `/sitrep:setup` full workflow also installs `nilson-dash`.

## 0.11.2 - 2026-12-17

- Inside herdr, a draft's image thumbnail shows the image pasted through herdr (its saved paste file), not
  whatever the local clipboard holds; with no fresh paste file it shows none.

## 0.11.1 - 2026-12-14

- `/sitrep:setup` full workflow also installs `herdr-names`.

## 0.11.0 - 2026-12-13

- Markdown tables in replies fit the 75-column center: sitrep draws them itself with box lines, wrapping
  cells at word boundaries and keeping each column at least its longest word (up to 16 cells). A table
  with too many columns to fit becomes one bullet block per row, each cell under its bold header. Cell
  text loses inline styling (code, bold, links show as plain text).

## 0.10.3 - 2026-12-09

- `/sitrep:setup` full mode installs `pb` (the renamed `skills` plugin); every mode uninstalls `skills`.

## 0.10.2 - 2026-12-09

- `/sitrep:setup` full mode writes `autoCompactWindow: 183000`, so compaction fires near 150k (the window
  minus a ~33k summary reserve); downgrade also removes the old 150000.

## 0.10.1 - 2026-12-09

- `/sitrep:setup` full mode no longer installs `matt-skills` (its skills moved into `skills`) and uninstalls it where installed.

## 0.10.0 - 2026-12-09

- `/sitrep:setup` full mode installs `done-gate` (renamed from `verify-gate`); an installed `verify-gate` shows in
  the plan's uninstall list and is removed on apply.

## 0.9.1 - 2026-12-07

- `⚑` icon uses the theme's purple (`merged`).

## 0.9.0 - 2026-12-07

- New `⚑` mark (checkered flag, green) for the closing `⚑ All done, delete session` line.

## 0.8.4 - 2026-12-07

- `/sitrep:setup visuals` also removes the 250000 `autoCompactWindow` older full setups wrote.

## 0.8.3 - 2026-12-07

- `/sitrep:setup full` sets `autoCompactWindow` to 150000 (was 250000), matching context-nudge.

## 0.8.2 - 2026-12-07

- `/sitrep:setup` full workflow also installs `usage-stats`.

## 0.8.1 - 2026-12-07

- `/sitrep:setup` full workflow also installs `verify-gate`.

## 0.8.0 - 2026-12-07

- `/sitrep:setup` checks dependencies. Without `jq` nothing is installed or written: brew users get
  `brew install jq` on apply, pacman/apt users the exact `! sudo …` command, others manual steps; then
  rerun. Plan always states the Nerd Font notice; full mode also reports missing `gh`, `wt`, `node`.

## 0.7.0 - 2026-12-07

- `/sitrep:setup` converges on rerun: plan lists plugins to install and uninstall; apply installs only
  missing ones and, on full → visuals, uninstalls the user-scope Clibbi workflow plugins and drops
  `autoCompactWindow` if it still equals 250000. A same-mode rerun with nothing drifted changes nothing.

## 0.6.0 - 2026-12-07

- `/sitrep:setup` full workflow mode: installs every Clibbi marketplace plugin at user scope and writes
  `autoCompactWindow: 250000` next to `statusLine`. A test keeps the full list equal to the marketplace
  manifest.

## 0.5.0 - 2026-12-07

- `/sitrep:setup`: pick a mode, see the plugin list and settings.json diff, confirm, apply. Visuals only
  installs sitrep and statusline at user scope and writes `statusLine` (backup at `settings.json.bak`).
  Logic in `setup/setup.sh plan|apply <mode>`.

## 0.4.0 - 2026-12-07

- AskUserQuestion dialogs draw as a card after Pibbi's ask-user band: a dim rule edge to edge above,
  rows in the transcript's icon column and center block. The engine still draws and answers the dialog.

## 0.3.0

- Tool rows still working spin, background tasks included; the band above the prompt is gone.

## 0.2.0

- Background tasks listed above the prompt, in the right column.

## 0.1.1 - 2026-12-03

- Code comments no longer name private tools. No behaviour change.

## 0.1.0 - 2026-12-03

- First release: colored status marks, sitrep prompt rule, quiet transcript chrome, image thumbnails.
