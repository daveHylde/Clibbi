---
description: Install Clibbi in one go (visuals only or full workflow) and write the settings it needs
disable-model-invocation: true
---

Set up Clibbi. The script `${CLAUDE_PLUGIN_ROOT}/setup/setup.sh` does all the work; you only relay.

1. Ask the mode with the AskUserQuestion tool, one question, options:
   - "Visuals only": sitrep + statusline (mode `visuals`).
   - "Full workflow": every Clibbi plugin (mode `full`).
2. Run `bash "${CLAUDE_PLUGIN_ROOT}/setup/setup.sh" plan <mode>` and show its output verbatim (dependency notes,
   plugins to install and uninstall, and the settings.json diff) in the next AskUserQuestion: "Apply this setup?" with "Apply" and
   "Cancel". If plan exits non-zero (for example `jq` missing
   with no Homebrew), show its output and stop.
3. On "Apply", run `bash "${CLAUDE_PLUGIN_ROOT}/setup/setup.sh" apply <mode>` and show its output verbatim,
   including the closing `/reload-plugins` line. On "Cancel", stop; nothing was changed.

Do not edit settings.json or install plugins yourself, and do not retry a failed apply without asking.
