# Changelog

## 0.3.3 - 2026-12-23

- `researcher` points repo questions at `agents:Explore`, the name that launches it (#81).

## 0.3.2 - 2026-12-23

- `Explore`'s description says when to launch it: an open question across many files, before an edit (#81).

## 0.3.0 - 2026-12-09

- Breaking: renamed `light-reviewer` → `combined-reviewer` (standards and spec in one pass; runs nothing), `correctness-reviewer` → `standards-reviewer` (bugs, callers, coding standards; skips what tooling enforces) and `verifier` → `prove-it-works` (runs the real thing or a named proveItWorks skill; ends with `VERDICT: PASS` or `VERDICT: FAIL`).
- `spec-reviewer` checks the spec only and quotes the spec line behind each finding. Every reviewer lists findings as `- <file>:<line> — <short text>`.
- What to do: restart Claude Code to load the new agents, and replace the old names in your own prompts, skills or CLAUDE.md.

## 0.2.0 - 2026-12-07

- light-reviewer subagent: the verify gate's one-pass, read-only correctness and spec review (Pibbi LightReviewer).

## 0.1.1 - 2026-12-03

- verifier no longer names a private gate file.

## 0.1.0 - 2026-12-03

- First release: Explore, researcher, browser, diagnoser, verifier, correctness-reviewer and spec-reviewer subagents.
