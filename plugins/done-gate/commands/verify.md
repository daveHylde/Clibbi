---
description: Run the repo's check now (verification) on the changed code files, mid-task; spends no round
allowed-tools: Bash(bash:*)
---
!`bash "${CLAUDE_PLUGIN_ROOT}/hooks/done-gate.sh" verify`

Above is the done gate's verification of the current tree. Report the result in one line; if the check failed, fix what it names.
