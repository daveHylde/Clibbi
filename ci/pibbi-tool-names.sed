# Pibbi wording → Claude Code wording: harness tool names, agent names and Pi-only settings.
# check-pibbi-parity.sh applies it to Pibbi's rules before comparing them with plugins/style/rules.json.
s#one batched ask-user call#one batched ask-user call (AskUserQuestion)#g
s#`/skill:grill-me`#`/grill-me`#g
s#the session's provider, model and thinking level#the session's model#g
s#`model:`/`thinking:`#`model:`#g
s#\bResearcher\b#researcher#g
s#\bBrowser\b#browser#g
s#\bDiagnoser\b#diagnoser#g
s#\bVerifier\b#verifier#g
s#\bCorrectnessReviewer\b#correctness-reviewer#g
s#\bSpecReviewer\b#spec-reviewer#g
