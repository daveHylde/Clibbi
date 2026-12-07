#!/bin/bash
# Fails when a tracked file holds something private: an email address, a home-directory path, or a
# name from PRIVATE_PATTERNS (newline-separated, case-insensitive regexes; kept in a CI secret so the
# list itself is not published).
cd "$(dirname "$0")/.." || exit 1
patterns=('[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z]{2,}' '/(home|Users)/[A-Za-z][A-Za-z0-9_-]+')
while IFS= read -r p; do [ -n "$p" ] && patterns+=("$p"); done <<<"${PRIVATE_PATTERNS-}"
args=(); for p in "${patterns[@]}"; do args+=(-e "$p"); done
git grep -nIiE "${args[@]}" -- .
case $? in
  0) echo "Private names or emails found (above)." >&2; exit 1 ;;
  1) echo "No private names or emails." ;;
  *) echo "git grep failed; check the patterns." >&2; exit 2 ;;
esac
