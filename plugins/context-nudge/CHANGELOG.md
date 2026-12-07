# Changelog

## 0.3.1 - 2026-12-07

- Thresholds named (`SOFT`, `HANDOFF`, `STEP`) so CI can check them against Pibbi; behaviour unchanged.

## 0.3.0 - 2026-12-07

- `/clear` pickup: `auto-handoff` writes its doc to the plugin data dir; a SessionStart hook (source `clear`) injects the newest doc for the same project from the last hour, once.

## 0.2.0 - 2026-12-07

- Soft hand-off note moved from 100k to 150k tokens (re-armed below 150k), matching Pibbi.

## 0.1.0 - 2026-12-03

- First release: soft hand-off note past 100k tokens, firm nudge at 175k and every 25k after, re-armed below 100k; compaction summaries written as handoff documents; `/marathon` to switch the flow off for one session; `auto-handoff` skill.
