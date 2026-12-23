# Hook test kit, sourced by tests/run.sh. Each test_* function runs in its own subshell with a
# fresh temp dir $T; TMPDIR points inside it, so per-session flag files never leak between tests.

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# pb's hooks start a watcher that pings through herdr: never against this machine's. A test of the watcher sets 1.
export ATTENTION_WATCH=0
# mail.sh and merge-train.sh declare waits for the pane that runs them: never for this machine's.
unset HERDR_PANE_ID HERDR_SOCKET_PATH CLAUDE_CODE_SESSION_ID

# declared PANE SESSION: what that session declared to pb's attention, as "<for>: <line>"; "" when nothing.
declared() {
  jq -r '.declared // empty | "\(.for): \(.about)"' "$XDG_STATE_HOME/pb/attention/$1/$2.json" 2>/dev/null
}

# run_hook PLUGIN EVENT [MATCH] <<<stdin-json   (a here-string, not a pipe: a pipe runs it in a subshell)
# Runs every command hooks.json declares for EVENT, as Claude Code would: a group with no matcher
# always runs, one with a matcher only when MATCH matches it: exactly, for a plain name or a|b list,
# else as a regex. The plugin is copied to a temp
# CLAUDE_PLUGIN_ROOT; CLAUDE_PLUGIN_DATA is a temp dir kept per test, so state carries across calls.
# Sets OUT (stdout), ERR (stderr) and CODE (last non-zero exit code, else 0).
run_hook() {
  local plugin=$1 event=$2 match=${3-} input cmd matcher timeout code
  input=$(cat)
  export CLAUDE_PLUGIN_ROOT="$T/root/$plugin" CLAUDE_PLUGIN_DATA="$T/data/$plugin"
  if [ ! -d "$CLAUDE_PLUGIN_ROOT" ]; then
    mkdir -p "$T/root" && cp -r "$REPO/plugins/$plugin" "$CLAUDE_PLUGIN_ROOT"
  fi
  OUT="" ERR="" CODE=0
  while IFS=$'\x1f' read -r matcher timeout cmd; do
    if [ -n "$matcher" ] && [ "$matcher" != "*" ]; then
      if [[ "$matcher" =~ ^[A-Za-z0-9_|]+$ ]]; then [[ "|$matcher|" == *"|$match|"* ]] || continue
      else [[ -n "$match" && "$match" =~ $matcher ]] || continue; fi
    fi
    timeout "${timeout:-60}" bash -c "$cmd" <<<"$input" >"$T/out" 2>"$T/err"
    code=$?
    OUT+=$(cat "$T/out") ERR+=$(cat "$T/err")
    [ "$code" -ne 0 ] && CODE=$code
  done < <(jq -r --arg e "$event" '
    .hooks[$e][]? | (.matcher // "") as $m | .hooks[] | select(.type == "command")
    | (if .args then ([.command] + .args | map(gsub("\\$\\{CLAUDE_PLUGIN_ROOT}"; env.CLAUDE_PLUGIN_ROOT) | @sh) | join(" "))
       else .command end) as $cmd
    | [$m, (.timeout // 60 | tostring), $cmd] | join("\u001f")' "$REPO/plugins/$plugin/hooks/hooks.json")
}

# The additionalContext a hook printed, or "".
context() { jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$OUT" 2>/dev/null; }

fail() { echo "    $*" >&2; exit 1; }
expect_eq() { [ "$1" = "$2" ] || fail "expected [$2], got [$1]"; }
expect_contains() { [[ "$1" == *"$2"* ]] || fail "expected to contain [$2], got [$1]"; }
expect_empty() { [ -z "$1" ] || fail "expected nothing, got [$1]"; }
