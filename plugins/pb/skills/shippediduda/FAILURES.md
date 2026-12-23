# When a step fails

Read the section for what failed, then return to the step. Every retry counts under **Bound the loop** in
[SKILL.md](SKILL.md).

## Checks

Step 4. Fix the root cause and rerun until green; never skip, disable or loosen a check to get there.

A failure outside this task's scope (broken `<default>`, unrelated flaky test, missing local service) is still fixed,
in its own commit, when the fix is small and clearly correct; otherwise ask before widening the PR.

## Conflicts

Step 7's merge of `<default>`. Resolve keeping both sides' intent — no refactors, formatting sweeps or renames;
regenerate lockfiles and generated files rather than hand-merging them — and finish the merge rather than aborting it.

## CI

Step 8.1. Read the failed job log (`gh run view <run> --log-failed`), fix the cause locally, commit, push, and wait
again.

## Merge gate

Step 9. Act on the failing line, then check the whole gate again.

| Gate state                                           | Action                                                      |
| ---------------------------------------------------- | ----------------------------------------------------------- |
| CI pending                                           | one bounded wait (8.1)                                      |
| CI failing, or `UNSTABLE`                            | 8.1                                                         |
| New comments, unresolved threads                     | 8.2–8.5                                                     |
| `BEHIND` or `DIRTY`                                  | step 7's merge of `<default>`, push, one CI wait            |
| `UNKNOWN` (GitHub still computing)                   | re-query after a minute; still unknown after 5 is a blocker |
| `BLOCKED` (required approval or rule you can't meet) | blocker                                                     |
| A decision only the user can make                    | blocker: leave the thread unresolved                        |

## Merge

Step 10.1.

- The repo disallows squash (`gh repo view --json squashMergeAllowed`): stop with "squash not allowed" as the named
  blocker.
- Refused by `--match-head-commit` (a push landed after the gate check): back to step 9, a gate round.
- "base branch policy prohibits the merge" is first a required check still pending on the head: re-check CI (8.1)
  before reading it as a review rule.
