#!/bin/bash
# Clibbi setup, run by /sitrep:setup.
#   setup.sh plan <mode>    print the plugins to install and uninstall and the settings.json diff;
#                           writes nothing
#   setup.sh apply <mode>   converge to <mode>: install missing plugins (adding the marketplace first),
#                           uninstall user-scope Clibbi plugins outside the mode, write settings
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
  '.statusLine = $s
   | if $mode == "full" then .autoCompactWindow = 250000
     elif .autoCompactWindow == 250000 then del(.autoCompactWindow) else . end' <<<"$current")

# Clibbi plugins installed at user scope, by name.
have=$(claude plugin list --json | jq -r --arg m "@$MARKETPLACE" \
  '.[] | select(.scope == "user" and (.id | endswith($m))) | .id | rtrimstr($m)') \
  || { echo "✘ could not list installed plugins; nothing changed." >&2; exit 1; }
install=() uninstall=()
for p in "${plugins[@]}"; do grep -qxF "$p" <<<"$have" || install+=("$p"); done
while read -r p; do
  [ -n "$p" ] && [[ " ${plugins[*]} " != *" $p "* ]] && uninstall+=("$p")
done <<<"$have"

settings_diff() {
  diff -u --label "$SETTINGS" --label "$SETTINGS (new)" <(echo "$current") <(echo "$wanted")
}

if [ "$action" = plan ]; then
  echo "Install (user scope): ${install[*]:-none}"
  echo "Uninstall (user scope): ${uninstall[*]:-none}"
  if [ "$current" = "$wanted" ]; then echo "Settings: no change"
  else echo "Settings diff:"; settings_diff; fi
  exit 0
fi

if [ ${#install[@]} -eq 0 ] && [ ${#uninstall[@]} -eq 0 ] && [ "$current" = "$wanted" ]; then
  echo "✔ already set up for $mode; nothing to change."
  exit 0
fi

if [ ${#install[@]} -gt 0 ] && ! claude plugin marketplace list --json | jq -e --arg m "$MARKETPLACE" 'any(.[]; .name == $m)' >/dev/null; then
  claude plugin marketplace add "$MARKETPLACE_SOURCE" || { echo "✘ could not add marketplace $MARKETPLACE_SOURCE" >&2; exit 1; }
fi

failed=() unfailed=()
for p in "${install[@]}"; do claude plugin install "$p@$MARKETPLACE" -s user || failed+=("$p"); done
for p in "${uninstall[@]}"; do claude plugin uninstall "$p@$MARKETPLACE" -s user || unfailed+=("$p"); done
[ ${#failed[@]} -gt 0 ] && echo "✘ failed to install: ${failed[*]}" >&2
[ ${#unfailed[@]} -gt 0 ] && echo "✘ failed to uninstall: ${unfailed[*]}" >&2
if [ ${#failed[@]} -gt 0 ] || [ ${#unfailed[@]} -gt 0 ]; then
  echo "✘ settings untouched. Fix and rerun /sitrep:setup." >&2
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
[ ${#install[@]} -gt 0 ] && echo "✔ installed: ${install[*]}"
[ ${#uninstall[@]} -gt 0 ] && echo "✔ uninstalled: ${uninstall[*]}"
echo "➜ run /reload-plugins to apply."
