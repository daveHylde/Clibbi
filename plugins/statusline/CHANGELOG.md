# Changelog

## 0.4.0 - 2026-12-23

- No longer writes the five-hour window to `~/.claude/usage-window.json`: nothing decides on AI usage any more.

## 0.3.0 - 2026-12-21

- Writes the five-hour window (`used_percentage`, `resets_at`) to `~/.claude/usage-window.json` (`CAPACITY_USAGE`
  overrides) for herr-nilsson's `capacity.sh`.

## 0.2.0 - 2026-12-07

- Context gauge reads against the 150k autoCompactWindow: yellow at 100k, red at 125k.

## 0.1.3 - 2026-12-07

- Context gauge turns yellow at 125k and red at 150k, matching context-nudge's hand-off line.

## 0.1.2 - 2026-12-07

- Context gauge turns yellow at 150k, matching context-nudge's soft note.

## 0.1.1 - 2026-12-03

- Removed a status icon that read a private plugin's state.

## 0.1.0 - 2026-12-03

- First release: model, effort, context gauge against the 250k compaction line, 5-hour and 7-day rate-limit bars, directory and git branch.
