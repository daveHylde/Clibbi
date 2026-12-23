---
name: wizard
description: An agent-driven wizard in its own herdr tab, leading the user through steps that need them. Use when provisioning infrastructure, setting up credentials or CI secrets, walking an unfamiliar third-party dashboard, having the user verify a change, running a one-off migration or cutover, or resuming or listing wizards. Don't invoke this for steps the agent can perform itself.
---

# Wizard

A **wizard** is a procedure that needs the user, run by a Sonnet session of its own in the herdr tab `wizard:<slug>`:
the plan and its progress top right, a shell where commands run and the user types, bottom right. The user approves the
plan there, then the session runs it step by step, ticks a step only when it is verified, and mails you how it ended.
You write the brief and the plan; `wizard.sh`, next to this file, does the rest (run it with `bash`).

**Outside herdr** (`HERDR_ENV` is not `1`) start nothing: tell the user that the wizard needs herdr, and give the steps
as a numbered list, one action each. For a secret, say where the user puts it; its value stays out of this chat.

## 1. Write the brief and the plan

Read the repo first (`.env*`, `README`, CI workflows, the diff), so that every step is concrete: a URL, a command, what
to click, what the user should see. A step you do not know is one to look up or ask about.

- **Brief** (`brief.md`): the goal, the background the session needs without your conversation, and what to hear back:
  the facts the outcome line must carry (public values only).
- **Plan** (`plan.json`): its fields, step kinds and secret sinks are listed at the top of `wizard.sh`.
  - One action per numbered line: each step's `instruction` asks for one thing.
  - Preflight first: steps that check tools, access and sign-ins come before the first step that changes anything.
  - Each YubiKey touch is its own step, its instruction saying when to touch and why.
  - What you could run yourself is a `command` step, not a `human` one. Give each step a `verify` wherever its result
    can be checked.
  - Cleanup a step leaves (shred a key backup, revoke a temporary token) is a step of its own, verified gone.
  - The password manager and its master password are refused: name the entry and field, and use a `secret` step.

## 2. Start it

Name the inbox that is to hear how it ends: the one you already claimed, else claim
`caller-<your pane id, : written as ->` with `<mail>`, which is `../herr-nilsson/mail.sh` from this file. From the
directory the commands run in:

```bash
bash <mail> claim <inbox>    # only an inbox you have not claimed yet
bash <skill dir>/wizard.sh start <brief.md> <plan.json> <inbox>
```

It prints the tab's name and the state directory. Keep one `bash <mail> wait <inbox>` running as a background Bash, tell
the user which tab to go to, and end your turn. `bash <mail> send wizard-<slug> '<text>'` adds information while it
runs; it approves nothing.

## 3. How it ends

- **`done: wizard <slug>: <outcome>`**: check what you can yourself (`gh secret list`, the page, the PR), then close its
  tab: `herdr tab close "$(jq -r .tab <state dir>/panes.json)"`.
- **`aborted: wizard <slug> at step <id>: <reason>`**: it is over. Check what the steps before `<id>` changed, close the
  tab, and go on from the reason: a new wizard holds only what is left.
- **`stopped: wizard <slug>: …`**: unfinished, its tab or plan view closed. `bash <skill dir>/wizard.sh resume <slug>`
  opens it again where it was; when it refuses, do what it says. It can arrive more than once.

`bash <skill dir>/wizard.sh list` shows each wizard's progress and state.
