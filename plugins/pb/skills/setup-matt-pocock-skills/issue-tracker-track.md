# Issue tracker: Track

Issues and specs for this repo live on Itf.Track, in the queue at
https://track.example.com/board/ABC

Keep one such link in this file. PRs stay on GitHub (`gh`).

## Conventions

`<key>` is an issue's key, such as `ABC-22`. Track's MCP server creates issues and handles their text, comments, parent
and links; pass `dryRun` first when unsure. Ask the user to change an existing issue's labels, status or priority.

- **Create an issue**: MCP `sak_opprett` with `queue` (this queue), `title`, `body`, `type` and `labels`. Set no
  `priority` unless the user picked one.
- **Parent and blockers**: create blockers first. Give a sub-issue its parent with `parent` on `sak_opprett` (or
  `sak_endre`). Add each blocker with MCP `lenke`: `action: add`, `key: <blocker>`, `to: <blocked>`, `type: blocks`. A
  ticket is unblocked when every blocker is closed.
- **Read an issue**: MCP `sak_les` for its text, comments and links.
- **Comment**: MCP `kommentar` with `visibility: internal`.
- **Close**: comment why, then ask the user to close it. Merging a PR closes nothing here.

Name a PR's branch or title with the key (`spec/ABC-22-<slug>`), which ties it to the issue.

## Pull requests as a triage surface

**PRs as a request surface: no.**

## When a skill says "publish to the issue tracker"

Create a Track issue.

## When a skill says "fetch the relevant ticket"

Read it as in **Read an issue** above.
