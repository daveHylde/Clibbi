---
description: Fix merge conflicts and failed CI, address PR review comments, and resolve every thread
argument-hint: [PR number]
disable-model-invocation: true
---

**Local wins:** if `.claude/skills/ship-fix/SKILL.md` exists in the current repo, read it and follow it instead of this file — stop reading here.

Fix up the PR so it is mergeable, CI is green, and every review thread is closed.
PR: "$ARGUMENTS" (empty means the PR for the current branch).

## 1. Merge conflicts

```bash
gh pr view $ARGUMENTS --json number,mergeable,headRefName,url
```

If not mergeable, `git fetch` and merge the base branch in (no rebase). For each
conflicted file, read both sides and the commits that touched it on each branch
(`git log --oneline --merge -- <file>`), keep the intent of both, and never take one
side wholesale without checking what the other side changed. Regenerate generated
files and lockfiles instead of hand-merging them. Build and run the tests before
committing the merge. Never force-push.

## 2. Review comments

```bash
gh pr view $ARGUMENTS --json reviews,comments
gh api repos/{owner}/{repo}/pulls/<n>/comments --paginate
```

For each thread, decide: fix it, or explain why not. Fix what should be fixed,
following the repo's conventions. Do not silently skip a thread you disagree with.

## 3. Failed CI

```bash
gh pr checks $ARGUMENTS
gh run view <run-id> --log-failed
```

For each failing check, read the failed log, reproduce locally with the repo's own
build/test commands, and fix the cause. A check that is still pending is not a
failure — note it. A failure unrelated to the PR (flaky, infra) gets re-run once with
`gh run rerun <run-id> --failed`; if it fails again, report it rather than paper over it.

## 4. Commit and push

Stage the relevant paths with `git add <path>`, commit in the style of
`git log --oneline -10`, and `git push`. Never to `main`/`master`, never `--force`.

After pushing, hand the wait to a background agent: it runs
`gh pr checks $ARGUMENTS --watch` and reports each failing check with its run id. Do
§5 meanwhile; when it reports a failure, repeat §3.

## 5. Reply and resolve

Reply to every thread with what was done, or why it was left. Then resolve it:

```bash
gh api graphql -f query='mutation($t:ID!){resolveReviewThread(input:{threadId:$t}){thread{isResolved}}}' -f t=<threadId>
```

Thread ids come from the `reviewThreads` GraphQL connection on the PR. Confirm
zero unresolved threads remain.

## 6. Report

A table of thread → action taken, then each failed check → fix, then the commit hash,
mergeable status and final CI status.
