#!/bin/bash
# Fails when Clibbi drifts from Pibbi main in: (a) rule ids, titles, text and markers (Pibbi's
# extensions/core-rules.ts vs plugins/style/rules.json, after ci/pibbi-tool-names.sed maps harness
# names), (b) the vendored Matt commit, (c) context-nudge thresholds, (d) the work-ticket/work-spec
# delta bullets vs Pibbi's prompts/implement*.md. Pass a Pibbi checkout to skip the fetch.
set -o pipefail
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pibbi=${1-}
if [ -z "$pibbi" ]; then
  pibbi=$tmp/pibbi
  git clone -q --depth 1 https://github.com/daveHylde/Pibbi "$pibbi" || { echo "Cannot fetch Pibbi main." >&2; exit 2; }
fi
fails=0
drift() { echo "DRIFT ($1): $2" >&2; fails=$((fails + 1)); }

# (a) Rules.
if node ci/pibbi-rules.mjs "$pibbi/extensions/core-rules.ts" | sed -f ci/pibbi-tool-names.sed >"$tmp/want.json"; then
  jq -S . "$tmp/want.json" >"$tmp/want" && jq -S . plugins/style/rules.json >"$tmp/ours" &&
    { diff -u --label pibbi --label clibbi "$tmp/want" "$tmp/ours" >"$tmp/rules.diff" || {
        cat "$tmp/rules.diff" >&2; drift rules "plugins/style/rules.json differs from Pibbi's core rules (above)."; }; }
else
  drift rules "cannot read Pibbi's CORE_RULES."
fi

# (b) Matt pin: the first 40-hex commit under Pibbi's "## Matt Pocock's skills" heading.
pin() { grep -oE '`[0-9a-f]{40}`' | head -1 | tr -d '`'; }
theirs=$(awk '/^## /{on = /Matt Pocock/} on' "$pibbi/THIRD-PARTY.md" | pin)
ours=$(pin <plugins/matt-skills/THIRD-PARTY.md)
[ -n "$theirs" ] && [ "$theirs" = "$ours" ] || drift matt "Clibbi pins ${ours:-nothing}, Pibbi pins ${theirs:-nothing}."

# (c) Nudge thresholds: Pibbi's constants, as literals in each Clibbi file that uses them.
const() { sed -nE "s/^export const $1 = ([0-9_]+);.*/\1/p" "$pibbi/extensions/context-nudge-lib.ts" | tr -d _; }
soft=$(const SOFT) handoff=$(const HANDOFF) step=$(const STEP) compact=$(const COMPACT_AT)
if [ -z "$soft" ] || [ -z "$handoff" ] || [ -z "$step" ] || [ -z "$compact" ]; then
  drift nudge "cannot read SOFT, HANDOFF, STEP and COMPACT_AT from Pibbi's context-nudge-lib.ts."
else
  want() { grep -qF -- "$2" "$1" || drift nudge "$1 lacks [$2] (Pibbi: soft $soft, hand-off $handoff, step $step, compact $compact)."; }
  want plugins/context-nudge/hooks/context-nudge.sh "SOFT=$soft HANDOFF=$handoff STEP=$step "
  want plugins/statusline/statusline.sh "-ge $((handoff / 1000)) ]; then cc_col=\$ALERT; elif [ \"\$ctx_k\" -ge $((soft / 1000)) ]"
  want plugins/statusline/statusline.sh "cap=$((compact / 1000))k"
  want plugins/sitrep/setup/setup.sh ".autoCompactWindow = $compact"
fi

# (d) /implement delta: the lines after "<Harness> adds, before the skill's first step:".
delta() { sed -n '/^[A-Z][a-z]* adds, before the skill.s first step:$/,$p' "$1" | tail -n +2; }
for pair in work-ticket:implement work-spec:implement-spec; do
  ours=plugins/matt-skills/commands/${pair%%:*}.md theirs=$pibbi/prompts/${pair#*:}.md
  delta "$theirs" >"$tmp/want.md"; delta "$ours" >"$tmp/ours.md"
  [ -s "$tmp/want.md" ] && diff -u --label "pibbi ${pair#*:}" --label "clibbi ${pair%%:*}" "$tmp/want.md" "$tmp/ours.md" >&2 ||
    drift delta "$ours bullets differ from Pibbi's prompts/${pair#*:}.md."
done

[ "$fails" -eq 0 ] || { echo "$fails drift(s) from Pibbi main." >&2; exit 1; }
echo "In parity with Pibbi main: rules, Matt pin, nudge thresholds, implement delta."
