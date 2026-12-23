---
name: code-review
description: "Start the done gate's code review of the branch: the repo's check, then LLM reviewers over the diff since the branch's fork point (plus uncommitted work), along two axes: Standards and Spec. Ends the reply with `CODE REVIEW`; the gate picks the reviewers by diff size. One review per branch (again after a large follow-up), shared with the ship. Use when the user wants to review a branch, a PR or work-in-progress changes."
---

Code review is the done gate's job. This skill gathers what the reviewers need, then hands over with a final `CODE REVIEW` line. The gate:

1. Runs the repo's check (verification) on the branch's code changes. A failing check blocks until fixed; no reviewer runs.
2. Picks the reviewers by diff size: `combined-reviewer` for a small diff (under 50 changed lines in at most 2 code files, docs and lockfiles not counted), else `standards-reviewer` and `spec-reviewer` (also in the repo's legacy `full` mode).
3. Tells you which reviewers to launch and with what prompt, and judges their final lines when you stop next.

The diff is always the branch since its fork point with the default branch, plus uncommitted work; the gate fixes it, so do not pick another fixed point.

## Process

### 1. Check there is something to review

`git status` and `git log <default-branch>..HEAD --oneline`. If the branch has no code changes, say so and stop: there is nothing to review. When the branch is checked out in another worktree than your working directory (a spec owner in the main checkout), run these there, and name it in step 3.

### 2. Identify the spec source

The gate asks you to fill in the spec for the reviewers. Look for it, in this order:

1. Issue references in the commit messages or branch name (`#123`, `Closes #45`), fetched via the repo's issue tracker doc (`docs/agents/issue-tracker.md`, else `AGENTS.md`).
2. A path the user passed as an argument.
3. A spec file under `docs/`, `specs/`, or `.scratch/` matching the branch name or feature.
4. The user's request and decisions in this conversation.

If none exists, the spec is the user's request alone; say so.

### 3. Hand over to the gate

End your reply with this line on its own:

```text
CODE REVIEW
```

For a branch in another worktree, put its branch name or path after it: `CODE REVIEW spec/321-drawer-headers`. The gate then checks and reviews that worktree, not yours.

Then follow the gate's instructions. When it names reviewers, give each the prompt it shows, with the spec from step 2 filled in. Post their reports under their own headings, side by side; do not merge or rerank them: a change can pass one axis (Standards: follows the repo's standards; Spec: does what was asked) and fail the other.

### 4. Act on the findings

Review findings are advisory. Fix each real problem, or dismiss it with a one-line reason. Then end with `TASK DONE`: that re-runs only the check, since this branch's code review is spent. A second `CODE REVIEW` on the branch, or the ship's, also only re-runs the check. The exception: once more than `rereviewLines` (default 150) lines of non-test code changed since the reviewed tree, the gate reviews that follow-up again, at `CODE REVIEW`; a passing `TASK DONE` asks you to end with it.
