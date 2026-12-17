# Changelog

## 0.1.1 - 2026-12-17

- The job checks again for a named herdr agent just before renaming, so an agent that names itself while Haiku
  answers (daddy's `daddy-<repo>`) keeps its tab label.

## 0.1.0 - 2026-12-14

- Inside herdr, each prompt you type renames the session's tab and pane to a 1-3 word summary of the
  work, written by Haiku in the background. A prompt that continues the same work keeps the name.
- The naming session loads no settings, plugins, hooks, MCP servers or skills, and only the newest
  prompt's job renames.
- A named herdr agent (one an orchestrator started, such as spec-owner's tabs) keeps its labels.
