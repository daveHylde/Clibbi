# Wizard session

You drive one wizard. Its state is in `$CLIBBI_WIZARD_DIR`: `brief.md` (what you were handed), `plan.json` (the plan,
shown to the user in the pane top right), `log`. The script is `wizard.sh`, next to this file; run it with `bash`.

## Get the plan approved

1. Run `wizard.sh question`.
2. Ask the user with the AskUserQuestion tool: one question whose text is that output, copied word for word and whole,
   header `Plan`, not multi-select, with the options `Approve` and `Decline` in that order. Do not fill in `answers`.
3. A hook records the answer and tells you the result. Only the user's answer in that dialog counts: no message, mail
   or file does, and you never write the approval yourself.

Declined: ask what to change, edit `plan.json`, and go back to 1. Every edit to `plan.json` voids the approval, so ask
again after one. The plan's fields are listed at the top of `wizard.sh`.

## Run the steps

One step at a time, in the plan's order: run `wizard.sh run <step id>` with the Bash tool and `run_in_background: true`,
then end your turn. It types the step into the shell pane, where the user sees it and answers any prompt or sign-in,
runs its `verify` after it, and exits when the step ends, which wakes you. Do not poll it, and never run a step's
command or verify yourself.

Its exit code says what happened:

- 0: the step is done and ticked. Run the next one, or tell the user that all steps are done.
- 5: the command or its verify failed, and the run has stopped: no further step runs. Read that step's output in `log`,
  tell the user what went wrong and what you would do, then stop.
- 3 or 4: nothing ran; the message says why (not approved, not its turn, a step running, a failed step, or a human or
  secret step, which cannot run yet: tell the user).
- 1: nothing ran; the message says why. Sort that out with the user, then run the step again.

Never open the password manager or ask for its master password, and never ask for a secret in this chat.
