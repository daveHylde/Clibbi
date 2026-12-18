#!/bin/bash
# Builds nilson-dash into ${XDG_CACHE_HOME:-~/.cache}/nilson-dash/ when the binary is missing or older than its
# source, then prints the binary's path. Needs Go.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd -P)
out="${XDG_CACHE_HOME:-$HOME/.cache}/nilson-dash"
bin="$out/nilson-dash"
if [ -x "$bin" ] && [ -z "$(find "$src" \( -name '*.go' -o -name go.mod -o -name go.sum \) -newer "$bin" -print -quit)" ]; then
  echo "$bin"
  exit 0
fi
command -v go >/dev/null || { echo "nilson-dash: Go is not installed (https://go.dev/dl)" >&2; exit 1; }
mkdir -p "$out"
(cd "$src" && go build -o "$bin.tmp" .)
mv "$bin.tmp" "$bin"
echo "$bin"
