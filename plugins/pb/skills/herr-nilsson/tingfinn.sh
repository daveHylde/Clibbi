#!/bin/bash
# tingfinn.sh <args…>: runs the tingfinn plugin's binary, built first when needed, for pb's scripts to read and change
# issues (`tingfinn.sh issue …`, in the repo's checkout). Exit 127 without the plugin. Test seam: TINGFINN names
# another binary.
set -uo pipefail
bin=${TINGFINN:-}
if [ -z "$bin" ]; then
  build=${XDG_CACHE_HOME:-$HOME/.cache}/tingfinn/plugin/build.sh
  [ -f "$build" ] || { echo "tingfinn: the tingfinn plugin is not installed or enabled ($build is missing)" >&2; exit 127; }
  bin=$(bash "$build") || exit 1 # 3 is tingfinn's own
fi
exec "$bin" "$@"
