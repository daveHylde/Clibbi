# Issue tracker: Track

Issues and specs for this repo live on Itf.Track, in the queue at
https://track.example.com/board/ABC

tingfinn reads that link to find the host and queue: keep one such link in this file. PRs stay on GitHub (`gh`).

## Conventions

`<key>` is an issue's key, such as `ABC-22`. `<tingfinn>` is the pb plugin's `herr-nilsson/tingfinn.sh`, run from the
checkout; it needs the `tingfinn` plugin and a personal token, saved by the user with `<tingfinn> token`. Track's MCP
server does what `<tingfinn>` cannot (create, text, comments, parent, links); pass `dryRun` first when unsure.

- **Create an issue**: MCP `sak_opprett` with `queue` (this queue), `title`, `body`, `type` and `labels`. Set no
  `priority` unless the user picked one.
- **Parent and blockers**: create blockers first. Give a sub-issue its parent with `parent` on `sak_opprett` (or
  `sak_endre`). Add each blocker with MCP `lenke`: `action: add`, `key: <blocker>`, `to: <blocked>`, `type: blocks`. A
  ticket is unblocked when every blocker is closed.
- **Read an issue**: MCP `sak_les` for its text, comments and links; `<tingfinn> issue show <key>` for status,
  priority, labels, parent and open blockers.
- **List issues**: `<tingfinn> issue list [--label <label>]` (the whole queue's open issues).
- **Comment**: MCP `kommentar` with `visibility: internal`.
- **Apply / remove labels**: `<tingfinn> issue label <key> --add <label>` / `--remove <label>`. Labels need no creating.
- **Priority**: `<tingfinn> issue priority <key> critical|high|medium|low`; read it with `issue show`.
- **Close**: comment why, then `<tingfinn> issue status <key> done` (or `wont_do`). Merging a PR closes nothing here;
  under herr-nilsson the dispatcher marks the spec done, and its session the tickets.

Name a PR's branch or title with the key (`spec/ABC-22-<slug>`), which ties it to the issue.

## Pull requests as a triage surface

**PRs as a request surface: no.**

## When a skill says "publish to the issue tracker"

Create a Track issue.

## When a skill says "fetch the relevant ticket"

Read it as in **Read an issue** above.
