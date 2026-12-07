#!/bin/bash
# Clibbi setup, run by /sitrep:setup.
#   setup.sh plan <mode>    print the plugins to install and the settings.json diff; writes nothing
#   setup.sh apply <mode>   add the marketplace, install the plugins at user scope, write settings
# Modes: visuals (sitrep + statusline), full (every plugin in the Clibbi marketplace; tests keep the
# list equal to .claude-plugin/marketplace.json).
set -o pipefail

MARKETPLACE=clibbi
MARKETPLACE_SOURCE=daveHylde/Clibbi
SETTINGS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
STATUSLINE='{"type": "command", "command": "bash ~/.claude/plugins/data/statusline-clibbi/statusline.sh", "hideVimModeIndicator": true}'

usage() { echo "usage: setup.sh plan|apply visuals|full" >&2; exit 2; }

action=$1 mode=$2
[[ "$action" == plan || "$action" == apply ]] || usage
case "$mode" in
  visuals) plugins=(sitrep statusline) ;;
  full) plugins=(sitrep statusline agents context-nudge skills style matt-skills) ;;
  *) usage ;;
esac

command -v claude >/dev/null || { echo "✘ claude CLI not found on PATH; nothing changed." >&2; exit 1; }

current='{}'
if [ -s "$SETTINGS" ]; then
  current=$(jq . "$SETTINGS") || { echo "✘ $SETTINGS is not valid JSON; nothing changed." >&2; exit 1; }
fi
wanted=$(jq --argjson s "$STATUSLINE" --arg mode "$mode" \
  '.statusLine = $s | if $mode == "full" then .autoCompactWindow = 250000 else . end' <<<"$current")

settings_diff() {
  diff -u --label "$SETTINGS" --label "$SETTINGS (new)" <(echo "$current") <(echo "$wanted")
}

if [ "$action" = plan ]; then
  echo "Install (user scope): ${plugins[*]}"
  if [ "$current" = "$wanted" ]; then echo "Settings: no change"
  else echo "Settings diff:"; settings_diff; fi
  exit 0
fi

if ! claude plugin marketplace list --json | jq -e --arg m "$MARKETPLACE" 'any(.[]; .name == $m)' >/dev/null; then
  claude plugin marketplace add "$MARKETPLACE_SOURCE" || { echo "✘ could not add marketplace $MARKETPLACE_SOURCE" >&2; exit 1; }
fi

failed=()
for p in "${plugins[@]}"; do
  claude plugin install "$p@$MARKETPLACE" -s user || failed+=("$p")
done
if [ ${#failed[@]} -gt 0 ]; then
  echo "✘ failed to install: ${failed[*]}; settings untouched. Fix and rerun /sitrep:setup." >&2
  exit 1
fi

if [ "$current" != "$wanted" ]; then
  mkdir -p "$(dirname "$SETTINGS")"
  if [ -e "$SETTINGS" ]; then
    cp "$SETTINGS" "$SETTINGS.bak" || { echo "✘ could not back up $SETTINGS; settings untouched." >&2; exit 1; }
    echo "✔ settings backup at $SETTINGS.bak"
  fi
  echo "$wanted" >"$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS" || exit 1
  echo "✔ settings written: $SETTINGS"
fi
echo "✔ installed: ${plugins[*]}"
echo "➜ run /reload-plugins to apply."
