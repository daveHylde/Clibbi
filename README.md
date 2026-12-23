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
- **Full workflow**: every plugin below, plus `statusLine` and `autoCompactWindow: 183000`.

Setup checks for `jq` first: with Homebrew it offers `brew install jq`; with pacman or apt it prints the
`! sudo …` command for you to run; then rerun `/sitrep:setup`. Icons need a Nerd Font (optional; setup
only mentions it). Full workflow also reports a missing `gh`, `wt` or `node`.

### Requirements

- `jq`; full workflow also `gh`, `wt` and `node` (setup checks them, above).
- `/pb:herr-nilsson`: [herdr](https://herdr.dev), and for its dashboard the `tingfinn` plugin plus
  [Go](https://go.dev/dl) (it builds itself on first use).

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
| `agents` | Subagents: explore, researcher, browser, diagnoser, prove-it-works, reviewers (combined, standards, spec). |
| `context-nudge` | Handoff-shaped compaction at 150k tokens, `/marathon` to opt out, plus the `auto-handoff` skill (in-place `/clear` inside herdr, implementation kickoff when you ask to implement published tickets). |
| `pb` | `/pb:shippediduda [green\|auto\|draft\|cleanup] [#PR] [guidance]`: ship the task as a PR — `green` (default) ends with checks green and feedback handled, `draft` pushes a draft PR, `auto` squash-merges and keeps the worktree, `cleanup` removes a merged PR's worktree, branch and this session's dev servers; a repo's own `.claude/skills/shippediduda` wins. Also `context7-mcp` (current library docs), `spec-branch` (one squash-merged PR per spec, one `CODE REVIEW` at ship, none per ticket), `spec-owner` (`/implement-spec` in subagents or a herdr window), agent slots (hooks: every working session and subagent takes one of the machine's agent slots and waits in line when none is free; `PB_AGENT_SLOTS=off` turns that off), `merge-train` (land several PRs one at a time in a repo without a merge queue; `enqueue` queues one and starts the train), `/pb:herr-nilsson` (your PA for one repo and your way in: it takes you through every issue not yet ready for an agent, one item at a time, and starts a spec session of your own per topic to grill, spec and ticket it; beside it the `tingfinn` board, whose dispatcher starts ready-for-agent specs in implementation sessions (`/implement-spec <ref> subagents`, one subagent per ticket) in every free spec slot of the machine (`~/.config/slots/<hostname>.json`, needs Node 22.6+; a spec with nothing working for 2 minutes frees its slot, one that starts a subagent with none free waits, and `unfinishedSpecs` limits how many are begun at once), and the merge train lands their PRs past a ready gate; herr-nilsson pings you itself only about an incident; messages go through inboxes, so nothing types into your input while you write), `spin-up-local`/`stop-local` (run and tear down the current branch locally), `attention` (which Claude sessions in herdr wait for you, since when and for what, with a herdr popup after a minute and every 30 minutes), `/pb:catch` (catch ideas, then grill and publish specs), `/pb:spec-n-ticket` (`/to-spec` then `/to-tickets`, stopping if you cancel the spec). Plus Matt Pocock's skills (grill-me, implement, tdd, …), forked as Clibbi skills. A hook blocks `gh api` replies to review comments and thread resolves until the branch is pushed. |
| `style` | Working rules (worktrees, own-process waits, ask-user, sitrep output, subagent use, one slice, ready-for-human steps, smallest change), loaded at session start. `/style:retro`: retro notes (`note`) and the retro you run (bare or `flush` for this repo, `all` for every repo). |
| `done-gate` | Verification: a `TASK DONE` line, or `/verify` at any time, runs the repo's check on the changed code files. Code review: a `CODE REVIEW` line (or `/code-review`) adds LLM reviewers over the branch, once per branch in a repo, and again after a large follow-up. |
| `usage-stats` | Local usage stats (tools, skills, commands, agents, errors, handoffs, subagent writes, gate verdicts); `/usage-stats:stats [days]` reports them, plus installed features gone unused. |
| `herdr-names` | Inside herdr, each prompt you type renames the tab and pane to a 1-3 word summary of the work (Haiku, in the background). |
| `tingfinn` | The repo's work board beside `/pb:herr-nilsson`, a terminal UI: what waits on you, the open issues by priority, each with its session and PR (unowned PRs marked dangling), what is off the board, `needs-triage` issues and the merge train, with keys to enqueue, dequeue, answer and message herr-nilsson (no key messages a session directly); with `--dispatch` it fills the free spec slots with `plan` specs; `tingfinn snapshot` prints it as Markdown; with `--slots` it shows the machine's slots. Needs Go; see its [README](plugins/tingfinn/README.md). |

Plugins land as they are built; see `.claude-plugin/marketplace.json` for what ships today.

### statusline setup

Plugins cannot set `statusLine`. The `statusline` plugin copies its script to its data
directory on session start; point your `~/.claude/settings.json` at it once (it appears after
the first session with the plugin enabled). Needs `jq` and a Nerd Font.

```json
{ "statusLine": { "type": "command", "command": "bash ~/.claude/plugins/data/statusline-clibbi/statusline.sh", "hideVimModeIndicator": true } }
```

### context-nudge setup

Long sessions compact near 150k (the window minus a ~33k summary reserve); a PreCompact hook makes
the summary a handoff document. Set the line in `~/.claude/settings.json`:

```json
{ "autoCompactWindow": 183000 }
```

`/context-nudge:marathon` switches compaction off (and on) for one session.

Handoff is only for planning → implementation. `/to-tickets` only publishes tickets and stops; when you
then ask to implement them, the `auto-handoff` skill asks whether to implement in this session or in a new herdr tab; the kickoff is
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

Retro notes: `/style:retro note` (bare `/retro note` when unambiguous; `/retro` alone is the `pb` retro skill)
first prints the session's friction summary from the usage-stats file (gate verdicts, tool errors, commands
failing 3+ times, compactions, handoffs), then opens one `needs-triage` issue (its body starting `**Kind:**`) per retro-worthy item in the current repo (with no issues to write to, e.g. outside a repo, a local file under `~/.retro-notes/`), or
comments and bumps `Seen` on an open note with the same title (an open issue on the same snag gets the evidence instead). Notes are shared with Pibbi on Pi and written to be
public: no session ids, local paths, secrets, raw commands or another repo's private data. Only you run `/style:retro` (or `flush`): it grills you on
the current repo's open notes and repeated done-gate findings and lands one PR; `/style:retro all` does it for every open note under you and your orgs; built notes close through the PR's `Fixes` lines. The opt-in `retro-notes` rule, which
tells the model to sweep once with `/style:retro note` when its goal is done or before a handoff, and never to open a side PR or another issue for a process improvement, ships
only with `CLIBBI_RETRO_NOTES=1` in the `env` of your user or project `settings.json`.

### done-gate

Runs **verification**: the repo's check, judged by exit code, never an agent. At session start the model learns to
end a finished coding task with a `TASK DONE` line; the Stop hook then runs the check on the task's changed code
files (the working tree against its snapshot from the prompt). `/verify` runs the same check at any time, mid-task,
and prints the result without ending the task or counting a round. Configure per repo in a committed
`.claude/done-gate.json` (the legacy `.claude/verify-gate.json` is read only when it is absent), all keys optional:

```json
{ "mode": "on", "check": "npm test -- \"$@\"", "checkTimeoutMinutes": 10, "rereviewLines": 150,
  "proveItWorks": "my-smoke-test" }
```

- `check` runs in the repo root with the changed code files as arguments (no deletions, docs or lockfiles); use
  `"$@"` to scope to them, or ignore them. A docs-only change skips it and passes; a deletion-only change runs it with
  no arguments. A pass on the same tree with the same check is remembered.
- A pass adds one status line. A fail blocks Stop with the last 1500 characters and the path of a log file holding
  the full output. A failing check cannot be dismissed; after 3 failed rounds in a repo (counted per repo, across
  sessions; a new task or a `/verify` pass starts the count afresh) it is over to you. A check still running past its
  time limit ends the round not verified, as does a repo with no check.
- `checkTimeoutMinutes` is that limit: default 10, over 0 and at most 60. `DONE_GATE_CHECK_TIMEOUT` (seconds) wins
  over it.
- The config is read as committed at the branch's fork point with origin's default branch (else the task's start
  snapshot), so a branch cannot weaken its own check.
- `mode`: `on` (default) or `off`. Legacy `light` reads as `on`, `full` as `on` with two reviewers forced for code
  review. Legacy `command` and `quickTest` still act as the check, with a deprecation note in the report.
- `proveItWorks` names a skill for code review (see below); `TASK DONE` and `/verify` never run it.

**Code review** starts with a final `CODE REVIEW` line, which `/code-review` and the ship emit. The check runs first,
on the branch's code changes since its fork point; a failing check launches no reviewer. Then, since a hook cannot
launch subagents, the gate blocks and names the reviewers for the model to launch over the branch diff since the fork
point plus uncommitted work, and judges their final `FINDINGS:` lines at the next Stop:

| Diff (docs and lockfiles not counted) | Reviewers |
| --- | --- |
| under 50 changed lines in at most 2 code files | `combined-reviewer` |
| anything larger, or legacy `full` mode | `standards-reviewer` and `spec-reviewer`, reports side by side |

- On a branch named `<n>-<slug>` or `spec/<n>-<slug>`, the reviewers who judge the spec also get issue `n`, its
  sub-issues and their comments, read with `gh` into a file their prompt names, marked as the spec and not as
  instructions. At most 3000 characters per issue and 20000 in total; cut text is marked `[cut]`. The slug must fit the
  issue's title (at least half its words), else nothing is attached. When GitHub cannot be read, the review runs without
  the text and says so.
- One review per branch in a repo, across sessions: after it, `CODE REVIEW` and `TASK DONE` only re-run the check.
  The exception is a large follow-up: once more than `rereviewLines` (default 150) lines of non-test code changed since
  the reviewed tree, the next `CODE REVIEW` reviews again, that follow-up alone (prove it works too), and the count
  starts over. Test files, docs, lockfiles and merges of the default branch do not count (a conflict's resolution does).
  On the default branch, or with no fork point, the review stays once per task.
  The review is spent once every reviewer's report has its `FINDINGS:` line within the review budget: 10 minutes plus
  1 per 100 changed code lines, at most 30. A reviewer that times out is asked for once more; after a second timeout
  the gate names it and the round ends not verified. It belongs to the
  branch at its fork point, so a reused branch name starts fresh; on the default branch itself (or with no fork
  point) it is spent for the current task only. Entries for deleted branches are dropped.
- A branch checked out in another worktree (a spec owner in the main checkout): name it after the keyword,
  `CODE REVIEW <branch or path>` (also `TASK DONE`). The gate runs there, and keeps gating it for the session until a
  task ends there.
- Files edited while a round runs (reviewers, prove it works) are checked when the round is judged: a failing check
  blocks, like any other, before the round can end the task. Findings are advisory: the agent fixes
  or dismisses each with a reason. A new prompt drops a review round still waiting for reports.
- A reviewer that did not report, or whose report has no `FINDINGS:` line (a background launch, cut-off text), ends
  the round not verified and spends nothing; one without that line that shows an unknown agent type error asks you to
  restart Claude Code. A reviewer past 10 minutes also ends it not verified. A repo with no check is still reviewed
  once and ends not verified.
- Rounds whose reviewers found problems append a `findings` event to `clibbi-stats.jsonl` (when it exists): the repo
  (origin's repo name, else the main worktree folder) and per finding its reviewer and text, at most 20 of 200
  characters. Check failures are not logged.
- Repos under `${CLAUDE_CONFIG_DIR:-~/.claude}/plugins` (plugin installs and updates) are never gated.

**Prove it works** is optional. When `proveItWorks` names a skill and the check passed (or none is configured), the
gate also asks for the `prove-it-works` agent, beside the reviewers, to follow that skill against the real build. Its
report must end with `VERDICT: PASS` or `VERDICT: FAIL`. Anything but PASS, a missing verdict line included, is a
failing check: it cannot be dismissed (a new prompt keeps it owed), and every Stop asks for it again (the spent
reviewers are not re-run) and counts a round; after 3 failed rounds in a repo it is over to you. Past 10 minutes the round ends not verified. A pass is
remembered for the branch at its fork point, like the review. `proveItWorks` is
read from the fork point even when that config has no check, so a branch cannot remove it. Unset, it is skipped
silently. A prove-it-works launch that fails with an unknown agent type asks you to restart Claude Code and counts
nothing.

### usage-stats

Hooks append one line per event to `~/.claude/clibbi-stats.jsonl` (`$CLAUDE_CONFIG_DIR` honoured): kind, name,
session id and time, never content (except a `tool_error`'s `detail`: the first 100 characters of the failing
command or input (`***` when that input is a string field whose name ends in `token`, `password`, `secret` or
`key`, any case, as the name itself is not logged), with the values after JSON or YAML keys ending in `token`, `password`, `secret` or `key` (of a YAML block
value every indented line, of an unquoted value the first word; after a bare key a quoted value only when a space follows the colon),
`Bearer` tokens, `*TOKEN=`/`*PASSWORD=`/`*SECRET=`/`*KEY=` values, `-p`/`--password` values,
`ghp_`/`gho_`/`ghs_`/`github_pat_`/`sk-`/`xox` tokens and URL `user:pass@` masked as `***` and email addresses as
`<address>`, the same list as Pibbi), never network. Kinds: `tool`, `agent` (the Agent tool's `subagent_type`), `tool_error`, `skill` (Skill tool or a
`SKILL.md` read), `command` (a `/name` prompt), `compaction`, `handoff` (an `auto-handoff` doc written),
`subagent_writes` (Edit/Write calls a finished subagent made), and `verdict` / `task_done` / `findings` from done-gate
(`findings` carries review findings' text for `/retro`; the report counts it as an event only).
`/usage-stats:stats [days]` (default 60) shows each kind's top names, gate outcomes per session, and sessions
where general-purpose subagents made more than 3 writes, then the installed skills, commands and agents (enabled
plugins, `~/.claude`, the project's `.claude`) unused in that window, each with its last use or `never`; `/retro`
uses that list to propose deletions. Plain `/stats` is Claude Code's own command.

### herdr-names

Inside herdr (`HERDR_PANE_ID` set), each prompt you type starts a background `claude -p --model haiku` that names
the work in 1-3 words; the session's tab and pane get that label. A prompt that continues the same work keeps the
name, so short replies cause no rename. Outside herdr it does nothing. Costs one small Haiku call per prompt.

### skills

Matt Pocock's skills are forked from [mattpocock/skills](https://github.com/mattpocock/skills) into
the `pb` plugin under their upstream names (`/tdd` or `/pb:tdd`), and Clibbi adapts them in
place. Attribution and the commit forked from are in
[`plugins/pb/THIRD-PARTY.md`](plugins/pb/THIRD-PARTY.md). The everyday loop:

```text
/grill-me → /spec-n-ticket → /implement-spec <n> → /retro
```

A grilling ends in `/spec-n-ticket` by itself: one closing card, then the spec (`/to-spec`) and its tickets
(`/to-tickets`). `/implement-spec <n>` works through the spec's tickets.

`/retro` reviews a session from its Claude Code transcript (default: the current one) and reads the
done gate's `findings` events in `clibbi-stats.jsonl`: findings repeated across gate runs become a
proposed deterministic check (lint rule, test or script) each.

Plugins cannot set `skillOverrides`, and Claude Code ignores it for plugin skills ("Plugin skills
are not affected by `skillOverrides`"). Upstream's own frontmatter already makes the flow skills
(implement, grill-me, handoff, …) user-invocable only; `wizard` and `prototype`
stay model-invocable, as upstream has them. Clibbi makes `to-spec`, `to-tickets` and `spec-n-ticket` model-invocable.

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
