# Changelog

## 0.1.2 - 2026-12-28

- Comment only: no longer names herr-nilsson.

## 0.1.1 - 2026-12-17

- The job checks again for a named herdr agent just before renaming, so an agent that names itself while Haiku
  answers (daddy's `daddy-<repo>`) is left alone; only a name set in the instant before the rename slips through.
- A pane moved to another tab or workspace keeps its old ids in its env: the job asks herdr (`pane current`) where
  the pane is now, so it renames its own tab, not the one it left.

## 0.1.0 - 2026-12-14

- Inside herdr, each prompt you type renames the session's tab and pane to a 1-3 word summary of the
  work, written by Haiku in the background. A prompt that continues the same work keeps the name.
- The naming session loads no settings, plugins, hooks, MCP servers or skills, and only the newest
  prompt's job renames.
- A named herdr agent (one an orchestrator started, such as spec-owner's tabs) keeps its labels.
