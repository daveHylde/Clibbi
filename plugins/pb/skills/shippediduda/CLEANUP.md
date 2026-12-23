# Cleanup mode

Tidy up after one merged PR: the named one, else the current branch's PR
(`gh pr view [<n>] --json number,state,headRefName,headRefOid`). Its worktree is the one `git worktree list` shows on
`headRefName`.

## 1. Check what may go

Each of these means: remove nothing and give the reason.

- **No merged PR**: there is none, or its state is not `MERGED` (open, or closed unmerged).
- **Uncommitted** work: `git -C <worktree> status --porcelain` prints anything, untracked files included.
- **Unmerged** commits: `git log --oneline <headRefOid>..<headRefName>` prints anything. When the clone lacks
  `<headRefOid>`, first `git fetch origin refs/pull/<n>/head`; a check that cannot run keeps everything.
- **Not its own**: `headRefName` is `<default>` or checked out in the main checkout (the first `git worktree list`
  entry), or another agent session (`herdr agent list`) or a process this session did not start is running from the
  worktree. Name it and leave it running.

Done when every line was checked and none applies.

## 2. Remove

1. **Dev servers.** Stop, by PID, only the dev servers and watchers this session started from the worktree; a local run
   it started with `spin-up-local` goes down with `stop-local`.
2. **Worktree and branch.** From the main checkout, `wt remove -D <headRefName>`: `-D` deletes a squash-merged branch,
   safe after step 1. Never `-f`: a refusal is a reason to keep. A branch with no worktree left:
   `git branch -D <headRefName>`.

The remote branch, other worktrees and other branches stay.

Done when each of the three (dev servers, worktree, branch) is removed, was already gone, or is kept with its reason.
