# Changelog

## 0.7.3 - 2026-12-28

- Handoff compaction and auto-handoff no longer keep a herr-nilsson kickoff line.

## 0.7.2 - 2026-12-23

- Auto-handoff: the `/implement-spec` kickoff takes the spec's issue number or Track key.

## 0.7.1 - 2026-12-21

- Handoff compaction and auto-handoff keep a `started by [the dispatcher for] herr-nilsson-<repo>` kickoff line verbatim.

## 0.7.0 - 2026-12-15

- `/to-tickets` no longer triggers the implementation kickoff: the `after-to-tickets` hook is gone, and `auto-handoff` runs only when the user asks to implement published tickets.

## 0.6.2 - 2026-12-09

- The implementation kickoff matches `/pb:to-tickets`, following the `skills` → `pb` plugin rename.

## 0.6.1 - 2026-12-09

- The implementation kickoff fires on `/to-tickets` from the `skills` plugin (`skills:to-tickets`), where Matt Pocock's skills now live.

## 0.6.0 - 2026-12-08

- Inside herdr, an `/implement-spec` kickoff asks **Subagents** (hand off here, `/implement-spec <n> subagents`) or **New window** (launch a spec-owner workspace via the `spec-owner` skill, no handoff). `/implement` kickoffs keep **This session** / **New tab**.

## 0.5.0 - 2026-12-07

- Compaction at 150k (handoff-shaped summary) is the main flow: the hand-off nudge hook is gone. `auto-handoff` is only for the planning → implementation kickoff after `/to-tickets`; `/marathon` now only toggles compaction.

## 0.4.0 - 2026-12-07

- Hand off from 150k: the firm nudge moves from 175k to 150k (repeating every 25k) and the soft 150k note is gone.

- Auto-handoff needs no keystroke inside herdr: `handoff-switch.sh` runs `/clear` in the same pane once the turn ends, then submits the kickoff. Outside herdr you still get the `/clear` line.
- After `/to-tickets`, a hook points the model at the skill's speccing → implementation step: one card offers this session (in-place handoff, kickoff `/implement <n>` or `/implement-spec <n>`) or a new herdr tab running `claude "<kickoff>"`.

## 0.3.1 - 2026-12-07

- Thresholds named (`SOFT`, `HANDOFF`, `STEP`) so CI can check them against Pibbi; behaviour unchanged.

## 0.3.0 - 2026-12-07

- `/clear` pickup: `auto-handoff` writes its doc to the plugin data dir; a SessionStart hook (source `clear`) injects the newest doc for the same project from the last hour, once.

## 0.2.0 - 2026-12-07

- Soft hand-off note moved from 100k to 150k tokens (re-armed below 150k), matching Pibbi.

## 0.1.0 - 2026-12-03

- First release: soft hand-off note past 100k tokens, firm nudge at 175k and every 25k after, re-armed below 100k; compaction summaries written as handoff documents; `/marathon` to switch the flow off for one session; `auto-handoff` skill.
