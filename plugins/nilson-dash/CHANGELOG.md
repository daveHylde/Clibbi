# Changelog

## 0.1.0 - 2026-12-18

- First release: `/pb:hr-nilson`'s dashboard as its own terminal UI (Go, built on first use by `build.sh`).
  Shows what waits on you, the repo's herdr tabs on every machine, open PRs with their merge-train state, the plan,
  `needs-triage` issues and the merge train. Keys enqueue and dequeue PRs, answer waiting items, message a kid or
  hr-nilson and set the merge mode; enter opens the row's tab, PR or issue.
- A SessionStart hook links the plugin to `${XDG_CACHE_HOME:-~/.cache}/nilson-dash/plugin`, where hr-nilson finds
  `build.sh`.
