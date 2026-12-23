---
name: spec-branch
description: "Deliver a spec as one squash-merged PR, tickets committed to its integration branch. Use for spec tickets or branches."
---

# Spec branch flow

One PR, one notification and one deploy per spec. Each ticket lands as one commit pushed straight onto the spec's integration branch; there are no ticket PRs. The spec's single PR to `main` is what a human reviews, squash-merges and deploys.

This is the user's personal flow, not a repo rule. Apply it to the user's own specs only; never push to a spec branch someone else opened, and never add repo docs that require it. A ticket with no parent spec keeps the repo's normal flow (its own PR to `main`).

## Names

`<ref>` is an issue as written, GitHub or Track: `#42` or `ABC-22`. `<id>` is it without the `#` (`42`, `ABC-22`).

- **Spec branch:** `spec/<spec-id>-<slug>`. `<spec-id>` is the parent issue's `<id>` (`spec/42-…`, `spec/ABC-22-…`), omitted when the spec has no issue (`spec/<feature-slug>`).
- **Ticket work branch:** the repo's usual branch name for the ticket (e.g. `agent/issue-<id>-<slug>`), local only, based on the spec branch tip. Never pushed.

Find an existing spec branch before creating one: `git ls-remote --heads origin 'spec/*'` and `gh pr list --state open --search "head:spec/"`. Exactly one per spec.

## 1. Open the spec branch (first ticket only)

1. `git fetch origin main`; create `spec/...` from `origin/main` with an empty commit (`git commit --allow-empty -m "chore: open spec <spec-id> <title>"`), push it. The squash merge drops the empty commit.
2. `gh pr create --draft --base main --head spec/...`. Title: the spec's conventional subject; include the Jira key when the spec has one (the release's `jira-fix-version.sh` reads keys from main's commit subjects). Body: link to the spec, a checklist of every ticket, and on GitHub trackers one `Closes #<id>` line for the spec and each ticket (only a merge to the default branch closes issues, so the spec PR carries them all).

## 2. Land each ticket

1. **Frontier from the spec branch tip**, not `main`. A ticket is done when the spec branch has its commit (`git log origin/spec/... --grep "Ticket: <ref>"` on an issue tracker) or its ticket file there says `Status: done` (local `specs/` tracker). Do not start a ticket whose blockers are not done.
2. Work on a local ticket branch from `origin/spec/...`; implement per the repo's rules.
3. **Verify locally — this is the only gate before the push**, since draft PRs and pushes to non-main branches may not run CI. Run the ticket's tests plus the repo's affected lint/build/test for the changed surface, and end the ticket with `TASK DONE` (verification only, no code review). Red → do not push; report.
4. **Land as one commit:** `git fetch origin spec/...`, squash the ticket's work into one commit rebased onto the fresh tip, with a conventional subject and a `Ticket: <ref>` (or ticket file path) trailer. On a local tracker, the same commit sets the ticket's `Status: done` (and deletes the spec directory if it is the last ticket, per the repo's tracker doc). If the tip moved since step 3, rerun the affected tests. Then `git push origin HEAD:spec/...` (fast-forward only; on rejection fetch, rebase, retest, retry).
5. Tick the ticket in the spec PR's checklist (`gh pr edit <spec-pr> --body-file ...`). Delete the local ticket branch and worktree.

## 3. Keep the spec branch current

When `main` moves and the spec branch conflicts or falls far behind, merge `origin/main` into the spec branch (merge commit; never rebase or force-push a pushed spec branch). Resolve in a worktree on the spec branch, run the affected tests, push.

## 4. Finish the spec

When every ticket is landed (or `wontfix`), run the spec's single code review: on the spec branch, end a turn with a final `CODE REVIEW` line (or `/code-review`); from another checkout, check the spec branch out in a worktree and name it: `CODE REVIEW spec/...`. Never launch reviewers by hand. The done gate runs the check and names the reviewers over the whole branch since its fork point; tickets get no review of their own. Its findings go to one fresh implementer, whose fixes land as further commits on the spec branch. Then `gh pr ready <spec-pr>` — the one notification to reviewers, and the point where full CI runs if the repo skips drafts. Wait for CI in one background job, never sleep or watch rounds across turns: start
`env -u HERDR_PANE_ID setsid nohup <skill dir>/../herr-nilsson/ci-watch.sh <spec-pr> >/dev/null 2>&1 &`, then run
`<skill dir>/../herr-nilsson/ci-watch.sh --wait <spec-pr> 2400` as a background Bash (`run_in_background`), run
`attention declare other 'CI on #<spec-pr>'` (again after any wake that leaves you still waiting) and end
your turn: its exit wakes you with the exit code (0 is green) and gh's errors. A red whose error is a network error
such as `TLS handshake timeout` is GitHub unreachable, not a CI result: wait until `gh api zen` answers (30s apart, six
tries), then start the watch again; a third network failure in a row is a blocker. Red → `gh pr checks <spec-pr>`
names the check; fix it with further commits on the spec branch. Report the URL. A human squash-merges it to `main`. On a Track tracker that merge closes no ticket: after it, close each
(`<skill dir>/../herr-nilsson/tingfinn.sh issue status <id> done --forward`).

## Authority

Granted inside this flow: creating and pushing `spec/*` branches, fast-forward pushes of locally verified ticket commits to the user's own `spec/*` branch, merging `origin/main` into it, opening the draft spec PR and editing its body, marking a finished spec PR ready. Not granted: merging anything into `main`, force-pushing, pushing unverified work, opening ticket PRs, touching branches or PRs the user did not author.
