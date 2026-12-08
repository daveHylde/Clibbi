#!/bin/bash
# UserPromptExpansion (matcher to-tickets): speccing ends with /to-tickets, so point the model at the
# auto-handoff skill's speccing-to-implementation switch for when the tickets are published.
msg="Once these tickets are published, speccing is done: use the auto-handoff skill (its speccing → implementation step) to offer starting the implementation in this session, a new tab or, for a spec, a new herdr window."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "UserPromptExpansion", additionalContext: $m}}'
