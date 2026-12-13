---
description: Usage stats over the last N days (default 60), by kind — tools, skills, commands, agents, errors, gate verdicts, unused features
argument-hint: "[days]"
disable-model-invocation: true
allowed-tools: Bash(bash:*)
---
!`bash "${CLAUDE_PLUGIN_ROOT}/stats.sh" $ARGUMENTS`

Show the report above verbatim, in a code block, with nothing added.
