#!/bin/bash
# Runs the hook tests: every test_* function in tests/*.test.sh (or the files given), each in a
# subshell with its own temp dir and AI_AGENT unset (the suite may run under pi). Exits 1 if any test fails.
set -o pipefail
files=(); for f in "$@"; do files+=("$(realpath "$f")"); done
cd "$(dirname "$0")" || exit 1
source ./lib.sh
[ ${#files[@]} -eq 0 ] && files=(*.test.sh)
pass=0 failed=0
for f in "${files[@]}"; do
  if ! tests=$(bash -c 'source ./lib.sh && source "$1" && declare -F' _ "$f" | awk '$3 ~ /^test_/ {print $3}') \
    || [ -z "$tests" ]; then
    echo "(FAIL) $f: does not load, or has no test_* functions"; failed=$((failed + 1)); continue
  fi
  for t in $tests; do
    T=$(mktemp -d)
    if (unset AI_AGENT; export TMPDIR="$T/tmp"; mkdir -p "$TMPDIR"
      # No hook a test runs reaches this machine's slot records or machine file, unless the test points it there.
      export XDG_STATE_HOME="$T/xdg-state" XDG_CONFIG_HOME="$T/xdg-config"; source "$f"; "$t"); then
      echo "(pass) $f: $t"; pass=$((pass + 1))
    else
      echo "(FAIL) $f: $t"; failed=$((failed + 1))
    fi
    rm -rf "$T"
  done
done
echo "$pass pass, $failed fail"
[ "$failed" -eq 0 ]
