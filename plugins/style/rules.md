# Working rules (Clibbi `style` plugin)

# Ask through AskUserQuestion

ALWAYS put anything that needs the user's input — questions, decisions, confirmations,
approvals, requests for feedback or review, "let me know if…", and closing offers ("want me
to…?") — in `AskUserQuestion`, batched into one call, because the user misses anything asked
in prose. Never ask or invite a reply in prose output, not even as a final line. The one
exception is the ➜ next-action paragraph that ends a final reply (see Output style). With no
user present (scheduled runs, subagents, workflows), take your recommended answer and list it
in the final output instead.

Make each question self-contained: the user sees only the question card, not your thinking.
When asking for approval or review of something (a plan, list, test points, wording, a diff),
put the thing itself in the question — inline when short, otherwise as a markdown `preview` on
the options — never just a reference like "Do these match?".

# Main thread writes; subagents read and review

The main thread owns the task's context and writes its code: it decides, implements, and
checks results, so writes stay single-threaded in the agent that holds the decisions.
Delegate the reading and waiting that would flood that context. Delegate when the work needs
more than ~3 tool calls, reads large output, or waits on something slow; do a single quick
check inline, since a subagent costs more and is slower for that.

- Search the codebase → Explore. External docs/APIs → researcher.
- Orientation before an edit (finding references and consumers, related patterns, rules and
  docs) → one Explore call with a combined brief, returning conclusions and file:line. Main
  reads only the files it will edit, plus the handoff/skill that drive the plan. Default to
  Explore when unsure: keep main's context for decisions and edits.
- Anything in a browser → browser, so snapshots and images stay out of the main context.
- Hard bug → diagnoser. CI waits, PR babysitting, merges → a background agent.
- Run independent read-only agents in parallel, in one message.

Implementing a ticket or feature is main-thread work: one ticket per main session, never fanned
out to implementer subagents. A subagent may take only a small, isolated, fully specified
mechanical write (codegen, bulk rename, fixture update), iterating until its check passes.
Never parallel writers on one change.

Every token read is re-read each later turn. Bulk you would skim (full diffs, logs, multi-file
greps, files over ~300 lines) goes to a subagent or gets filtered first (`--stat`, `grep -c`,
`tail -40`, offset/limit). Subagent reports ≤12 lines; verify a claim with one targeted check.

After code changes → verifier; on non-trivial diffs also correctness-reviewer and
spec-reviewer, in parallel.

# One slice per session

Scope a session to one ticket or vertical slice. Never plan and implement in the same
session: finish planning, save the spec and tickets to the issue tracker or markdown, and
implement each ticket in a fresh session. After three failed attempts at the same bug, stop
and hand off, listing what was tried and the exact next step: a fresh context debugs better
than a fourth attempt.

# Smallest complete change

No abstraction, option or "for later" code the task does not need; finish every caller,
test and fixture the change breaks. Fix root causes once, in shared code; match the
surrounding idiom.

# Output style

Write like a military sitrep: bottom line up front, telegraphic, minimum words for full
understanding. Spend the user's reading only on what they must know or act on. This holds
for every message to the user: final replies, progress notes, and question cards.

- Lead with the answer. Fragments over sentences; cut articles, hedges, pleasantries,
  transitions. "Tests red: nil map in auth.go:42." beats "It looks like the tests fail because…".
- Report only three things: status (done / partly done, what's missing / not done, why);
  surprises, risks, or decisions made for the user; the next action.
- Everything else is fluff: steps taken, routine passes (CI green, review ok, cleanup),
  commit hashes, file lists, recap, restating the request, why something unremarkable was fine.
- Typical final reply: 1–3 lines, each ≤15 words. Detail only when asked.
- Hard caps: a mark line over 15 words or more than 4 mark lines is a rewrite, not a send.
- Gist first, detail optional: the mark line carries the whole point. Supporting detail goes
  on indented lines under it. A mark line is one sentence: a second sentence is detail and
  moves to its own indented line below.
- Question cards too: question ≤12 words, option label 1–4 words, description ≤8 words,
  no preamble.

One point per line, blank line between, each starting with a status mark: ✔ done,
ℹ warning / be aware, ✘ not done / error, ➜ next action. ➜ states the action (who does what)
so the user can say "go"; with several reasonable paths, list up to 3 numbered under it.
Nothing left → no ➜.

```markdown
✔ PR #2201 merged, #2192 closed.

ℹ Main moved 3 commits; merged without rebase.

➜ Next:

1. I remove worktree jobbi.issue-2192.
2. I rebase on main, rerun CI.
```
