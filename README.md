# Clibbi

A Claude Code distro, packaged as a plugin marketplace.

## Install

```
/plugin marketplace add daveHylde/Clibbi
/plugin install sitrep@clibbi
/sitrep:setup
```

`/sitrep:setup` asks for a mode, shows the plugins it will install and the `~/.claude/settings.json`
diff, and applies them after you confirm (backup at `settings.json.bak`). Then run `/reload-plugins`.

- **Visuals only**: `sitrep` and `statusline`, plus the `statusLine` setting.
- **Full workflow**: every plugin below, plus `statusLine` and `autoCompactWindow: 150000`.

Setup checks for `jq` first: with Homebrew it offers `brew install jq`; with pacman or apt it prints the
`! sudo …` command for you to run; then rerun `/sitrep:setup`. Icons need a Nerd Font (optional; setup
only mentions it). Full workflow also reports a missing `gh`, `wt` or `node`.

### Manual install (advanced)

Install plugins one by one and add the settings yourself (see the per-plugin sections below):

```
/plugin marketplace add daveHylde/Clibbi
/plugin install <plugin>@clibbi
```

## Plugins

| Plugin | What it does |
|---|---|
| `sitrep` | Mod: sitrep-style prompt bar. |
| `statusline` | Statusline script (needs one settings line, below). |
| `agents` | Subagents: explore, researcher, browser, diagnoser, verifier, reviewers (correctness, spec, light). |
| `context-nudge` | Handoff-shaped compaction at 150k tokens, `/marathon` to opt out, plus the `auto-handoff` skill (in-place `/clear` inside herdr, implementation kickoff after `/to-tickets`). |
| `skills` | `/skills:ship-fix`: get a PR mergeable (conflicts, CI, review threads). Also `context7-mcp` (current library docs), `spec-branch` (one squash-merged PR per spec), `spec-owner` (`/implement-spec` in subagents or a herdr window), `spin-up-local`/`stop-local` (run and tear down the current branch locally), `/skills:autoship` (PR to merge in one run), `/skills:catch` (catch ideas, then grill and publish specs). |
| `skills` | `/skills:ship-fix`: get a PR mergeable (conflicts, CI, review threads). Also `context7-mcp` (current library docs), `spec-branch` (one squash-merged PR per spec), `spec-owner` (`/implement-spec` in subagents or a herdr window), `/skills:autoship` (PR to merge in one run), `/skills:catch` (catch ideas, then grill and publish specs). |
| `matt-skills` | Matt Pocock's skills (grill-me, implement, tdd, …), a verbatim pinned snapshot under upstream names. |
| `style` | Working rules (worktrees, own-process waits, ask-user, sitrep output, subagent use, one slice, ready-for-human steps, smallest change), loaded at session start. |
| `verify-gate` | A `TASK DONE` line ends a coding task: the repo's check command runs, then a light or full subagent review of the diff. |
| `usage-stats` | Local usage stats (tools, skills, commands, errors, handoffs, subagent writes, gate verdicts); `/usage-stats:stats [days]` reports them. |

Plugins land as they are built; see `.claude-plugin/marketplace.json` for what ships today.

### statusline setup

Plugins cannot set `statusLine`. The `statusline` plugin copies its script to its data
directory on session start; point your `~/.claude/settings.json` at it once (it appears after
the first session with the plugin enabled). Needs `jq` and a Nerd Font.

```json
{ "statusLine": { "type": "command", "command": "bash ~/.claude/plugins/data/statusline-clibbi/statusline.sh", "hideVimModeIndicator": true } }
```

### context-nudge setup

Long sessions compact at 150k; a PreCompact hook makes the summary a handoff document. Set the
line in `~/.claude/settings.json`:

```json
{ "autoCompactWindow": 150000 }
```

`/context-nudge:marathon` switches compaction off (and on) for one session.

Handoff is only for planning → implementation. After `/to-tickets` publishes tickets, the
`auto-handoff` skill asks whether to implement in this session or in a new herdr tab; the kickoff is
`/implement <n>` or `/implement-spec <n>`. In this session it writes a handoff document to the plugin
data dir, then inside [herdr](https://herdr.dev) runs `/clear` in the same pane once the turn ends and
submits the kickoff, with no keystroke from you; elsewhere it tells you to run `/clear`. The fresh
session gets the newest doc for the same project written in the last hour, once.

### style

Injected as `SessionStart` context while the plugin is enabled; the rules live in
`plugins/style/rules.json`. A rule is left out when one of its markers (case, backticks and
whitespace ignored) already appears in your own instructions: `~/.claude/CLAUDE.md` and `rules/*.md`, any
`CLAUDE.md`, `CLAUDE.local.md`, `.claude/CLAUDE.md`, `.claude/rules/*.md` or `AGENTS.md` from the working directory up,
and the files they `@import`. Disable the plugin to turn it off.

### verify-gate

Needs the `agents` plugin (the reviewers). At session start the model learns to end a finished coding task
with a `TASK DONE` line. The Stop hook then diffs the working tree against its snapshot from the prompt; docs
and lockfiles alone skip the gate. Configure per repo in a committed `.claude/verify-gate.json`, all keys
optional:

```json
{ "mode": "light", "command": "npm test", "quickTest": "npx vitest related --run \"$@\"" }
```

- `command` runs first; a failure goes back to the model, a second one ends the task NOT VERIFIED.
- `light` (default): `quickTest` runs on the changed files, then `light-reviewer`; findings go to you after 1 round.
- `full`: `verifier`, `correctness-reviewer` and `spec-reviewer`; problems go back to the model, over to you after
  2 rounds. A Verifier failure cannot be dismissed. `off` disables the gate.
- A Stop hook cannot spawn subagents, so the gate blocks Stop, the model runs the reviewers, and the next Stop
  judges their last `FINDINGS:` / `VERDICT:` lines. A missing report or one past the round cap (5 / 10 min)
  leaves the work not verified.

### usage-stats

Hooks append one line per event to `~/.claude/clibbi-stats.jsonl` (`$CLAUDE_CONFIG_DIR` honoured): kind, name,
session id and time, never content, never network. Kinds: `tool`, `tool_error`, `skill` (Skill tool or a
`SKILL.md` read), `command` (a `/name` prompt), `compaction`, `handoff` (an `auto-handoff` doc written),
`subagent_writes` (Edit/Write calls a finished subagent made), and `verdict` / `task_done` from verify-gate.
`/usage-stats:stats [days]` (default 60) shows each kind's top names, gate outcomes per session, and sessions
where general-purpose subagents made more than 3 writes. Plain `/stats` is Claude Code's own command.

### matt-skills

Ships [Matt Pocock's skills](https://github.com/mattpocock/skills) unmodified at a pinned commit; attribution, the commit and refresh steps are in
`plugins/matt-skills/THIRD-PARTY.md`. Skills keep their upstream names; Clibbi adds no copies or
wrappers. The everyday loop:

```text
/grill-me → /to-spec → /to-tickets → /implement <n> → /code-review → /retro
```

`/implement-spec <n>` works through a whole spec's tickets.

Plugins cannot set `skillOverrides`, and Claude Code ignores it for plugin skills ("Plugin skills
are not affected by `skillOverrides`"). Upstream's own frontmatter already makes the flow skills
(implement, grill-me, handoff, …) user-invocable only; `wizard` and `prototype`
stay model-invocable, as upstream has them.

## Versions

Each plugin has its own semver version in `.claude-plugin/plugin.json` and its own
`CHANGELOG.md`. Every change to a plugin bumps its version and adds the changelog entry in the
same commit.

## Development

- `tests/run.sh` runs the hook tests: each `tests/*.test.sh` feeds fixture JSON to a plugin's
  hooks, as declared in its `hooks.json`, with temporary `CLAUDE_PLUGIN_ROOT` and
  `CLAUDE_PLUGIN_DATA`, and checks what they print (kit in `tests/lib.sh`).
- `claude plugin test plugins/sitrep` runs the mod tests.
- `ci/check-private.sh` fails on email addresses, home-directory paths, and names listed in the
  `PRIVATE_PATTERNS` CI secret.

CI runs these plus `claude plugin validate` on every pull request.

## Licence

MIT, see `LICENSE`.
