---
name: shippediduda
description: "Ship it: ready PR, green checks, feedback handled, squash-merge — or a named blocker. Modes: green|auto|draft|cleanup."
argument-hint: "[green|auto|draft|cleanup] [#PR] [extra guidance]"
disable-model-invocation: true
---

**Local wins:** if the current repo has `.claude/skills/shippediduda/SKILL.md`, read it and follow it instead of this
file — stop reading here.

Launch the work this task produced as a PR against the repo's default branch, from the worktree it was produced in, and
follow any extra guidance the user gave.

Zero-config: PR labels are the repo's own business; a repo's review bot is a required check the CI wait already covers;
the repo identity comes from the origin remote, never from anything written here.

## Arguments and modes

`/shippediduda [green|auto|draft|cleanup] [#PR] [extra guidance]`

- **Mode** is the first word only when it is exactly `green`, `auto`, `draft` or `cleanup`; otherwise the mode is `green`.
- **PR**: the next word (the first, when no mode was given), when it is `#123` or a bare number, picks an existing PR,
  whoever authored it. Without one, the current branch's open PR is the existing PR; with none, this run opens a new one.
- **Guidance**: every remaining word.

| Mode      | Runs       | Ends                                                                                   |
| --------- | ---------- | -------------------------------------------------------------------------------------- |
| `green`   | steps 1–8  | a ready PR: all checks green, feedback handled, every thread resolved or a named blocker |
| `draft`   | steps 1–7  | a draft PR pushed (an existing PR keeps its draft/ready state); no waits                 |
| `auto`    | steps 1–10 | the PR squash-merged and its issues closed, the worktree kept — or a named blocker       |
| `cleanup` | step 11    | a merged PR's worktree, branch and dev servers removed, or kept with a reason            |

**Invoking `/shippediduda` is the explicit shipping request.** It authorizes the commit, the push, the PR, and everything
step 8 does to bring it green: fix commits and pushes, merging the default branch into the branch, review replies,
resolving review threads. `auto` adds squash-merging this PR and closing its issues (step 10). Removing the worktree,
its branch and dev servers belongs to `cleanup` alone. Naming an existing PR authorizes all of that on it, merge included. Merging `<default>` in is
authorized; rebasing and force-pushing are not. Deployment is never authorized, nor are production changes or any other
PR.

**Bound the loop** (green and auto, steps 8–9): a blocker, the third failed round on one cause (the same check or finding
returning), or the sixth round overall stops the run. Report it as the blocker with what was tried and the next step,
rather than pushing another fix.

Resolve the repo's **default branch** once from the origin remote
(`git symbolic-ref refs/remotes/origin/HEAD`) and call it `<default>`; resolve **owner** and **repo** once from
`git remote get-url origin` (strip the `.git`). The default branch itself is never a ship base.

## 1. Pick the PR

- **New PR**: none named and the current branch has no open PR (`gh pr view --json number,state` fails or is not
  `OPEN`); the current branch is not `<default>` and holds this task's work.
- **Existing PR**: `gh pr view <n> --json number,url,headRefName,baseRefName,state,isDraft,author`. The base must be
  `<default>`; a merged or closed PR ends the run with a note. Work in the worktree holding `headRefName`
  (`git worktree list`); when there is none, `wt switch <headRefName>` and work at the path it returns.

Done when you know the PR (or that one is to be created) and stand in its branch's worktree.

## 2. Work out what belongs to the task

Another agent, an editor or an earlier task may have left changes in this worktree.

- Read `git status --short` plus `git diff` (staged and unstaged) and classify every path as **this task** or **not**.
- Stage explicitly: `git add <path> …`. Never `git add -A`, `git add .` or `git commit -a`: they sweep in other
  people's work.
- Leave everything unrelated unstaged and list each excluded path with the reason. When you cannot tell whose change
  it is, ask.
- Keep out of the commit: secrets, `.env*`, credentials, and anything the repo treats as build output rather than
  source.

An existing PR with no local task changes (a dependency bump, review fixes only) skips to step 7: there is no local
diff for the done gate, so CI and step 8 are its checks.

Done when every changed path is either staged as this task or listed as excluded with a reason.

## 3. Branch

Ship from a branch whose only unmerged work is this task (new PR only; an existing PR keeps its branch).

- `git log --oneline <default>..HEAD`: when the branch carries commits that are not this task, branch off `<default>`
  instead of stacking on it.
- A commit already squash-merged upstream is not unmerged work. Before switching branches run
  `git diff --name-only HEAD <default>`: empty means the trees match and the switch changes no files, which is safe
  even while another process writes to the worktree.

## 4. Check and review the change (the done gate)

Push only once the done gate passes, in green and auto. Draft mode skips this step: it pushes for early eyes, and
the review comes when the PR is shipped green or auto. The repo's own docs (its `AGENTS.md`, CI workflows, package
scripts) say which checks cover the change.

1. **Checks.** Run the tests covering the change plus the affected lint/build (or `/verify`, the done gate's check).
   Write the PR body while the slow ones run. A failing one: [checks](FAILURES.md#checks).
2. **Code review.** Once green, commit the task's paths (steps 2, 3 and 6), then end your reply with this line on
   its own:

   ```text
   CODE REVIEW
   ```

   The done gate runs the repo's check, then names the reviewers for the branch diff since its fork point. Launch them
   as it says and post their reports side by side. A failing check cannot be dismissed: fix it and end with
   `TASK DONE` until it passes. Review findings are advisory: fix each real one (its own commit) and dismiss the rest
   with a one-line reason for the report, then end with `TASK DONE` to re-run the check. When the gate answers that
   the follow-up is too large for the review on record, end with `CODE REVIEW` again. The review runs once per
   branch, so when `/code-review` already spent it, `CODE REVIEW` only re-runs the check, unless the follow-up
   since then is large enough to be reviewed again. A NOT VERIFIED result, or the
   gate handing over after its round limit, stops the run with that as the named blocker; nothing is pushed.

The gate passes when the check is green and no real finding is open.

## 5. Find the issues this closes

Match the work against `gh issue list --state open`. For each issue this change fully resolves add `Fixes #N` to the PR
body, so **the merge closes it**; an issue the change only advances gets `Part of #N`, which leaves it open.

Also fix the repo's own trackers the work makes wrong, in its triage vocabulary (`ready-for-agent` /
`ready-for-human` where the repo uses it):

- A tracker issue this change completes (a `ready-for-human` / `ready-for-agent` issue, say): move durable guidance to
  its owning README or runbook, then close it (`Closes #N` in the PR body for code work). Remaining rollout steps the
  change adds go in a new issue for a human, linked from the PR.
- A README or AGENTS.md claim the change makes incomplete or wrong.

Report the issues you linked, or say plainly that you found none.

## 6. Commit

Conventional subject (`fix:`, `feat:`, `chore:`, `docs:`, `test:`, `refactor:`) with the PR reference where
applicable. The body explains what changed and why, not a file listing. One commit per coherent change; unrelated
refactors go elsewhere.

## 7. Push and open or update the PR

**Merge `<default>` first** on an existing PR in green or auto (draft mode on another existing PR pushes without it,
and the PR shows any conflict): `git fetch origin <default> && git merge origin/<default>`. A published branch keeps
its history, so merge rather than rebase. A conflict: [conflicts](FAILURES.md#conflicts). A branch that conflicts with
latest `<default>` is never pushed. Right before pushing,
`git fetch origin <default> && git merge-base --is-ancestor origin/<default> HEAD`; if it fails, `<default>` moved:
merge again.

Then push and:

- **New PR**: `gh pr create` against `<default>`, adding `--draft` in draft mode. The PR's labels are the repo's own
  business; do not add any.
- **Existing PR**: update the body with `gh pr edit <n> --body-file …` when this run changed what it says. In green
  and auto, a draft is marked ready with `gh pr ready <n>`; draft mode leaves its state as it is.

**Draft mode ends here**: go to step 12.

### The PR body

Write it by the `pr` skill. Short and dense, for humans and agents alike; it says only what changed and what was fixed:

1. **Issues first**: the `Fixes #N` / `Part of #N` lines from step 5; omit when there are none.
2. **What changed and why**: one or two sentences, then the smallest view that carries it (a diff-style file tree, a
   short API list), then any behaviour deltas a reviewer would not expect.
3. **Follow-ups**: only when this PR leaves required work undone (backend, deployment, production steps).

Every section present has content: no preamble, no "None" filler, no verification section (checks that ran go in your
report to the user).

## 8. Bring the PR green

**Done means: all GitHub checks are green on the PR head, and — only when feedback exists — zero unresolved threads
and no `CHANGES_REQUESTED`.** A PR with no feedback ships straight after its checks. Run the waits in the background
or a subagent where you can; each is one bounded wait, never a polling loop of tool calls. Before you end a turn that
waits for CI, the merge train or another session, run `attention declare other '<what>'`, and again after a wake that
leaves you still waiting; a session that says nothing counts as waiting for the user.

1. **CI.** Green counts only for the PR head (`headRefOid`): right after a push, `gh pr checks` still shows the
   previous commit's runs. herr-nilsson's `ci-watch.sh` handles that in one job: it waits for a run on the new head
   first, watches the checks, and writes the exit code to `/tmp/ci-<owner_repo>-<n>.exit` (0 is green) and gh's errors to
   `/tmp/ci-<owner_repo>-<n>.err`. A result is for one head: `--wait` exits 3 with the reason when it is not the current one.
   Start it detached, `env -u HERDR_PANE_ID setsid nohup <skill dir>/../herr-nilsson/ci-watch.sh <n>
   >/dev/null 2>&1 &`, then run `<skill dir>/../herr-nilsson/ci-watch.sh --wait <n> 2400` as a background Bash
   (`run_in_background`); its exit prints the code and gh's errors. Never a sleep or
   watch loop across turns. Anything but green: [CI](FAILURES.md#ci).
2. **Collect every comment.** Reviewers leave feedback in four places; a missed one is how threads stay unresolved:
   - top-level PR comments: `gh pr view <n> --comments`;
   - inline review comments: `gh api repos/{owner}/{repo}/pulls/<n>/comments --paginate`;
   - reviews, including bodies with no inline comment: `gh api repos/{owner}/{repo}/pulls/<n>/reviews --paginate`;
   - threads and their resolution state: the query in 4.
3. **Fix and reply.** Check each finding against the code before accepting it. For each comment, in order:
   - **fix it** when it is right, scoped to what it asks;
   - **reply** with what you changed and where (a commit reference), or with the evidence for disagreeing. Every
     comment gets one of the two; a "done" reply always points at a real change.
   - Push the fixes before resolving anything: a thread resolved against unpushed work is a lie.
4. **Resolve every thread** through GraphQL (`gh` has no stable verb for it; `owner` and `repo` come from the origin
   remote). List threads:

   ```bash
   gh api graphql --paginate -F owner=<owner> -F name=<repo> -F pr=<N> -f query='
   query($owner:String!,$name:String!,$pr:Int!,$endCursor:String){
     repository(owner:$owner,name:$name){
       pullRequest(number:$pr){
         reviewThreads(first:100,after:$endCursor){
           pageInfo{ hasNextPage endCursor }
           nodes{
             id isResolved isOutdated path line
             comments(first:100){ nodes{ databaseId author{login} body } }
           }
         }
       }
     }
   }'
   ```

   Resolve each unresolved thread you have addressed, `isOutdated: true` ones included; when the reviewer asked a
   question, reply first:

   ```bash
   gh api graphql -f query='
   mutation($id:ID!){ resolveReviewThread(input:{threadId:$id}){ thread{ isResolved } } }' \
     -F id=<THREAD_ID>
   ```

   **Blocker:** a comment that needs a decision only the user can make stays unresolved and is named in the report.
   A single named blocker beats a false "all clear".
5. **Prove it.** Re-run the thread query: the count of `isResolved: false` threads is zero apart from named blockers,
   otherwise back to 3. Then one CI wait (1) after the last push.

Each pass through 1–5 is a round under **Bound the loop**. **Green mode ends here**: go to step 12.

## 9. Check the merge gate (auto)

Re-check right before merging; a reviewer or CI may have moved since step 8. Every line must hold for one head SHA
(`gh pr view <n> --json headRefOid,isDraft,state,mergeable,mergeStateStatus,reviewDecision`):

- The PR is open and not a draft.
- **CI is green**: `gh pr checks <n>` shows no `fail`, `pending` or `cancel` (`skipping` is fine beside at least one
  `pass`).
- **Zero unresolved threads** by the 8.4 query, and no named blockers.
- **No unhandled feedback**: re-collect comments and reviews (8.2); `reviewDecision` is not `CHANGES_REQUESTED`.
- `mergeable` is `MERGEABLE` and `mergeStateStatus` is `CLEAN` or `HAS_HOOKS`.

When a line fails, act on it by [merge gate](FAILURES.md#merge-gate) and check the gate again.

Each gate round counts under **Bound the loop**. Done when every gate line holds for one head SHA.

## 10. Merge (auto)

1. **Merge.**

   ```bash
   gh pr merge <n> --squash --match-head-commit <headRefOid>
   ```

   `--match-head-commit` makes GitHub refuse the merge when a push landed after the gate check. Leave out
   `--delete-branch`: it would check out `<default>` in the main checkout, which is already there. A refused merge:
   [merge](FAILURES.md#merge). Done when `gh pr view <n> --json state,mergeCommit` shows `MERGED`.

2. **Issues.** Every issue in `gh pr view <n> --json closingIssuesReferences` is closed: confirm with
   `gh issue view <N> --json state`, and close one GitHub left open with
   `gh issue close <N> --comment "Fixed by <merge commit URL>"`. Every other issue the PR body references
   (`Part of #N`, a bare `#N`) is closed the same way only when this merge fully resolves it; otherwise it gets a
   progress comment naming the merge commit and what remains.
3. **Main checkout.** Find it with `git worktree list` (first entry). When it is clean and on `<default>`,
   `git -C <main checkout> pull --ff-only`; otherwise leave it and say so. Then follow any post-merge step the repo's or
   user's `AGENTS.md` requires (rebuilding a local binary, say).

The worktree, its branch and dev servers stay until `cleanup`.

Done when the PR is merged and every issue is closed or commented as above.

## 11. Clean up (cleanup)

`cleanup` runs this step and the report, nothing else: follow [CLEANUP.md](CLEANUP.md).

## 12. Report

- the PR URL and mode; in auto, the merge commit, or the blocker that stopped the merge with what was tried and the
  next step;
- the committed files, and the files left behind with the reason;
- on an existing PR, the `<default>` merge result (clean, or what conflicted and how it was resolved);
- every PR comment and what it got: fixed in `<commit>`, or the reasoned reply;
- the issues linked, and in auto the issues closed or commented;
- the done gate's result and each review finding with what it got (fixed in `<commit>`, or dismissed with the reason);
- the checks that ran (each failure and its fix, and any that did not run) and the final CI result, or CI pending in
  draft mode;
- the unresolved-thread count and any blocker;
- in auto, the main checkout fast-forward, or why it was skipped, and that the worktree stays until
  `/pb:shippediduda cleanup #<n>`;
- in cleanup, what was removed, and what was kept with the reason for each.
