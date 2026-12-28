# Changelog

## 0.3.6 - 2026-12-28

- A `tool_error`'s `detail` masks a list or object under a key ending in token, password, secret or key, not only a
  string or number: at any depth in the tool input, and when written in text (`{"secret": ["x"]}`, `secret: [x]`, a
  YAML block list or mapping) (daveHylde/Clibbi#178). Verified by `tests/usage-stats.test.sh`.
- Also masked: secrets in JSON inside a string, the separate value of a flag named that way (`--token x`, or the next
  item of an argument list), and `=` assignments of a list or object, or with spaces around a quoted value
  (`secret = "x"`). Verified by `tests/usage-stats.test.sh`.

## 0.3.5 - 2026-12-23

- A `tool_error`'s `detail` is `***` when it is a tool input field whose name ends in token, password, secret or key
  (any case): the name is not logged, so the masks could not tell `{"password": "x"}` from any other value and logged
  `x`. Same rule as Pibbi (daveHylde/Pibbi#495). Verified by `tests/usage-stats.test.sh`.

## 0.3.4 - 2026-12-22

- A `tool_error`'s `detail` masks every indented line of a YAML block value (`private_key: |`), not only the first
  (daveHylde/Pibbi#431).

## 0.3.3 - 2026-12-22

- `tool_error` `detail` also masks the value after a JSON or YAML key ending in token, password, secret or key (quoted or bare, a quoted value whole) with `***`, and email addresses as `<address>`; `tokens: 1234`, `author: x` and `error: …` stay. Same list as Pibbi. Verified by `tests/usage-stats.test.sh`.

## 0.3.2 - 2026-12-14

- `tool_error` `detail` masks secrets with `***` before the 100-character cut: `Bearer <x>`; values of `*TOKEN=`, `*PASSWORD=`, `*SECRET=`, `*KEY=` (any case); `-p<x>` and `--password <x>`/`=<x>`; tokens prefixed `ghp_`, `gho_`, `ghs_`, `github_pat_`, `sk-`, `xox` (prefix kept); URL `user:pass@` (user kept). Same list as Pibbi.

## 0.3.1 - 2026-12-14

- `tool_error` lines carry `detail`: the failing input's command, else its first string field, else its JSON, whitespace collapsed, cut to 100 characters. The one exception to never logging content; it feeds `/style:retro note`'s friction summary.

## 0.3.0 - 2026-12-13

- New kind `agent`: the Agent tool's `subagent_type` (`general-purpose` when unset).
- `/usage-stats:stats` ends with the installed skills, commands and agents unused in the window, each with its last
  use ever or `never`. The inventory is every installed plugin not set false in `enabledPlugins` (names prefixed
  `plugin:`), plus `~/.claude` and the project's `.claude`. A use counts when the names match, or when either side
  is unprefixed and the bare names match; a `subagent_writes` line counts as a use of its agent.

## 0.2.0 - 2026-12-09

- `/usage-stats:stats` counts done-gate's `findings` events (code review findings, for `/retro`) as events, outside
  the per-kind counters.

## 0.1.0 - 2026-12-07

- First release, Pibbi usage-stats parity as Claude hooks. One JSONL line per event in
  `~/.claude/clibbi-stats.jsonl` (`$CLAUDE_CONFIG_DIR` honoured): `tool`, `tool_error`, `skill`, `command`,
  `compaction`, `handoff`, `subagent_writes`, and `verdict` / `task_done` from verify-gate. Never content, never
  network. `/usage-stats:stats [days]` (default 60) reports each kind's top names, outcomes per session and
  sessions where general-purpose subagents made more than 3 writes.
